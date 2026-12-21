"""Fit the Harbor P2 GLBs to the existing Y-up Mixamo bind pose."""

import json
from pathlib import Path
from typing import NamedTuple

import numpy as np
from scipy.sparse import coo_matrix, diags
from scipy.sparse.csgraph import connected_components, dijkstra
from scipy.sparse.linalg import factorized


class Fit(NamedTuple):
    label: str
    arm: list
    underarm: int
    crotch: int
    ankle: int
    clearance: float
    sleeve: float
    taper: float


# Landmarks in thousandths of standing height, measured from the crown down.
# Shoulder, elbow, wrist, fingertip, underarm cut, crotch and ankle centre.
# Clearance, sleeve allowance and end of hand taper are in bind metres.
# Positive X is the actor's left. The other side mirrors this measurement.
CAST = {
    "player": Fit(
        "Mechanic",
        [(103, 203, -11), (164, 333, -11), (228, 462, 29), (260, 571, 49)],
        284,
        571,
        86,
        0.042,
        0.024,
        0.84,
    ),
    "street": Fit(
        "Courier",
        [(96, 201, -30), (174, 332, -31), (251, 450, -20), (297, 554, -7)],
        278,
        572,
        102,
        0.055,
        0.050,
        1.29,
    ),
    "woman": Fit(
        "Local",
        [(91, 192, -23), (162, 329, -25), (231, 440, 0), (261, 548, 11)],
        226,
        519,
        92,
        0.045,
        0,
        1.29,
    ),
    "local": Fit(
        "TowDriver",
        [(129, 214, -34), (204, 359, -20), (270, 472, 18), (319, 608, 41)],
        310,
        591,
        99,
        0.105,
        0.089,
        1.29,
    ),
}


def read_glb(path):
    """Read the P2 export's single, untransformed mesh and embedded atlas."""
    raw = path.read_bytes()
    assert raw[:4] == b"glTF" and raw[16:20] == b"JSON"
    end = 20 + int.from_bytes(raw[12:16], "little")
    gltf = json.loads(raw[20:end])
    assert raw[end + 4 : end + 8] == b"BIN\0"
    (node,) = gltf["nodes"]
    assert node["mesh"] == 0 and not {"matrix", "translation", "rotation", "scale"} & node.keys()
    (primitive,) = gltf["meshes"][0]["primitives"]
    assert primitive.get("mode", 4) == 4

    def view(index):
        info = gltf["bufferViews"][index]
        assert info["buffer"] == 0 and "byteStride" not in info
        start = end + 8 + info.get("byteOffset", 0)
        return raw[start : start + info["byteLength"]]

    def array(index):
        a = gltf["accessors"][index]
        dtype = {5123: "<u2", 5125: "<u4", 5126: "<f4"}[a["componentType"]]
        width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3}[a["type"]]
        return (
            np.frombuffer(view(a["bufferView"]), dtype, a["count"] * width, a.get("byteOffset", 0))
            .reshape(-1, width)
            .copy()
        )

    (image,) = gltf["images"]
    assert image["mimeType"] == "image/jpeg"
    attrs = primitive["attributes"]
    uv = array(attrs["TEXCOORD_0"])
    uv[:, 1] = 1 - uv[:, 1]  # glTF texture origin is top left.
    return (
        array(attrs["POSITION"]),
        array(primitive["indices"]).reshape(-1, 3),
        uv,
        view(image["bufferView"]),
    )


def smooth(x, start, end):
    t = np.clip((x - start) / (end - start), 0, 1)
    return t * t * (3 - 2 * t)


def arm_mask(p, edges, cut):
    """Follow mesh connectivity into both sleeves, even near the ribs."""
    a, b = edges.T
    valid = np.minimum(p[a, 1], p[b, 1]) > cut
    graph = coo_matrix((np.ones(valid.sum()), (a[valid], b[valid])), shape=(len(p),) * 2)
    _, group = connected_components(graph, directed=False)
    left, right = group[p[:, 0].argmax()], group[p[:, 0].argmin()]
    arms = (group == left) | (group == right)
    assert left != right and not arms[p[:, 1].argmax()]
    length = np.linalg.norm(p[a] - p[b], axis=1)
    mesh = coo_matrix((length, (a, b)), shape=graph.shape).tocsr()
    distance = dijkstra(mesh, directed=False, indices=np.flatnonzero(arms), min_only=True)
    torso = (p[:, 1] > cut) & ~arms
    body = dijkstra(mesh, directed=False, indices=np.flatnonzero(torso), min_only=True)
    return smooth(body - distance, -72, 64)


def relax(source, target, edges, freedom):
    """As-rigid-as-possible fit through the shoulder and underarm transition."""
    i, j = np.vstack((edges, edges[:, ::-1])).T
    diff = source[i] - source[j]
    n = len(source)
    graph = coo_matrix((np.ones(len(i)), (i, j)), shape=(n, n)).tocsr()
    pin = 0.3 + 40 * (1 - freedom) ** 6
    solve = factorized((diags(np.bincount(i) + pin) - graph).tocsc())
    # Open the sleeves progressively. Starting the solve with the full
    # rotation can invert the narrow rolled cuffs on the tow driver.
    result = source
    for step in range(60):
        blend = min(1.0, (step + 1) / 40)
        cov = np.zeros((n, 3, 3))
        np.add.at(cov, i, (result[i] - result[j])[:, :, None] * diff[:, None, :])
        u, _, vt = np.linalg.svd(cov)
        u[:, :, 2] *= np.linalg.det(u @ vt)[:, None]
        rot = u @ vt
        rhs = pin[:, None] * (source + (target - source) * blend)
        np.add.at(rhs, i, np.einsum("ijk,ik->ij", 0.5 * (rot[i] + rot[j]), diff))
        result = solve(rhs)
    return result


def fit(p, edges, model, rig):
    """Straighten the legs and open the A-pose onto the shared T-pose."""
    landmarks, cut, groin, ankle = model.arm, model.underarm, model.crotch, model.ankle
    x, d, z = p.T
    sign = np.sign(x)
    X = abs(x)
    arm = arm_mask(p, edges, cut)
    # The crown is far from both seeds, so limit the geodesic blend to
    # the shoulder region. Neither neck nor hair should follow the arms.
    sx, sd, _ = landmarks[0]
    arm *= smooth(X, sx - 47, sx + 8) * smooth(d, sd - 66, sd - 9)
    width = min(1.0, 110 / landmarks[0][0])
    h = np.interp(
        d, [0, 130, landmarks[0][1], groin, 735, 952, 1000], [1.82, 1.58, 1.44, 0.898, 0.5315, 0.0873, 0]
    )
    # Keep inner seams separate while drawing the spread feet under the hips.
    lower = smooth(d, groin - 75, 930)
    offset = (ankle * 0.00182 - 0.082) * lower
    lateral = X * 0.00182 * (1 - (1 - width) * smooth(d, 110, 200) * smooth(d, 710, 400))
    lateral -= offset * np.minimum(1, lateral / np.maximum(offset + 0.026, 0.026))
    depth = z * 0.00182 + np.interp(d, [0, 170, 440, 720, 930, 1000], [0, -0.015, 0, 0.009, 0.021, 0.021])
    torso = np.column_stack((sign * lateral, h, depth))

    guide = np.asarray(landmarks)
    axis = np.diff(guide[:, :2], axis=0)
    lengths = np.linalg.norm(axis, axis=1)
    axis = axis / lengths[:, None]
    line = np.column_stack((X, d)) - guide[0, :2]
    # Project onto the centreline. Use depth along the limb to undo the
    # forward bend of the forearm without flattening the palm.
    along = line @ axis[0]
    dist = np.r_[0, np.cumsum(lengths)]
    for i in (1, 2):
        section = (np.column_stack((X, d)) - guide[i, :2]) @ axis[i] + dist[i]
        along += smooth(along, dist[i] - 32, dist[i] + 32) * (section - along)
    centre = np.array([np.interp(along, dist, v) for v in guide.T])
    normal = np.array([np.interp(along, dist, (a[0], a[1], a[2], a[2])) for a in axis.T])
    transverse = ((X - centre[0]) * normal[1] - (d - centre[1]) * normal[0]) * 0.00182
    shoulder = rig["LeftArm"]
    target = [shoulder[0], rig["LeftForeArm"][0], rig["LeftHand"][0], rig["LeftHandMiddle4"][0]]
    span = np.interp(along, dist, target) + np.minimum(along, 0) * 0.00182
    # Clearance above the arm axis becomes lateral clearance in idle.
    ease = smooth(span, 0.14, 0.335) * smooth(span, model.taper, 0.53)
    transverse += ease * model.clearance
    span += model.sleeve * smooth(along, -88, 85) * smooth(along, 296, 145)
    extended = np.column_stack(
        (sign * span, shoulder[1] + transverse, shoulder[2] + (z - centre[2]) * 0.00182)
    )
    bind = torso + (extended - torso) * arm[:, None]
    freedom = smooth(X, 45, sx - 4) * smooth(d, 120, sd - 13) * smooth(d, cut + 10, cut - 53)
    source = p * np.array([0.00182, -0.00182, 0.00182]) + [0, 1.82, 0]
    relaxed = relax(source, bind, edges, freedom)
    relaxed[freedom == 0] = bind[freedom == 0]
    return relaxed, arm, transverse - ease * model.clearance


def skin(p, arm, depth, palm_height, names, rig):
    """Partition weights down each chain, then keep four influences per vertex."""
    x, y, z = p.T
    X = abs(x)
    weights = np.zeros((len(p), len(names)))

    def chain(amount, first, *steps):
        for bone, fraction in steps:
            weights[:, names.index(first)] += amount * (1 - fraction)
            first, amount = bone, amount * fraction
        weights[:, names.index(first)] += amount

    legs = smooth(y, 1.085, 0.815)
    split = smooth(x, -0.063, 0.063)
    split = split + ((x >= 0) - split) * smooth(y, 0.921, 0.829)
    clavicle = smooth(y, 1.26, 1.435) * smooth(X, 0.042, 0.148) * smooth(depth, 127, 153)
    arms = np.maximum(arm, smooth(X, 0.18, 0.275) * smooth(y, 1.24, 1.36))
    neck = smooth(y, 1.475, 1.555) * (1 - smooth(depth, 115, 134) * smooth(X, 0.073, 0.143))
    core = (1 - arms) * (1 - clavicle) * (1 - legs)
    chain(
        core,
        "Hips",
        ("Spine", smooth(y, 1.035, 1.19)),
        ("Spine1", smooth(y, 1.16, 1.275)),
        ("Spine2", smooth(y, 1.26, 1.39)),
        ("Neck", neck),
        ("Head", smooth(y, 1.535, 1.605)),
    )
    for side, mask in (("Left", x >= 0), ("Right", x < 0)):
        share = split if side == "Left" else 1 - split
        chain(
            legs * share * (1 - arms) * (1 - clavicle),
            side + "UpLeg",
            (side + "Leg", smooth(y, 0.633, 0.43)),
            (side + "Foot", smooth(y, 0.195, 0.069)),
            (side + "ToeBase", smooth(z, 0.046, 0.128)),
        )
        amount = mask * (arms + (1 - arms) * clavicle)
        elbow = rig[side + "ForeArm"]
        hand = rig[side + "Hand"]
        fingers = smooth(X, abs(hand[0]) + 0.045, abs(hand[0]) + 0.115)
        thumb = smooth(z - hand[2], 0.013, 0.044) * smooth(palm_height, 0.01, -0.026)
        chain(
            amount,
            side + "Shoulder",
            (side + "Arm", smooth(X, 0.111, 0.285)),
            (side + "ForeArm", smooth(X, abs(elbow[0]) - 0.085, abs(elbow[0]) + 0.085)),
            (side + "Hand", smooth(X, abs(hand[0]) - 0.041, abs(hand[0]) + 0.035)),
        )
        # The low-poly hand has a separate thumb and a joined finger surface.
        palm = weights[:, names.index(side + "Hand")].copy()
        curl = palm * fingers * (1 - thumb) * 0.19
        pinch = palm * thumb * smooth(X, 0.736, 0.792) * 0.23
        weights[:, names.index(side + "Hand")] -= curl + pinch
        chain(curl, side + "HandMiddle1", (side + "HandMiddle2", smooth(X, 0.833, 0.881)))
        chain(pinch, side + "HandThumb1", (side + "HandThumb2", smooth(X, 0.758, 0.797)))
    np.testing.assert_allclose(weights.sum(axis=1), 1)
    top = np.argsort(-weights, axis=1, kind="stable")[:, :4]
    w = np.take_along_axis(weights, top, axis=1)
    w[w < 0.001] = 0
    return np.asarray(names)[top], w / w.sum(axis=1, keepdims=True)


def make(look, rig, directory, temp):
    model = CAST[look]
    v, triangles, uv, jpeg = read_glb(Path(directory) / f"Harbor-P2-{model.label}.glb")
    # Weld only for fitting. UV seam copies must move and shade together.
    v, remap = np.unique(v, axis=0, return_inverse=True)
    remap = remap.ravel()
    f = remap[triangles]
    edges = np.unique(np.sort(np.vstack((f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]])), axis=1), axis=0)
    p = v.astype(float) * 1000 / v[:, 1].max()
    p[:, 1] = 1000 - p[:, 1]
    bind, arm, palm_height = fit(p, edges, model, rig.points)
    joints, weights = skin(bind, arm, p[:, 1], palm_height, rig.names, rig.points)
    a, b, c = bind[f].transpose(1, 0, 2)
    normals = np.zeros_like(bind)
    for corner in f.T:
        np.add.at(normals, corner, np.cross(b - a, c - a))
    normals /= np.linalg.norm(normals, axis=1, keepdims=True)
    (temp / "Body.jpg").write_bytes(jpeg)
    return bind[remap], normals[remap], triangles, uv, joints[remap], weights[remap]
