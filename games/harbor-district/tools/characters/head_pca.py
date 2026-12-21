"""Fit isolated, upright (+Y) OBJ heads to Harbor and learn vertex displacements."""
import argparse
import hashlib
import json
from pathlib import Path

import numpy as np

from heads import fitted
from head_paint import paint_head


def read_obj(path):
    vertices, faces = [], []
    for line in path.read_text().splitlines():
        bits = line.partition("#")[0].split()
        if not bits:
            continue
        if bits[0] == "v":
            vertices.append([float(c) for c in bits[1:4]])
        if bits[0] == "f":
            ring = [int(c.split("/")[0]) for c in bits[1:]]
            if any(i == 0 or abs(i) > len(vertices) for i in ring):
                raise ValueError("invalid OBJ index")
            ring = [i-1 if i > 0 else len(vertices)+i for i in ring]
            faces.extend((ring[0], a, b) for a, b in zip(ring[1:], ring[2:]))
    v, f = np.asarray(vertices, float), np.asarray(faces, int)
    if len(f) < 12 or v.shape != (len(v), 3) or not np.isfinite(v).all():
        raise ValueError("missing or nonfinite head geometry")
    return v, f


def normals(tri):
    a, b, c = tri.transpose(1, 0, 2)
    return np.cross(b-a, c-a)


def dot(a, b):
    return np.einsum("...i,...i->...", a, b)


def closest(points, tri):
    """Closest point on each triangle plane if inside, otherwise on its edges."""
    a, b, c = tri.transpose(1, 0, 2)
    n = normals(tri)
    u = points[:, None] - a
    plane = dot(u, n) / dot(n, n)
    q = points[:, None] - plane[..., None]*n
    inside = np.ones(plane.shape, bool)
    dist = np.full(plane.shape, np.inf)
    best = np.zeros_like(q)
    for start, edge in ((a, b-a), (b, c-b), (c, a-c)):
        inside &= dot(q-start, np.cross(n, edge)) >= 0
        t = np.clip(dot(points[:, None]-start, edge)/dot(edge, edge), 0, 1)
        p = start + t[..., None]*edge
        delta = points[:, None]-p
        d = dot(delta, delta)
        take = d < dist
        best[take] = p[take]
        dist[take] = d[take]
    best[inside] = q[inside]
    diff = points[:, None]-best
    return best[np.arange(len(points)), dot(diff, diff).argmin(axis=1)]


def aligned_surface(v, f, base):
    """Scale uniformly. Try both forward conventions without reflecting the mesh."""
    v = v[f]
    extent = np.ptp(v.reshape(-1, 3), axis=0)
    if extent.min() <= 0 or not .42 < extent[0]/extent[1] < 1.15:
        raise ValueError("expected isolated Y-up head")
    center = (v.max((0, 1)) + v.min((0, 1)))/2
    target = (base.max(0)+base.min(0))/2
    tri = (v-center)*(np.ptp(base[:, 1])/extent[1])
    tri = tri[np.linalg.norm(normals(tri), axis=1) > 1e-10]
    if len(tri) < 12:
        raise ValueError("degenerate surface")
    probe = base[(base[:, 2] > .07) & (base[:, 1] > -.06)]
    options = []
    for direction in (1, -1):
        surface = target + tri*[direction, 1, direction]
        err = np.linalg.norm(closest(probe, surface)-probe, axis=1)
        options.append((np.median(err), direction, surface))
    options.sort(key=lambda t: t[0])
    score, direction, tri = options[0]
    if score > .022 or options[1][0]-score < .001:
        raise ValueError("poor or ambiguous orientation")
    return tri, direction


def basis(base, weights):
    """Smooth symmetric changes to width, height and depth, with a fixed neck."""
    xyz = base.copy()
    xyz[:, 0] = abs(xyz[:, 0])
    centers = np.array([(x, y, z) for x in (0, .068)
                        for y in (-.04, .025, .085, .155)
                        for z in (-.06, .04, .115)])
    delta = (xyz[:, None]-centers)/[.055, .048, .052]
    phi = np.exp(-.5*dot(delta, delta)) * (weights == 1)[:, None]
    return (phi*np.tanh(base[:, :1]/.04), phi, phi)


def safe_shape(base, f, delta):
    """Back off a deformation if it reverses faces or badly strains an edge."""
    edges = f[:, ((0, 1), (1, 2), (2, 0))].reshape(-1, 2)
    def lengths(p):
        return np.linalg.norm(p[edges[:, 0]]-p[edges[:, 1]], axis=1)
    n, size = normals(base[f]), lengths(base)
    for fraction in (1., .75, .5, .25, .125):
        p = base + fraction*delta
        ratio = lengths(p)/size
        if (ratio.min() > .70 and ratio.max() < 1.35 and
                np.all(dot(normals(p[f]), n) > .45*dot(n, n))):
            return p, fraction
    raise ValueError("unsafe deformation")


def register(v, faces, base, f, weights):
    tri, direction = aligned_surface(v, faces, base)
    active = weights == 1
    fields = basis(base, weights)
    current = base.copy()
    for _ in range(7):
        near = closest(current[active], tri)
        residual = np.linalg.norm(near-current[active], axis=1)
        w = 1/(1+(residual/.012)**2)
        offsets = near-base[active]
        delta = np.zeros_like(base)
        for k, field in enumerate(fields):
            x = field[active]
            lhs = x.T*w
            coef = np.linalg.solve(lhs@x + .55*np.eye(x.shape[1]), lhs@offsets[:, k])
            delta[:, k] = field@coef
        current, fraction = safe_shape(base, f, delta)
    err = np.linalg.norm(closest(current[active], tri)-current[active], axis=1)
    if np.median(err) > .012 or np.quantile(err, .9) > .028:
        raise ValueError("surface mismatch")
    return current, dict(direction=direction, median_mm=1000*float(np.median(err)),
                         p90_mm=1000*float(np.quantile(err, .9)), scale=fraction)


def train(shapes, base):
    if len(shapes) < 3:
        raise ValueError("need at least three distinct accepted heads")
    x = (np.asarray(shapes)-base).reshape(len(shapes), -1)
    mean = x.mean(axis=0)
    _, s, axes = np.linalg.svd(x-mean, full_matrices=False)
    count = min(16, int(np.sum(s > 1e-8)))
    if not count:
        raise ValueError("no shape variation")
    axes = axes[:count]
    # Keep the direction of each principal axis stable across SVD implementations.
    peak = np.argmax(abs(axes), axis=1)
    axes *= np.sign(axes[np.arange(count), peak])[:, None]
    return mean.reshape(base.shape), axes.reshape(count, *base.shape), s[:count]/np.sqrt(len(x)-1)


def collect(directory, base, f, weights):
    shapes, report, seen = [], {}, set()
    for path in sorted(directory.rglob("*")):
        if path.suffix.lower() != ".obj" or path.name.startswith("."):
            continue
        name = path.relative_to(directory).as_posix()
        try:
            v, faces = read_obj(path)
            shape, stats = register(v, faces, base, f, weights)
            key = hashlib.sha256(np.round(shape*10000).astype("<i4").tobytes()).digest()
            if key in seen:
                raise ValueError("duplicate fit at 0.1 mm resolution")
            seen.add(key)
            shapes.append(shape)
            report[name] = stats
        except (ValueError, np.linalg.LinAlgError) as error:
            report[name] = {"rejected": str(error)}
    return shapes, report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--heads", type=Path, help="directory of head-only OBJ files")
    source.add_argument("--control", action="store_true", help="use only the three scripted male fits")
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--budget", type=int, choices=[146, 222, 300], default=300)
    args = parser.parse_args()
    from head_comparison import sheet
    _, base, f, uv, weights = fitted("player", np.zeros(3), 1., budget=args.budget)
    if args.control:
        shapes = []
        for look in ("player", "street", "local"):
            _, v, faces, _, _ = fitted(look, np.zeros(3), 1., budget=args.budget)
            np.testing.assert_array_equal(faces, f)
            # Undo the collar placement difference before estimating variation.
            v -= v[weights == 0].mean(0)-base[weights == 0].mean(0)
            shapes.append(base+(v-base)*(weights == 1)[:, None])
        report = {"source": "Harbor scripted controls only"}
        label = "Control run   /   3 scripted Harbor heads   /   No GTA data"
    else:
        if not args.heads.is_dir():
            parser.error("head directory not found")
        shapes, report = collect(args.heads, base, f, weights)
        label = f"Registered head meshes   /   {len(shapes)} accepted"
    args.out.mkdir(exist_ok=True, parents=True)
    (args.out/"registration.json").write_text(json.dumps(report, indent=2))
    mean, axes, std = train(shapes, base)
    samples = [("Scripted", base)]
    for name, coeff in [("PCA mean", 0), ("PC1  -1.5 SD", -1.5), ("PC1  +1.5 SD", 1.5)]:
        shape, fraction = safe_shape(base, f, mean+coeff*axes[0]*std[0])
        if fraction < 1:
            name += f"  x {fraction:g}"
        samples.append((name, shape))
    np.savez_compressed(args.out/"model.npz", base=base, faces=f, uv=uv, weights=weights,
                        mean_delta=mean, components=axes, std=std, source=label,
                        examples=np.stack([v for _, v in samples]))
    sheet(samples, f, uv, paint_head("player")[0], label, args.out/"comparison.png")
    print(label, len(f), "triangles", len(std), "components")


if __name__ == "__main__":
    main()
