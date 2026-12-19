#!/usr/bin/env python3
"""Build the flight meshes in ship metres. Run from any directory with Python 3."""
import json
from math import cos, sin, tau, sqrt
from pathlib import Path

GAME = Path(__file__).resolve().parents[1]

# Bow length, waist, stern, span, sweep, tip elevation, tip chord, fin height.
FRAMES = {
    'frontier':    (5.55, .96, 3.84, 5.42, 3.46,  .26, 1.18, 1.68),
    'osprey':      (6.20, 1.24, 4.77, 5.94, 1.80, -.54, 2.66, 1.42),
    'kite':        (4.25, .79, 3.52, 4.55, -.86,  .74, 1.62, 1.21),
    'wasp':        (2.92, 1.07, 2.00, 4.53,  .45, -.52, 3.18,  .68),
    'lighter':     (3.15, 1.21, 2.77, 3.95, .88, -.42, 2.68, .99),
    'talon':       (3.83, .91, 2.64, 4.38, -1.6, -.77, 1.22, 1.06),
    'executioner': (5.84, 1.30, 2.49, 4.52,  .95,  .23, 3.74, 1.97),
    'dispatcher':  (5.08, 1.27, 3.50, 4.71, 2.35,  .92, 1.77,  .76),
    'shrike':      (2.62, .76, 1.48, 3.99,  .11, -.52, 1.82, 1.33),
    'rook':        (3.89, 1.54, 2.49, 4.60, -.15,  .28, 4.04,  .84),
    'strix':       (4.97, .87, 3.07, 5.04, 3.53, -.75,  .56, 1.87),
}


def sub(a, b):
    return tuple(x-y for x, y in zip(a, b))


def mix(a, b, t):
    return tuple(x+(y-x)*t for x, y in zip(a, b))


def obj(p):
    return -p[0], p[1], -p[2]


class Hull:
    def __init__(self):
        self.lines = ['o Body']
        self.indices = {k: {} for k in ('v', 'vn', 'vt')}
        self.faces = {}

    def index(self, kind, value):
        key = ' '.join(f'{x:.5f}'.rstrip('0').rstrip('.') for x in value)
        entries = self.indices[kind]
        if key not in entries:
            self.lines.append(f'{kind} {key}')
            entries[key] = len(entries)+1
        return entries[key]

    def face(self, mat, points, inside):
        a, b, c = sub(points[1], points[0])
        x, y, z = sub(points[2], points[0])
        n = b*z-c*y, c*x-a*z, a*y-b*x
        length = sqrt(sum(v*v for v in n))
        if length < 1e-8:
            raise ValueError(points)
        if sum(v*d for v, d in zip(n, sub(points[0], inside))) < 0:
            points = points[::-1]
            length = -length
        ni = self.index('vn', obj(tuple(v/length for v in n)))
        axis = max(range(3), key=lambda i: abs(n[i]))
        corners = []
        for p in points:
            uv = tuple(v/3.2 for i, v in enumerate(p) if i != axis)
            corners.append(f"{self.index('v', obj(p))}/{self.index('vt', uv)}/{ni}")
        self.faces.setdefault(mat, []).append('f '+' '.join(corners))

    def loft(self, mat, rings, caps=True):
        centers = [tuple(sum(col)/len(r) for col in zip(*r)) for r in rings]
        for k, (a, b) in enumerate(zip(rings, rings[1:])):
            mid = mix(centers[k], centers[k+1], .5)
            for i in range(len(a)):
                self.face(mat, [a[i-1], a[i], b[i], b[i-1]], mid)
        if caps:
            self.face(mat, rings[0], centers[1])
            self.face(mat, rings[-1], centers[-2])

    def pod(self, mat, x, *sections):
        # Clipped corners catch a second, narrower highlight along each chine.
        profile = [(-.62,1),(.62,1),(1,.28),(1,-.38),(.64,-1),(-.64,-1),(-1,-.38),(-1,.28)]
        self.loft(mat, [[(x+w*u, y+h*v, z) for u, v in profile] for z, y, w, h in sections])

    def drive(self, x, y, z, r):
        def ring(depth, radius):
            return [(x+cos(i*tau/24)*radius*r, y+sin(i*tau/24)*radius*r, z+r*depth) for i in range(24)]
        self.pod('Ceramic', x, (min(z-4*r,-.63),y,.64*r,.54*r),
                 (z-3*r,y,1.58*r,1.42*r),(z-1.10*r,y,1.51*r,1.38*r),(z-.78*r,y,1.31*r,1.22*r))
        self.loft('Carbon', [ring(-1.5,1.30), ring(-.57,1.34), ring(-.09,1.15)])
        self.loft('Trim', [ring(-.84,1.39), ring(-.63,1.38)], False)
        # Recessed radiant throat, graphite centre and machined iris surround.
        self.loft('Glow', [ring(-.08,1.03), ring(-.045,.95)])
        self.loft('Carbon', [ring(-.04,.74), ring(-.015,.69)])
        self.loft('Glow', [ring(-.01,.50), ring(0,.39)])
        for i in range(12):
            def petal(d, inner, outer):
                return [(x+cos(t)*s*r,y+sin(t)*s*r,z+r*d)
                        for a,s in [(-1,inner),(-1,outer),(1,outer),(1,inner)]
                        for t in [(i+a*.438)*tau/12]]
            self.loft('Trim' if i%3 else 'Ceramic',
                      [petal(-.59,1.18,1.38),petal(.15,1.04,1.19)])

    def wing(self, side, root, tip, fin):
        # Each station specifies span, rise, leading and trailing edges, and half thickness.
        def section(station, low=0, high=1, lift=0):
            x,y,a,b,h = station
            return [(side*x,y+h*v+lift,a+(b-a)*(low+(high-low)*u))
                    for u,v in [(0,0),(.17,1),(.78,.84),(1,.26),(1,-.42),(.18,-1)]]
        for a,b,mat in [(0,.33,'Carbon'),(.33,.69,'Ceramic'),(.69,.75,'Inlay'),
                        (.75,.79,'Carbon'),(.79,.95,'Ceramic'),(.95,1,'Inlay')]:
            ra, rb = mix(root,tip,a), mix(root,tip,b)
            self.loft(mat,[section(ra), section(rb)])
            self.loft('Carbon',[section(ra,.81,1.025,-.04),section(rb,.81,1.025,-.04)])
        for a,b,mat in [(.35,.47,'Glow'),(.49,.73,'Glow'),(.96,.995,'Beacon')]:
            strip = []
            for u in (a,b):
                x,y,lead,z,_ = mix(root,tip,u)
                strip.append(section((x,y-.05,z+.022*(z-lead),z+.036*(z-lead),.027)))
            self.loft(mat,strip)
        # Flush radiator banks between the stabiliser and the outer stripe.
        for k in range(5):
            a = .495 + k*.032
            blades = []
            for t in (a, a+.018):
                x,y,lead,z,h = mix(root,tip,t)
                blades.append(section((x,y+h*.91,lead+(z-lead)*.46,lead+(z-lead)*.785,.021)))
            self.loft('Carbon',blades)
        x,y,a,b,h = mix(root,tip,.42)
        def vane(t):
            cx = side*(x+t*fin*.81)
            ym = y+t*fin
            lip = b+.36+t*.54
            chord = min(2.42,(b-a)*.74)*(1-.79*t)
            w = .194-.117*t
            return [(cx+w*u-side*chord*v*.32,ym,lip-chord*v) for u,v in [(-1,0),(1,0),(.71,.74),(0,1),(-.71,.74)]]
        for a,b,mat in [(-.05,.14,'Carbon'),(.14,.74,'Ceramic'),(.74,.87,'Inlay'),
                        (.87,.98,'Carbon'),(.98,1,'Beacon')]:
            self.loft(mat,[vane(a),vane(b)])

    def write(self, name):
        for mat, faces in self.faces.items():
            self.lines.append('usemtl '+mat)
            self.lines.extend(faces)
        (GAME/'Models'/(name+'.obj')).write_text('\n'.join(self.lines)+'\n')


def build(name, frame):
    data = json.loads((GAME/'Data/Ships'/(name+'.json')).read_text())
    bow,w,aft,span,sweep,rise,chord,fin = frame
    m = Hull()
    m.pod('Carbon',0,(-bow,0,.25*w,.13),(-bow*.38,-.04,.92*w,.46),
          (.38,-.09,1.23*w,.64),(aft*.76,-.07,w,.46),(aft,.02,.49*w,.21))
    m.pod('Ceramic',0,(-bow-.02,.02,.19*w,.11),(-bow*.45,.14,.72*w,.34),
          (.3,.22,.93*w,.49),(aft*.61,.21,.69*w,.38),(aft*.89,.21,.23*w,.09))
    m.pod('Glass',0,(-bow*.61,.31,.16*w,.08),(-bow*.22,.59,.54*w,.42),
          (.24,.64,.48*w,.48),(aft*.51,.51,.22*w,.12))
    m.pod('Inlay',0,(.02,.98,.12*w,.12),(.42,.93,.19*w,.17),(aft*.73,.43,.075*w,.07))
    for side in (-1,1):
        m.wing(side,(w*.46,-.08,-bow*.54,aft*.89,.39),
               (span,rise,sweep-chord*.5,sweep+chord*.5,.087),fin)
        # Armoured shoulders flank an open channel of stepped radiator vanes.
        m.pod('Ceramic',side*w*.76,(-bow*.56,.14,.09,.13),
              (-.36,.28,.29,.45),(aft*.55,.27,.25,.41),(aft*.95,.08,.105,.18))
        m.pod('Inlay',side*w*.76,(.15,.71,.12,.034),(aft*.5,.67,.10,.045),(aft*.81,.32,.045,.02))
        m.pod('Glow',side*w*.28,(aft-.08,.09,.16*w,.04),(aft+.014,.08,.14*w,.023))
        m.pod('Carbon',side*w*.37,(aft*.42,.54,.205*w,.098),
              (aft*.67,.40,.192*w,.09),(aft*.92,.232,.149*w,.078))
        for i in range(6):
            z = aft*(.46+i*.077)
            y = .929-.68*z/aft
            m.pod('Trim',side*w*.37,(z,y,.18*w,.048),(z+.083,y+.04,.139*w,.027))
    for x,y,z in data['guns']:
        m.pod('Carbon',x,(z,y,.12,.105),(z*.65,y,.23,.19),(.31,y*.32,.26,.23))
        m.pod('Ceramic',x,(z+.21,y,.137,.121),(z*.55,y,.26,.23),(0,y*.3,.19,.24))
    for nozzle in data['nozzles']:
        m.drive(*nozzle)
    m.write(data['mesh'])


if __name__ == '__main__':
    for name, frame in FRAMES.items():
        build(name, frame)
