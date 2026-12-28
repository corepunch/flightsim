"""Otis's Blender fitting recipe, also used by the headless wardrobe cooker.

Positions are in the wardrobe bind frame (metres, +Y up, +Z forward).
The illustrated atlas is registered to the crew-neck and long-trouser charts.
"""
from math import cos, sin, pi
from pathlib import Path
import numpy as np

ATLAS = Path(__file__).with_name('otis.jpg')


def tailor(mesh):
    points, _, triangles, uvs, bones, weights = mesh
    p = np.array(points, float)
    uv = np.asarray(uvs) * [512, -512] + [0, 512]
    x, y, z = p.T
    # Broaden the jaw and carry the beard below and ahead of the chin.
    beard = np.interp(y, [1.59, 1.63, 1.68, 1.735], [0, 1, .64, 0]) * np.clip((z+.01)/.09, 0, 1)
    x *= 1 + .24*beard
    y -= .021*beard
    z += .016*beard
    # Pull in the jacket at the ribbed waistband, keeping both UV sides joined.
    belt = np.interp(y, [.96, 1., 1.10], [0, 1, 0]) * (uv[:, 1] < 168) * (abs(x) < .30)
    x *= 1 - .043*belt
    z *= 1 - .048*belt

    u, v = uv.T
    face = (u < 216) & (v > 336)
    v[face] = np.interp(v[face], [340, 416, 446, 475, 502, 508], [339, 412, 441, 462, 503, 508])
    jacket = v < 168
    u[jacket] = np.interp(u[jacket], [4, 130, 256, 382, 508], [4, 131.5, 255, 385, 508])
    v[jacket] = np.interp(v[jacket], [4, 28, 132, 150, 164], [4, 24, 132, 148, 160])
    soles = (u >= 368) & (v >= 480)
    u[soles] = np.interp(u[soles], [392, 440, 488], [302, 402, 320])
    v[soles] = 334
    # Reuse the head joint. Cut the hidden crown away under the rolled brim.
    hidden = y > 1.800 + .021*(z-.02)/.115
    tri = np.asarray(triangles)
    tri = tri[~hidden[tri].all(1)]
    keep, remap = np.unique(tri.ravel(), return_inverse=True)
    faces = remap.reshape(-1, 3).tolist()
    pts, tex = p[keep].tolist(), uv[keep].tolist()
    joints, blends = [], []
    for i in keep:
        strongest = np.argsort(-np.asarray(weights[i]), kind='stable')[:3]
        w = np.asarray(weights[i])[strongest]
        joints.append([bones[i][j] for j in strongest] + [None])
        blends.append([*(w/w.sum()), 0.])

    def vertex(pos, st, joint):
        pts.append(pos)
        tex.append(st)
        joints.append([joint, None, None, None])
        blends.append([1., 0., 0., 0.])
        return len(pts)-1

    def strip(a, b):
        for i in range(len(a)-1):
            faces.extend(((a[i], a[i+1], b[i+1]), (a[i], b[i+1], b[i])))

    # Wool cap with a tipped, double-thickness cuff and a tucked crown.
    # Run the ribs vertically, repeating the knit swatch once per half.
    profile = [(.079, .097, 1.763, 486), (.101, .125, 1.756, 505),
               (.108, .130, 1.763, 509), (.107, .128, 1.802, 485),
               (.101, .123, 1.810, 482), (.096, .117, 1.807, 508),
               (.088, .105, 1.842, 502), (.069, .084, 1.872, 494),
               (.041, .053, 1.892, 487)]
    def wool(t, rx, rz, h):
        return (rx*sin(t), h + .028*cos(t)*(rx/.105), .019 + rz*cos(t) - .18*(h-1.785))

    pole = vertex((0, 1.910, -.005), (432, 482), 'Head')
    for half in range(2):
        prev = None
        for rx, rz, h, tv in profile:
            ring = [vertex(wool(((i+half*8)%16)*pi/8, rx, rz, h+.009), (372+17*i, tv), 'Head')
                    for i in range(9)]
            if prev:
                strip(prev, ring)
            prev = ring
        faces.extend((a, b, pole) for a, b in zip(prev, prev[1:]))
    # Small ochre maker's tab over the folded brim.
    tab = [[vertex(wool(t, .111, .133, h), (72+5*i, tv), 'Head')
            for i,t in enumerate((.42, .69))] for h,tv in ((1.777, 82), (1.809, 72))]
    strip(*tab)

    # Flared standing collar. Its ends meet the printed zipper at the chest.
    rows = [(.123, .135, 1.529, 0, 84, 36), (.136, .144, 1.594, .016, 69, 32),
            (.124, .131, 1.657, .035, 86, 20), (.117, .123, 1.659, .035, 396, 484),
            (.088, .098, 1.56, .010, 396, 506)]
    angles = [.16, .43, .76, 1.12, 1.53, 2.03, 2.56, pi]
    angles += [2*pi-a for a in reversed(angles[:-1])]
    prev = None
    for rx, rz, h, lift, tu, tv in rows:
        ring = []
        for i,t in enumerate(angles):
            front = max(0, cos(t))**4
            point = (rx*sin(t), h-lift*cos(t)-front*(h-1.49-lift), rz*cos(t)+.031*front)
            ring.append(vertex(point, (tu+i*1.35, tv), 'Neck'))
        if prev:
            strip(prev, ring)
        prev = ring

    # Bellows pockets. Embed the edges in the side seam and follow the
    # trouser's pelvis blend above mid-thigh through the seated pose.
    for sign, thigh in ((1, 'L_Thigh'), (-1, 'R_Thigh')):
        prev = None
        for height, depth, tv in ((.636, -.01, 301), (.65, .025, 300),
                                  (.775, .027, 253), (.772, .035, 292),
                                  (.81, .033, 247), (.821, -.014, 245)):
            ring = []
            pelvis = max(0, height-.745) * .5/.176
            for t in (-1, -.87, 0, .87, 1):
                radius = .253 - max(0, .745-height)*.12 - abs(t)*.018
                offset = depth if abs(t)<1 else -.012
                pos = (sign*(radius+offset), height, -.077*t*sign+.006)
                k = vertex(pos, (80+24*t, tv), thigh)
                if pelvis:
                    joints[k][1] = 'Pelvis'
                    blends[k][:2] = [1-pelvis, pelvis]
                ring.append(k)
            if prev:
                strip(prev, ring)
            prev = ring

    # Smooth coincident corners across UV islands without welding the charts.
    p, tri = np.asarray(pts), np.asarray(faces)
    unique, group = np.unique(p, return_inverse=True, axis=0)
    group = group.ravel()
    normal = np.zeros_like(unique)
    a, b, c = p[tri].transpose(1, 0, 2)
    np.add.at(normal, group[tri], np.cross(b-a, c-a)[:, None, :])
    normal /= np.linalg.norm(normal, axis=1, keepdims=True)
    return p, normal[group], tri, np.asarray(tex)/[512, -512]+[0, 1], joints, blends
