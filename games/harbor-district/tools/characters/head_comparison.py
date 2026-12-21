"""Orthographic CPU renderer with a shared camera, head atlas, and lighting."""
import numpy as np
from PIL import Image, ImageDraw, ImageFont

from head_paint import PAD


def unit(v):
    return v/np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-12)


def render(points, f, uv, texture, yaw, size=384):
    angle = np.deg2rad(yaw)
    c, s = np.cos(angle), np.sin(angle)
    v = (points-[0., .062, .012]) @ np.array([[c,0,s],[0,1,0],[-s,0,c]])
    normal = np.zeros_like(v)
    a, b, d = v[f].transpose(1, 0, 2)
    flat = unit(np.cross(b-a, d-a))
    for k in range(3):
        np.add.at(normal, f[:, k], flat)
    normal = unit(normal)
    n = 2*size
    screen = n*(.5 + v[:, :2]*[3.1,-3.1])
    canvas = np.zeros((n, n, 3), dtype=np.uint8)
    canvas[:] = [29, 38, 48]
    depth = np.full((n, n), -np.inf)
    pixels = np.asarray(texture) if texture is not None else None
    for face, face_normal in zip(f, flat):
        if face_normal[2] <= 0:
            continue
        p, q, r = screen[face]
        x0, y0 = np.maximum(0, np.floor(screen[face].min(0)).astype(int))
        x1, y1 = np.minimum(n, np.ceil(screen[face].max(0)).astype(int))
        if x1 <= x0 or y1 <= y0:
            continue
        y, x = np.mgrid[y0:y1, x0:x1]
        a, b = q-p, r-p
        det = a[0]*b[1]-a[1]*b[0]
        if abs(det) < 1e-10:
            continue
        dx, dy = x+.5-p[0], y+.5-p[1]
        u = (dx*b[1]-dy*b[0])/det
        w = (dy*a[0]-dx*a[1])/det
        keep = (u>=0) & (w>=0) & (u+w<=1)
        x, y = x[keep], y[keep]
        bc = np.column_stack(((1-u-w)[keep], u[keep], w[keep]))
        z = bc@v[face, 2]
        keep = z > depth[y, x]
        x, y, bc = x[keep], y[keep], bc[keep]
        depth[y, x] = z[keep]
        smooth = unit(.84*(bc@normal[face])+.16*face_normal)
        light = np.maximum(0., smooth@unit(np.array([-.55,.70,.70])))
        rim = np.maximum(0., smooth@unit(np.array([.88,.5,-.4])))
        if pixels is None:
            rgb = np.array([222., 201., 174.])*(.34+.67*light[:, None])
        else:
            coords = PAD + (bc@uv[face])*(np.array(texture.size)-2*PAD)
            tx, ty = np.floor(coords).astype(int).T
            rgb = pixels[ty, tx]*(.73+.39*light[:, None])
        canvas[y, x] = np.clip(rgb+rim[:, None]**3*[45., 55., 66.], 0, 255)
    return Image.fromarray(canvas).resize((size, size), Image.Resampling.LANCZOS)


def font(size, bold=False):
    for path in (("DejaVuSans-Bold.ttf" if bold else "DejaVuSans.ttf"),
                 ("/System/Library/Fonts/Supplemental/Arial Bold.ttf" if bold else
                  "/System/Library/Fonts/Supplemental/Arial.ttf")):
        try:
            return ImageFont.truetype(path, size)
        except OSError:
            pass
    return ImageFont.load_default()


def sheet(samples, f, uv, texture, label, path):
    size, gap = 384, 10
    views = [("FRONT", 0, None), ("PROFILE", 90, None), ("SAME TEXTURE", 32, texture)]
    width = 64+(size+gap)*len(samples)-gap
    out = Image.new("RGB", (width, 210+len(views)*(size+54)), "#101820")
    draw = ImageDraw.Draw(out)
    draw.text((32, 24), "Harbor    /    Head shape comparison", fill="#f3f5f7", font=font(42, True))
    draw.text((34, 86), f"{label}     /     {len(f)} triangles each",
              fill="#a9c5cb", font=font(24))
    for col, (name, points) in enumerate(samples):
        x = 32+col*(size+gap)
        draw.text((x, 148), name, font=font(26, True), fill="#ffca82" if col==0 else "#93e0ce")
        for row, (title, angle, paint) in enumerate(views):
            y = 228+row*(size+54)
            if col == 0:
                draw.text((x, y-31), title, font=font(17, True), fill="#a9c5cb")
            out.paste(render(points, f, uv, paint, angle, size), (x, y))
    out.save(path)
