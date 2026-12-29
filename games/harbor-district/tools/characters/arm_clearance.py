"""Fit one continuous arm swing to the wardrobe at cook time."""
import numpy as np

from wardrobe_actions import rz


def clearance(body, arm, margin):
    """Minimum signed turn that leaves the arm outside the clothing.

    In cylindrical coordinates the radius and depth of every arm vertex
    stay fixed as it swings out. Interpolate the body's outer angle at that
    radius and depth, excluding edge-on faces and empty space.
    """
    def polar(p):
        x, y, z = np.moveaxis(p, -1, 0)
        return np.stack((np.arctan2(x, -y), np.hypot(x, y), z), axis=-1)

    surface, probes = polar(body), polar(arm)
    low = surface[:, :, 1:].min(axis=1)
    high = surface[:, :, 1:].max(axis=1)
    r, z = probes[:, 1, None], probes[:, 2, None]
    point, face = np.nonzero((r >= low[:, 0]) & (r <= high[:, 0]) &
                             (z >= low[:, 1]) & (z <= high[:, 1]))
    a, b, c = surface[face].transpose(1, 0, 2)
    e, f = b-a, c-a
    delta = probes[point]-a

    def det(u, v):
        return u[:, 1]*v[:, 2] - u[:, 2]*v[:, 1]

    area = det(e, f)
    area[abs(area) < 1e-10] = np.nan
    u, v = det(delta, f)/area, det(e, delta)/area
    inside = (u >= 0) & (v >= 0) & (u+v <= 1)
    # Allow for cloth thickness and interpolation between the 30 Hz poses.
    gap = margin/probes[point, 1]
    return np.max((u*e[:, 0]+v*f[:, 0]-delta[:, 0]+gap)[inside], initial=-np.inf)


def swing(names, bind, skin, models, *, margin=.005):
    """Measure forearms and hands against all outfits in the same gait."""
    angles = np.full((2, len(skin)), -np.inf)
    points = dict(zip(names, bind[:, :3, 3]))
    is_arm = np.array([name.partition('_')[2].startswith(('UpperArm', 'ForeArm', 'Hand', 'Finger'))
                       for name in names])
    for p, j, w, tri in models:
        limb = is_arm[j[np.arange(len(p)), w.argmax(1)]]
        # Only unattached arm sections can separate from the body. The
        # shared shoulder and underarm seam must stay joined.
        elbow = points['L_ForeArm'][1]
        free = limb & (p[:, 1] <= elbow)
        trunk = ~limb & (p[:, 1] > points['L_Calf'][1]) & (p[:, 1] < points['Neck'][1])
        used = free | trunk
        posed = np.zeros((len(skin), len(p), 3))
        for bone in np.unique(j[used]):
            weight = np.sum((j == bone)*w, axis=1)
            ids = used & (weight > 0)
            tr = skin[:, bone]
            posed[:, ids] += (p[ids]@tr[:, :3, :3].transpose(0, 2, 1)+tr[:, None, :3, 3])*weight[None, ids, None]
        for side, (sign, name) in enumerate(((1, 'L_UpperArm'), (-1, 'R_UpperArm'))):
            half = p[:, 0]*sign
            faces = tri[trunk[tri].all(1) & (half[tri].max(1) > 0)]
            probes = free & (half > 0)
            pivot = (skin[:, names.index(name)] @ np.r_[points[name], 1])[:, :3]
            for i, frame in enumerate(posed):
                rel = (frame-pivot[i])*[sign, 1, 1]
                angles[side, i] = max(angles[side, i], clearance(rel[faces], rel[probes], margin))
    return angles


def smooth_loop(bounds):
    """Find a smooth periodic swing that never falls below the clearance."""
    x = np.maximum(bounds, 0.)
    # Relax a spring between adjacent samples, with a weak pull toward the
    # vertical. Treat the first and last unique samples as neighbors.
    # Smooth over 150 ms at the source rate of 30 samples per second.
    stiffness = 1/(30*.15)**2
    for _ in range(80):
        x = np.maximum(bounds, (np.roll(x, 1)+np.roll(x, -1))/(2+stiffness))
    return x


def fit_walk(rig, local, world, positions, models):
    """Bake the shared clearance into just the two upper-arm tracks."""
    # The last sample repeats the first. Measure each pose once.
    skin = np.tile(np.eye(4), (len(local)-1, len(rig.names), 1, 1))
    for k, name in enumerate(rig.names):
        rotation = world[name][:-1]
        skin[:, k, :3, :3] = rotation
        skin[:, k, :3, 3] = positions[name][:-1] - rotation @ rig.points[name]

    bounds = swing(rig.names, rig.bind, skin, models)
    for side, sign, bound in zip(('L_', 'R_'), (1, -1), bounds):
        shoulder = side+'UpperArm'
        i = rig.names.index(shoulder)
        parent = world[rig.names[rig.parents[i]]][:-1]
        # Fit the elbow angle so the arm can fall back in once the hand
        # clears the hip. Preserve the forward and backward swing.
        elbow = positions[side+'ForeArm'][:-1] - positions[shoulder][:-1]
        angle = np.arctan2(sign*elbow[:, 0], -elbow[:, 1])
        swing_angle = smooth_loop(angle + bound)
        turn = np.array([rz(sign*a) for a in swing_angle-angle])
        local[:-1, i] = parent.transpose(0, 2, 1) @ turn @ world[shoulder][:-1]
        pivot = positions[shoulder][:-1]
        for name, path in zip(rig.names, rig.paths):
            if path.startswith(rig.paths[i]+'/'):
                delta = positions[name][:-1]-pivot
                positions[name][:-1] = pivot + np.einsum('nij,nj->ni', turn, delta)
                positions[name][-1] = positions[name][0]
