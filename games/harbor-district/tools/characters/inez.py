"""Inez, ferry crew. Fit accessories to the tee and trouser wardrobe cage."""
from math import cos, sin, pi
from pathlib import Path
import numpy as np
from tailoring import Outfit

ATLAS = Path(__file__).with_name('inez.jpg')


def tailor(mesh):
    points, _, triangles, uvs, bones, weights = mesh
    p = np.array(points, float)
    uv = np.asarray(uvs)*[512, -512]+[0, 512]
    x, y, z = p.T
    # Adjust the cheek and jaw line continuously on both sides of UV seams.
    x *= 1 + np.interp(y, [1.61, 1.65, 1.685, 1.72, 1.77], [0, -.07, -.03, .04, 0])
    u, v = uv.T
    face = (u < 216) & (v > 336)
    v[face] = np.interp(v[face], [340, 414, 451, 476, 508], [339, 414, 445, 466, 505])
    chest = (v < 168) & (abs(x) < .20)
    v[chest] = np.interp(v[chest], [4, 25, 55, 74, 145, 164], [4, 14, 58, 84, 146, 164])
    pants = (v >= 168) & (v < 336)
    v[pants] = np.interp(v[pants], [172, 181, 332], [167, 180, 331])
    sole = (u >= 368) & (v >= 480)
    u[sole] = np.interp(u[sole], [392, 440, 488], [409, 424, 472])
    v[sole] = 452
    # The opaque sleeves cover the upper-arm skin past the deltoid.
    # Remove that interior surface so it cannot poke through on a swing.
    covered = (u >= 216) & (u < 368) & (v > 336) & (abs(x) > .10) & (y > 1.397)
    tri = np.asarray(triangles)
    outfit = Outfit(p, uv, tri[~covered[tri].all(1)], bones, weights)
    add, strip = outfit.vertex, outfit.strip

    def rings(count, rows, sample, joint):
        prev = None
        for row in rows:
            ring = [add(*sample(row, 2*pi*(i % count)/count, i/count), joint) for i in range(count+1)]
            if prev:
                strip(prev, ring)
            prev = ring
        return ring

    # Short swept ponytail. Its tapered lobes pick up the painted curls at
    # the temple. Keep the end clear of the collar on head turns.
    def hair(row, t, s):
        h, center, depth, width = row
        radius = width*(1+.14*sin(5*t+27*h))
        pos = (center+radius*sin(t), h, depth+radius*.82*cos(t))
        return pos, (6+46*s, 381-(h-1.66)*151)
    tail = [(1.665, .018, -.151, .010), (1.69, .004, -.154, .036),
            (1.732, .007, -.149, .055), (1.765, -.008, -.149, .061),
            (1.805, -.002, -.150, .073), (1.85, .006, -.134, .066),
            (1.89, -.003, -.116, .053), (1.905, 0, -.111, .029)]
    start = len(outfit.points)
    crown = rings(12, tail, hair, 'Head')
    tip = add((.022, 1.658, -.147), (29, 379), 'Head')
    outfit.faces.extend((i+1, i, tip) for i in range(start, start+12))
    top = add((0, 1.913, -.107), (26, 343), 'Head')
    outfit.faces.extend((a, b, top) for a, b in zip(crown, crown[1:]))
    # The tie runs around the base of the ponytail along the rear skull.
    def tie(row, t, s):
        depth, r, v = row
        return (r*sin(t), 1.829-depth*.22+r*cos(t), depth), (376+125*s, v)
    rings(10, [(-.021, .034, 483), (-.057, .055, 492), (-.097, .046, 507)], tie, 'Head')

    # The neckerchief wraps up from the crew neck. Two folded tips overlap
    # at the knot on her left, with the fabric grain running along each tip.
    def scarf(row, t, s):
        h, radius, v = row
        return (radius*sin(t), h-.013*cos(t), .006+radius*1.08*cos(t)), (375+129*s, v)
    rings(14, [(1.572, .10, 508), (1.597, .095, 500), (1.616, .083, 497),
               (1.635, .079, 486), (1.631, .059, 482)], scarf, 'Neck')
    for tip in ([(.054,1.595,.088),(.070,1.559,.123),(.066,1.491,.146)],
                [(.055,1.597,.088),(.109,1.581,.089),(.145,1.549,.078)]):
        prev = None
        for (cx,h,d), width, v in zip(tip, (.013,.024,.002), (483,495,507)):
            ring = [add((cx+width*i,h+.005*i,d+(.009 if not i else 0)),(430+28*i,v),'Neck')
                    for i in (-1,0,1)]
            if prev:
                strip(ring,prev)
            prev = ring
    def knot(row, t, s):
        h, r, v = row
        return (.059+r*sin(t), h, .092+r*cos(t)), (385+92*s,v)
    rings(7, [(1.57,.006,506),(1.587,.027,500),(1.608,.026,488),(1.618,.006,482)], knot, 'Neck')

    # Each hoop is a narrow faceted gold band, sampling the buckle trim.
    for sign in (-1,1):
        def hoop(row, t, s):
            r, depth, v = row
            return (sign*(.082+r*cos(t)), 1.689+r*sin(t), .017+depth*sign), (120,v)
        rings(8, [(.012,.006,170),(.019,.004,175),(.019,-.003,171),(.012,-.005,178)], hoop, 'Head')

    # Compact radio clipped inside the right hip, clear of the swinging hand.
    def box(center, half, tex):
        prev = None
        for h in (-1,1):
            ring = [add(tuple(a+b*c for a,b,c in zip(center,half,(i,h,k))),tex,'Pelvis')
                    for i,k in ((-1,1),(1,1),(1,-1),(-1,-1))]
            if prev:
                strip(prev+[prev[0]],ring+[ring[0]])
                strip([prev[3],prev[2]],[prev[0],prev[1]])
                strip([ring[0],ring[1]],[ring[3],ring[2]])
            prev = ring
    box((-.137,.997,.100),(.038,.054,.030),(17,175))
    box((-.16,1.085,.102),(.006,.042,.006),(14,172))
    box((-.136,1.016,.131),(.024,.012,.003),(126,168))
    for h in (.963,.975,.987):
        box((-.137,h,.130),(.023,.002,.003),(62,249))
    return outfit.mesh()
