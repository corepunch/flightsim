"""Fit captured bench takes to native Harbor skins against the shipped HPR5."""
import hashlib
import json
import plistlib
from pathlib import Path

import numpy as np

from bench_contact import boxes, tri_box


SOURCE_SHA = '1acd3e21201c577a182d2ac144d3f513ee5e6cb7e7510e3dfbce991a21817b63'
SOURCE_COMMIT = 'f80b04d384d4ec8922c88deada878c88597a3cf9'
ROOT_PATHS_SHA = 'ea96d3c91e457a00889206318dd2958e0611d26254e84df9765b37c7b13b6847'
BENCH_SHA = '8253e8d9e2f7c6b1d5559dd7a82feaa0555b678ab37f36457e5536aa4a405326'
STOCK_KEYS = {
    'male': {'cruz', 'drew', 'hank', 'hoodie', 'local', 'rico', 'street'},
    'female': {'mara', 'ruth', 'vera', 'woman'},
}
SAMPLES = 4
LIFT_STEP = .25 / 30
# All-profile skin displacement limit enforced by CookCompactOffsetTracks.
COMPACT_ERROR = .0005


def digest(data):
    return hashlib.sha256(data).hexdigest()


def read_takes(base, family, rig, manifest):
    actions = base / '.local/harbor-district/animations' / family / 'actions'
    index = json.loads((actions / 'index.json').read_text())
    bind = np.ascontiguousarray(rig['bind'].transpose(0, 2, 1), dtype='<f8')
    if len(bind) != 65 or index['bindSHA256'] != digest(bind.tobytes()):
        raise ValueError(f'Native bench bind mismatch for {family}')
    if set(index['bench']) != STOCK_KEYS[family]:
        raise ValueError(f'Unexpected captured bench candidates for {family}')
    for key, entry in sorted(index['bench'].items()):
        path = f'bench/{key}.plist'
        if entry['file'] != path:
            raise ValueError(f'Invalid bench asset path for {key}')
        raw = (actions / path).read_bytes()
        if entry['sha256'] != digest(raw):
            raise ValueError(f'Bench asset hash mismatch for {key}')
        take = plistlib.loads(raw)
        frames = manifest['frames']
        if (take['sourceAttribution']['sha256'] != SOURCE_SHA
                or take['sourceAttribution']['commit'] != SOURCE_COMMIT
                or take['fps'] != manifest['fps'] or take['loop'] is not False
                or take.get('groundBlendInEnd', 0) != 0 or take.get('groundBlendOutSeconds', 0) != 0
                or not np.isclose(take['duration'], (frames - 1) / take['fps'])
                or entry['frames'] != frames or len(take['frames']) != frames
                or any(len(frame) != 65 * 16 * 8 for frame in take['frames'])):
            raise ValueError(f'Invalid source or clock for {key}')
        world = np.frombuffer(b''.join(take['frames']), '<f8').reshape(frames, 65, 4, 4)
        world = world.swapaxes(-1, -2)
        rotation = world[..., :3, :3]
        if (not np.all(np.isfinite(world)) or not np.allclose(world[..., 3, :], [0, 0, 0, 1], atol=1e-8)
                or not np.allclose(rotation.swapaxes(-1, -2) @ rotation, np.eye(3), atol=1e-6)
                or not np.allclose(np.linalg.det(rotation), 1, atol=1e-6)):
            raise ValueError(f'Non-rigid captured bench pose for {key}')
        row = manifest['cast'][key]
        root = np.asarray(row['rootMM'])
        if row['take'] != f'bench-{key}':
            raise ValueError(f'Unexpected stock bench root provenance for {key}')
        if (root.shape != (frames, 2) or root.dtype.kind != 'i'
                or np.max(np.abs(root[:, 0])) > 120 or np.min(root[:, 1]) < 130
                or np.max(root[:, 1]) > 820
                or np.max(np.linalg.norm(np.diff(root, axis=0), axis=1)) > 70
                or np.linalg.norm(root[manifest['idleStart']] - root[manifest['idleEnd']]) > 20
                or abs(root[0, 1] - 680) > 20 or root[-1, 1] <= 700):
            raise ValueError(f'Invalid pinned root path for {key}')
        yield key, take, world, root * .001


def align(a, b):
    """Shortest rotation between the old and fitted bone directions."""
    a = a / np.linalg.norm(a, axis=-1, keepdims=True)
    b = b / np.linalg.norm(b, axis=-1, keepdims=True)
    cross = np.cross(a, b)
    dot = np.sum(a * b, axis=-1)
    if np.any(dot < -.999):
        raise ValueError('Bench calibration would reverse a recorded limb')
    skew = np.zeros((*cross.shape[:-1], 3, 3))
    skew[..., 0, 1], skew[..., 1, 0] = -cross[..., 2], cross[..., 2]
    skew[..., 0, 2], skew[..., 2, 0] = cross[..., 1], -cross[..., 1]
    skew[..., 1, 2], skew[..., 2, 1] = -cross[..., 0], cross[..., 0]
    return np.eye(3) + skew + (skew @ skew) / (1 + dot)[..., None, None]


def solve_limb(origin, knee, ankle, target, lengths):
    """Place two rigid bones along the recorded bend plane."""
    delta = target - origin
    distance = np.linalg.norm(delta, axis=-1)
    direction = delta / distance[:, None]
    first, second = lengths
    reach = np.clip(distance, abs(first - second) + 1e-5, first + second - 1e-5)
    pole = knee - origin
    pole -= np.sum(pole * direction, axis=-1)[:, None] * direction
    size = np.linalg.norm(pole, axis=-1)
    if np.any(size < 1e-6) or np.any(distance < 1e-6):
        raise ValueError('Indeterminate bend plane in bench capture')
    along = (first**2 - second**2 + reach**2) / (2 * reach)
    bend = np.sqrt(np.maximum(0, first**2 - along**2))
    return (origin + along[:, None] * direction + (bend / size)[:, None] * pole,
            origin + reach[:, None] * direction)


def chain(rig, side, names):
    ids = tuple(rig['names'].index(side + name) for name in names)
    positions = rig['bind'][list(ids), :3, 3]
    lengths = np.linalg.norm(np.diff(positions, axis=0), axis=-1)
    parents = rig['parents']
    descendants = {ids[-1]}
    for joint, parent in enumerate(parents):
        if parent in descendants:
            descendants.add(joint)
    return ids, lengths, sorted(descendants)


def skinned(skin, mesh):
    points, joints, weights = mesh
    homogeneous = np.column_stack((points, np.ones(len(points))))
    vertices = np.zeros((len(skin), len(points), 3))
    for influence in range(weights.shape[1]):
        active = weights[:, influence] > 0
        vertices[:, active] += (np.einsum('fvij,vj->fvi',
            skin[:, joints[active, influence], :3], homogeneous[active])
            * weights[active, influence, None])
    return vertices


def restrict_mesh(mesh, mask):
    return tuple(stream[mask] for stream in mesh)


def bounded_lift(required, limit):
    """Spread a clearance correction across neighboring recorded poses."""
    # The correction adds at most 0.25m/s of vertical motion. Propagate
    # obstacle support both toward approach and toward the recorded rise.
    ramp = np.arange(len(required)) * LIFT_STEP
    before = np.maximum.accumulate(required + ramp) - ramp
    after = np.maximum.accumulate((required - ramp)[::-1])[::-1] + ramp
    return np.minimum(np.maximum(before, after), limit)


def calibrate_take(world, root, rig, mesh, faces, manifest):
    """Fit the captured pelvis vertically while preserving the original XZ path."""
    points = mesh[0]
    hips = rig['names'].index('Hips')
    hip = rig['bind'][hips, :3, 3]
    inverse = np.linalg.inv(rig['bind'])
    legs = [chain(rig, side, ('UpLeg', 'Leg', 'Foot')) for side in ('Left', 'Right')]
    arms = [chain(rig, side, ('Arm', 'ForeArm', 'Hand')) for side in ('Left', 'Right')]
    clocks = slice(manifest['idleStart'], manifest['idleEnd'] + 1)
    base_skin = world @ inverse
    foot_targets = []
    limit = np.full(len(world), np.inf)
    for (ids, lengths, _), side in zip(legs, (points[:, 0] > 0, points[:, 0] < 0)):
        a, _, c = ids
        sole = skinned(base_skin, restrict_mesh(mesh, (points[:, 1] < .04) & side))
        foot = world[:, c, :3, 3].copy()
        foot[:, 1] += .002 - sole[..., 1].min(axis=1)
        horizontal = world[:, a, (0, 2), 3] - foot[:, (0, 2)]
        vertical = np.sqrt(np.maximum(0, (lengths.sum() - .0003)**2 - np.sum(horizontal**2, axis=1)))
        limit = np.minimum(limit, foot[:, 1] + vertical - world[:, a, 1, 3])
        foot_targets.append(foot)

    source_pelvis = world[:, hips, 1, 3]
    seated_height = source_pelvis[clocks].max()
    stand_height = min(source_pelvis[0], source_pelvis[-1])
    knee_depth = stand_height - seated_height
    if knee_depth < .15:
        raise ValueError('Captured bench take lacks standing-to-seated travel')
    contact = np.clip((stand_height - source_pelvis - knee_depth * .25) /
                      (knee_depth * .74), 0, 1)
    contact = contact**2 * (3 - 2 * contact)
    lift = np.minimum(np.zeros(len(world)), limit)

    def evaluate(lift, carry_wrists):
        fitted = world.copy()
        fitted[:, :, 1, 3] += lift[:, None]
        for (ids, lengths, children), target in zip(legs, foot_targets):
            a, b, c = ids
            origin, knee, ankle = [fitted[:, joint, :3, 3].copy() for joint in ids]
            middle, end = solve_limb(origin, knee, ankle, target, lengths)
            fitted[:, a, :3, :3] = align(knee-origin, middle-origin) @ fitted[:, a, :3, :3]
            fitted[:, b, :3, :3] = align(ankle-knee, end-middle) @ fitted[:, b, :3, :3]
            fitted[:, b, :3, 3] = middle
            fitted[..., 3][:, children, :3] += (end-ankle)[:, None]
        if carry_wrists:
            for (leg, _, _), (arm, lengths, children) in zip(legs, arms):
                thigh, knee, _ = leg
                a, b, c = arm
                old_hip, old_knee, old_wrist = [world[:, j, :3, 3] for j in (thigh, knee, c)]
                old_axis = old_knee - old_hip
                relative = old_wrist - old_hip
                fraction = np.sum(relative * old_axis, axis=1) / np.sum(old_axis**2, axis=1)
                radial = relative - fraction[:, None] * old_axis
                closeness = np.clip((.19 - np.linalg.norm(radial, axis=1)) / .045, 0, 1)
                weight = contact * closeness * np.clip(fraction/.28, 0, 1) * np.clip((1-fraction)/.22, 0, 1)
                start, elbow, wrist = [fitted[:, j, :3, 3].copy() for j in arm]
                new_hip, new_knee = [fitted[:, j, :3, 3] for j in (thigh, knee)]
                new_axis = new_knee - new_hip
                target = new_hip + fraction[:, None] * new_axis + np.einsum(
                    'fij,fj->fi', align(old_axis, new_axis), radial)
                target = wrist + weight[:, None] * (target - wrist)
                mid, end = solve_limb(start, elbow, wrist, target, lengths)
                fitted[:, a, :3, :3] = align(elbow-start, mid-start) @ fitted[:, a, :3, :3]
                fitted[:, b, :3, :3] = align(wrist-elbow, end-mid) @ fitted[:, b, :3, :3]
                fitted[:, b, :3, 3] = mid
                fitted[..., 3][:, children, :3] += (end-wrist)[:, None]
        return fitted

    def contact_height(lift):
        skin = evaluate(lift, False) @ inverse
        skin[:, :, 0, 3] += root[:, 0, None]
        skin[:, :, 2, 3] += root[:, 1, None]
        return seat_support(skinned(skin, mesh), faces, points, hip, front_margin=.012)

    # Carry the fitted seated offset into the captured descent and rise; do
    # not independently pull the actor down toward the front lip at approach.
    board = contact_height(lift)
    offset = min(0, .457 - np.median(board[clocks]))
    lift = np.minimum(lift + offset * contact**3, limit)
    for _ in range(10):
        board = contact_height(lift)
        error = np.where(np.isfinite(board), .457 - board, 0)
        step = np.where((error > 0) | (contact > .995), error, 0)
        updated = np.minimum(lift + np.clip(step, -.075, .075), limit)
        if np.max(np.abs(updated - lift)) < .00025:
            break
        lift = updated
    return evaluate(bounded_lift(lift, limit), True)


def sample_skin(world, root, rig):
    """Match the player's local translation lerp, quaternion slerp and FK."""
    parents = rig['parents']
    local = world.copy()
    local[:, 1:] = np.linalg.solve(world[:, parents[1:]], world[:, 1:])
    a, b = local[:-1], local[1:]
    start, end = a[..., :3, :3], b[..., :3, :3]
    relative = start.swapaxes(-1, -2) @ end
    cosine = np.clip((np.trace(relative, axis1=-2, axis2=-1) - 1) * .5, -1, 1)
    angle = np.arccos(cosine)
    if not np.all(np.isfinite(local)) or np.any(angle > np.pi * .9):
        raise ValueError('Invalid rotation step in captured bench take')
    # Rodrigues' formula using the skew part of the relative rotation.
    skew = (relative - relative.swapaxes(-1, -2)) * .5
    scale = np.sinc(angle / np.pi)
    generator = skew / scale[..., None, None]
    squared = generator @ generator
    samples = np.empty(((len(world) - 1) * SAMPLES + 1, *world.shape[1:]))
    for i in range(SAMPLES):
        t = i / SAMPLES
        target = samples[i:-1:SAMPLES]
        target[:] = (1 - t) * a + t * b
        first = (t * np.sinc(t * angle / np.pi))[..., None, None]
        second = (.5 * (t * np.sinc(t * angle / (2 * np.pi)))**2)[..., None, None]
        target[..., :3, :3] = start @ (np.eye(3) + first * generator + second * squared)
    samples[-1] = local[-1]
    for joint, parent in enumerate(parents[1:], 1):
        samples[:, joint] = samples[:, parent] @ samples[:, joint]
    clock = np.arange(len(samples)) / SAMPLES
    # The renderer's model rotation and bench actor facing cancel. The path
    # therefore adds in bench-local XZ without scaling or a ground correction.
    samples[:, :, 0, 3] += np.interp(clock, np.arange(len(root)), root[:, 0])[:, None]
    samples[:, :, 2, 3] += np.interp(clock, np.arange(len(root)), root[:, 1])[:, None]
    return samples @ np.linalg.inv(rig['bind'])


def seat_support(seated, faces, points, hip, front_margin=0):
    lo, hi = np.array(boxes[0][1]), np.array(boxes[0][2])
    hi[2] += front_margin
    lower_body = (np.abs(points[:, 0] - hip[0]) <= .29) & (
        (points[:, 1] >= hip[1] - .20) & (points[:, 1] <= hip[1] + .05))
    faces = faces[np.any(lower_body[faces], axis=1)]
    if not len(faces):
        raise ValueError('Native mesh has no pelvis/thigh surface')
    candidates = seated[:, np.unique(faces)]
    inside = ((candidates[..., 0] >= lo[0]) & (candidates[..., 0] <= hi[0])
              & (candidates[..., 2] >= lo[2]) & (candidates[..., 2] <= hi[2]))
    support = np.where(inside, candidates[..., 1], np.inf).min(axis=1)
    edges = np.unique(np.sort(faces[:, ((0, 1), (1, 2), (2, 0))].reshape(-1, 2), axis=1), axis=0)
    a, b = seated[:, edges[:, 0]], seated[:, edges[:, 1]]
    for axis, other in ((0, 2), (2, 0)):
        for boundary in (lo[axis], hi[axis]):
            crosses = (a[..., axis] - boundary) * (b[..., axis] - boundary) < 0
            t = np.divide(boundary - a[..., axis], b[..., axis] - a[..., axis],
                          out=np.zeros_like(a[..., axis]), where=crosses)
            coordinate = a[..., other] + t * (b[..., other] - a[..., other])
            inside = crosses & (coordinate >= lo[other]) & (coordinate <= hi[other])
            cut = np.where(inside, a[..., 1] + t * (b[..., 1] - a[..., 1]), np.inf)
            support = np.minimum(support, cut.min(axis=1))
    return support


def first_collision(vertices, faces):
    minimum, maximum = vertices.min(axis=1), vertices.max(axis=1)
    first = None
    for name, low, high in boxes:
        low, high = np.array(low) - COMPACT_ERROR, np.array(high) + COMPACT_ERROR
        overlaps = np.all(minimum <= high, axis=1) & np.all(maximum >= low, axis=1)
        for i in np.flatnonzero(overlaps):
            if first is not None and i >= first[1]:
                break
            if tri_box(vertices[i], faces, low, high):
                first = name, i
                break
    if first is None:
        return None
    return first[0], float(first[1] / SAMPLES)


def assess(skin, mesh, faces, idle, seat_top, hip):
    points, joints, weights = mesh
    vertices = skinned(skin, mesh)

    soles = np.column_stack([
        vertices[:, (points[:, 1] < .04) & mask, 1].min(axis=1)
        for mask in (points[:, 0] > 0, points[:, 0] < 0)
    ])
    seam = np.linalg.norm(vertices[idle.start] - vertices[idle.stop - 1], axis=1).max()
    # Require contact from the pelvis/thigh surface, even when its lowest
    # edge crosses into the board between vertices. Test every triangle for
    # penetration independently of this contact region.
    support = seat_support(vertices[idle], faces, points, hip)

    limits = (float(soles.min()), float(soles.max()), float(seam),
              float(support.min() - seat_top), float(support.max() - seat_top))
    # Keep the stock packaged 8 mm sole penetration and 16 mm repeated-mesh
    # limits, as well as the 18 mm stock cap on foot lift. The seat uses
    # the stock collision slab's 3 mm clothing allowance and a 15 mm contact
    # gap limit, checked throughout the whole repeated sitting interval.
    collision = first_collision(vertices, faces)
    valid = (limits[0] >= -.008 + COMPACT_ERROR and limits[1] <= .018 - COMPACT_ERROR
             and limits[2] <= .016 - 2 * COMPACT_ERROR
             and limits[3] >= -.003 + COMPACT_ERROR and limits[4] <= .015 - COMPACT_ERROR
             and collision is None)
    return valid, limits, collision


def profile_faces(rig, profile):
    packet = rig['models'][profile]
    raw = Path(packet['path']).read_bytes()
    if digest(raw) != packet['sha256']:
        raise ValueError(f'Native model changed during bench calibration for {profile}')
    elements = plistlib.loads(raw)['elements']
    return np.frombuffer(b''.join(item['triangles'] for item in elements), '<u4').reshape(-1, 3)


def verify_calibration(source, fitted, rig):
    parents = rig['parents']
    rest_local = np.linalg.solve(rig['bind'][parents[1:]], rig['bind'][1:])
    fitted_local = np.linalg.solve(fitted[:, parents[1:]], fitted[:, 1:])
    rest_lengths = np.linalg.norm(rest_local[:, :3, 3], axis=-1)
    fitted_lengths = np.linalg.norm(fitted_local[:, :, :3, 3], axis=-1)
    if not np.allclose(fitted_lengths, rest_lengths, atol=3e-5, rtol=0):
        raise ValueError('Bench calibration alters native bone lengths')
    if np.max(np.abs(np.diff((fitted - source)[:, 0, 1, 3]))) > LIFT_STEP + 1e-8:
        raise ValueError('Bench calibration exceeds the pelvis correction speed limit')
    source_local = np.linalg.solve(source[:, parents[1:]], source[:, 1:])

    def largest_turn(local):
        rotation = local[..., :3, :3]
        adjacent = rotation[:-1].swapaxes(-1, -2) @ rotation[1:]
        return np.min(np.trace(adjacent, axis1=-2, axis2=-1))

    if largest_turn(fitted_local) < largest_turn(source_local) - 1e-6:
        raise ValueError('Bench calibration introduces a faster joint turn than the capture')
    ankles = [rig['names'].index(side + 'Foot') for side in ('Left', 'Right')]
    if (not np.array_equal(fitted[:, ankles, :3, :3], source[:, ankles, :3, :3])
            or not np.array_equal(fitted[:, 0, (0, 2), 3], source[:, 0, (0, 2), 3])):
        raise ValueError('Bench calibration alters captured ankle orientation or XZ root')


def calibrate(base, game, cast, families, meshes, player):
    manifest_bytes = (game / 'data/people/bench-motion.json').read_bytes()
    if digest(manifest_bytes) != ROOT_PATHS_SHA:
        raise ValueError('Stock calibrated bench root paths changed')
    manifest = json.loads(manifest_bytes)
    if (manifest['version'] != 1 or manifest['fps'] != 30 or manifest['frames'] != 154
            or manifest['idleStart'] != 61 or manifest['idleEnd'] != 92
            or manifest['seatTop'] != .455 or manifest['source']['sha256'] != SOURCE_SHA
            or manifest['source']['commit'] != SOURCE_COMMIT or manifest['benchMeshSha256'] != BENCH_SHA
            or digest((game / 'data/street-props/bench.hprop').read_bytes()) != BENCH_SHA
            or set(manifest['cast']) != set.union(*STOCK_KEYS.values())):
        raise ValueError('Unexpected physical bench, archive, or contact clock')
    idle = slice(manifest['idleStart'] * SAMPLES, manifest['idleEnd'] * SAMPLES + 1)
    bench_map, action_sets = {}, {}
    for family, rig in families.items():
        profiles = sorted(row['key'] for row in cast if row['motion'] == family and row['key'] != player)
        faces = {profile: profile_faces(rig, profile) for profile in profiles}
        hip = rig['bind'][rig['names'].index('Hips'), :3, 3]
        captures = list(read_takes(base, family, rig, manifest))

        # Start with the take nearest native seated contact before changing
        # any pose. Accept reuse only after testing every skinned outfit.
        reference = profiles[0]
        ranked = []
        for key, take, world, root in captures:
            _, measured, _ = assess(sample_skin(world, root, rig), meshes[reference],
                                    faces[reference], idle, manifest['seatTop'], hip)
            ranked.append((max(abs(measured[3]), abs(measured[4])),
                           max(abs(measured[0]), abs(measured[1])), key, take, world, root))
        picked = None
        failures = {}
        for profile in profiles:
            for _, _, key, take, world, root in sorted(ranked):
                try:
                    fitted = calibrate_take(world, root, rig, meshes[profile], faces[profile], manifest)
                    verify_calibration(world, fitted, rig)
                except ValueError as error:
                    failures[profile, key] = str(error)
                    continue
                skin = sample_skin(fitted, root, rig)
                rejected = {}
                metrics = {}
                for other in profiles:
                    valid, measured, collision = assess(
                        skin, meshes[other], faces[other], idle, manifest['seatTop'], hip)
                    metrics[other] = tuple(round(v * 1000, 2) for v in measured)
                    if not valid:
                        rejected[other] = metrics[other], collision
                if rejected:
                    failures[profile, key] = rejected
                    continue
                picked = key, take, fitted, metrics
                break
            if picked is not None:
                break
        if picked is None:
            raise ValueError(f'No shared physical bench fit for {family}: {failures}')
        key, take, fitted, metrics = picked
        samples = np.ascontiguousarray(fitted.swapaxes(-1, -2), dtype='<f8')
        attribution = dict(take['sourceAttribution'])
        attribution['changes'] += (
            ' Fitted native 65-joint pelvis height to the measured Harbor seat and soles '
            'using rigid two-bone leg IK and carried the captured wrist-to-thigh offsets. '
            'Kept the original sample clock, floor path, ankle orientations, and recorded rise.')
        attribution['originalPoseSHA256'] = digest(b''.join(take['frames']))
        attribution['stockRootManifestSHA256'] = ROOT_PATHS_SHA
        attribution['stockRootKey'] = key
        calibrated = dict(take, frames=[frame.tobytes() for frame in samples],
                          sourceAttribution=attribution)
        action_sets[family] = {key: {'bench': calibrated}}
        for profile in profiles:
            bench_map[profile] = key
            print(f'Bench {profile}: {key}, sole min/max, loop seam, seat min/max mm {metrics[profile]}')
    return bench_map, action_sets
