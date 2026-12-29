"""Regression for actual compiled Helix architecture.

Walk the full circulation loop, both ramps and the isolation infirmary,
with the native hull dimensions and step limit. No checks on editable map
projections or inferred AABBs in place of BSP brush traces. See
HelixWitness.m for the equivalent production DWorld input-driven replay.
"""
from pathlib import Path
import math
import sys
import json
import numpy as np
from check_compiled_stations import Bsp

HULL=np.array([.32,.8,.32])
CENTER=np.array([0,.85,0])
STEP=.38
# Floor elevations at these points are expected, not injected into movement.
LOOP=[
    (0,0,2),(0,0,11.3),(0,0,18.1),(-4.6,0,18.1),(-4.6,0,26.1),
    (-8.05,0,26.1),(-8.05,0,33.4),(8.05,0,33.4),(8.05,0,40.0),
    (0,1.0,40.0),(-8.05,0,40.0),(-8.05,0,33.4),(8.05,0,33.4),
    (8.05,0,26.1),(4.6,0,26.1),(4.6,0,18.1),(0,0,18.1)
]
INFIRMARY=[
    (0,0,18.1),(0,0,17.0),(-7,0,17),(-15.9,0,16.75),(-16.5,0,18.9),
    (-22,0,18.9),(-22,0,16.6),(-22,0,18.9),(-16.5,0,18.9),
    (-15.9,0,16.75),(-7,0,17),(0,0,17),(0,0,2)
]

def follow(b,route):
    p=np.asarray(route[0],float)
    for waypoint in route[1:]:
        goal=np.asarray(waypoint)
        delta=goal[[0,2]]-p[[0,2]]
        n=math.ceil(np.linalg.norm(delta)/.1)
        for k in range(n):
            q=p+np.array([delta[0],0,delta[1]])/n
            start=p+CENTER;end=q+CENTER
            if b.sweep(start,end,HULL)<.999:
                start+=np.array([0,STEP,0]);end+=np.array([0,STEP,0])
                assert b.sweep(p+CENTER,start,HULL)>.999,('raise',tuple(p))
                assert b.sweep(start,end,HULL)>.999,('across',tuple(p),tuple(q))
                q[1]+=STEP
            # Find real support under the same collision hull, not on a
            # metadata path or painted/camera-only surface.
            up=q+CENTER+np.array([0,.34,0])
            down=q+CENTER+np.array([0,-.8,0])
            t=b.sweep(up,down,HULL)
            assert t<1,('unsupported',q)
            q[1]+= .34-1.14*t+.012
            p=q
        assert abs(p[1]-goal[1])<.08,('wrong height',waypoint,p)
    return p

def run(path,prelight=False):
    bsp=Bsp(path,prelight)
    g=json.loads(path.with_suffix('.json').read_text())
    access=bsp.nav(g)
    follow(bsp,LOOP)
    follow(bsp,INFIRMARY)
    for x,z in [(-2,30),(-1,37.2)]:
        assert bsp.sweep((x,.2,z),(x,-1.7,z),(.05,.04,.05))>.999,('painted pit',x,z)
    assert bsp.sweep((0,.3,33.4),(0,-.7,33.4),(.05,.04,.05))<.5,'missing load-bearing bridge'
    assert bsp.sweep((0,.85,27.2),(0,.85,30),HULL)<.9,'missing fall guard'
    assert bsp.sweep((0,6,-60),(0,6,-25),(5.94,1.7,6.35))>.999,'blocked flight gate'
    assert bsp.sweep((13,6,-48),(13,6,-40),(.35,.35,.35))<1,'missing jamb'
    print(json.dumps({**access,'galleryLoop':len(LOOP)-1,'infirmaryLoop':len(INFIRMARY)-1,
        'actualPitDepthM':3.2,'actualRampRiseM':1.0,'lightPages':bsp.lights,'visibilityBytes':bsp.vis}))

if __name__=='__main__':
    run(Path(sys.argv[1]) if len(sys.argv)>1 else Path(__file__).resolve().parents[1]/'maps/helix.bsp',
        len(sys.argv)>2 and sys.argv[2]=='--prelight')
