"""Cook original metric shipping containers and a stationary yard gantry.

HPR5 slots are shared with LCStreetProp; no texture is authored here.
Painted panels, frames and fittings reuse existing CC0 metal photographs.
Both LODs preserve the exact footprint and stacking height.
"""
import argparse
import json
import math
from pathlib import Path
from tempfile import TemporaryDirectory

from prop_bake import Level, compile_visibility
from prop_geometry import cross, dot, sub
from pack_street_props import GAME, cook

OUT = GAME/'data/waterfront'
PANEL, FRAME, FITTING, DARK, GLASS = range(5)


def scale(v, s): return tuple(x*s for x in v)
def add(a,b): return tuple(x+y for x,y in zip(a,b))
def unit(v):
    n = math.sqrt(dot(v,v))
    if n<1e-8: raise ValueError('Degenerate face')
    return scale(v,1/n)


class Mesh:
    def __init__(self,name):
        self.model = Level(name)
        self.solids = []
        self.points = []

    def quad(self,slot,points,out=None):
        a,b,c = points[:3]
        normal = unit(cross(sub(b,a),sub(c,a)))
        if out is not None and dot(normal,out)<0:
            points = tuple(reversed(points))
            normal = scale(normal,-1)
        axis = max(range(3),key=lambda i:abs(normal[i]))
        def vertex(p):
            x,y,z = p
            # UVs are measured in metres; the renderer assigns consistent
            # physical photo repeat sizes independently of paint choice.
            uv = (z,y) if axis==0 else (x,z) if axis==1 else (x,y)
            return (*p,*normal,*uv)
        face = tuple(map(vertex,points))
        self.model.add_face(slot,face)
        self.model.occluders((face[:3],(face[0],face[2],face[3])))
        self.points.extend(points)

    def collision(self,points):
        low,high = [tuple(round(fn(p[i] for p in points),5) for i in range(3)) for fn in (min,max)]
        assert all(b>a for a,b in zip(low,high))
        self.solids.append(dict(low=low,high=high))

    def cuboid(self,slot,origin,axes,*,solid=False):
        # Full axis vectors: X, Y, Z in the local orthogonal box.
        points = [add(origin,tuple(sum(sign*a[i] for sign,a in zip(signs,axes))*.5 for i in range(3)))
                  for signs in ((-1,-1,-1),(1,-1,-1),(1,1,-1),(-1,1,-1),
                                (-1,-1,1),(1,-1,1),(1,1,1),(-1,1,1))]
        for ids in ((0,3,2,1),(4,5,6,7),(0,1,5,4),(3,7,6,2),(0,4,7,3),(1,2,6,5)):
            self.quad(slot,tuple(points[i] for i in ids))
        if solid: self.collision(points)

    def box(self,slot,center,size,*,solid=False):
        self.cuboid(slot,center,((size[0],0,0),(0,size[1],0),(0,0,size[2])),solid=solid)

    def beam(self,slot,a,b,width,depth=None,*,solid=False):
        v = sub(b,a)
        along = unit(v)
        across = unit(cross(along,(0,1,0) if abs(along[1])<.98 else (0,0,1)))
        up = cross(along,across)
        self.cuboid(slot,scale(add(a,b),.5),(scale(across,width),scale(up,depth or width),v),solid=solid)

    def pack(self,tool,far):
        vertices,indices = self.model.baked(tool,far)
        assert len(indices)%3==0 and min(ao for _,ao in vertices)<max(ao for _,ao in vertices)
        return cook(vertices,indices),len(indices)//3,len(vertices)


def corrugated(mesh,slot,start,end,count,point,out,far=False):
    """Trapezoid rib sections, one continuous textured strip (not a stack of boxes)."""
    if far:
        sections = [(start,.025),(end,.025)]
    else:
        samples = ((0,.070),(.17,.070),(.31,0),(.69,0),(.83,.070),(1,.070))
        pitch = (end-start)/count
        sections = [(start+(i+t)*pitch,d) for i in range(count) for t,d in samples[:-1]]
        sections.append((end,.070))
    for (a,ad),(b,bd) in zip(sections,sections[1:]):
        mesh.quad(slot,(point(a,ad,0),point(b,bd,0),point(b,bd,1),point(a,ad,1)),out)


def container(length,far):
    mesh = Mesh(f'container{length:g}')
    half,wide,high = length/2,1.22,2.59
    if far:
        # Keep a closed shell, with a genuinely inset door end and flat
        # fittings. Avoid overlapping door faces at distant depth precision.
        xl,xr,zl,zr=-wide,wide,-half,half
        for points,normal in (
            (((xl,0,zl),(xl,0,zr),(xl,high,zr),(xl,high,zl)),(-1,0,0)),
            (((xr,0,zl),(xr,high,zl),(xr,high,zr),(xr,0,zr)),(1,0,0)),
            (((xl,0,zl),(xl,high,zl),(xr,high,zl),(xr,0,zl)),(0,0,-1)),
            (((xl,high,zl),(xl,high,zr),(xr,high,zr),(xr,high,zl)),(0,1,0)),
            (((xl,0,zl),(xr,0,zl),(xr,0,zr),(xl,0,zr)),(0,-1,0))):
            mesh.quad(PANEL,points,normal)
        def door_rect(slot,x0,y0,x1,y1,z):
            mesh.quad(slot,((x0,y0,z),(x1,y0,z),(x1,y1,z),(x0,y1,z)),(0,0,1))
        door_rect(DARK,-wide,0,wide,high,half-.04)
        for sign in (-1,1):
            x0,x1 = sorted((sign*.025,sign*(wide-.13)))
            door_rect(PANEL,x0,.15,x1,2.43,half-.023)
            for x in (sign*.30,sign*.84):
                door_rect(FITTING,x-.022,.20,x+.022,2.39,half-.005)
            x0,x1 = sorted((sign*(wide-.13),sign*wide))
            door_rect(FRAME,x0,0,x1,high,half)
        for y in (0,high-.15):
            door_rect(FRAME,-wide+.13,y,wide-.13,y+.15,half)
        return mesh
    # Closed panel shell, roof and underside. The four corner posts and
    # longitudinal frames bound the corrugation and support stacking.
    for sign in (-1,1):
        for z in (-half+.075,half-.075):
            mesh.box(FRAME,(sign*(wide-.075),high/2,z),(.15,high,.15))
        for y in (.075,high-.075):
            mesh.box(FRAME,(sign*(wide-.075),y,0),(.15,.15,length-.3))
        corrugated(mesh,PANEL,-half+.15,half-.15,max(1,round((length-.30)/.30)),
                   lambda z,d,t,sgn=sign:(sgn*(wide-.025-d),.15+t*(high-.30),z),(sign,0,0))
    for y in (.075,high-.075):
        for z in (-half+.075,half-.075):
            mesh.box(FRAME,(0,y,z),(2*(wide-.15),.15,.15))
    # Roof and floor lie inside the perimeter rails.
    mesh.box(PANEL,(0,high-.075,0),(2*(wide-.15),.145,length-.30))
    mesh.box(FRAME,(0,.075,0),(2*(wide-.15),.145,length-.30))
    corrugated(mesh,PANEL,-wide+.15,wide-.15,7,
               lambda x,d,t:(x,.15+t*(high-.30),-half+.025+d),(0,0,-1))
    # Recessed paired cargo doors, seal, structural hinge plates, four
    # galvanized vertical locking rods, latches and welded end reinforcement.
    mesh.box(DARK,(0,high/2,half-.14),(2*(wide-.15),high-.30,.04))
    for sign in (-1,1):
        left,right=sorted((sign*.024,sign*(wide-.15)))
        center=(left+right)/2
        mesh.box(FRAME,(center,high/2,half-.110),(right-left,high-.36,.05))
        corrugated(mesh,PANEL,left+.05,right-.05,3,
                   lambda x,d,t:(x,.24+t*(high-.48),half-.040-d*.45),(0,0,1))
        for y in (.29,2.28):
            mesh.box(FRAME,(center,y,half-.030),(right-left-.08,.09,.05))
        for y in (.50,1.26,2.05):
            mesh.box(FITTING,(sign*(wide-.17),y,half-.044),(.10,.075,.075))
        for x in (sign*.30,sign*.83):
            mesh.box(FITTING,(x,high/2,half-.045),(.032,high-.31,.034))
            for y in (.32,1.22,2.25):
                mesh.box(FRAME,(x,y,half-.040),(.083,.068,.071))
            mesh.box(FITTING,(x+sign*.085,.99,half-.038),(.18,.034,.056))
    return mesh


def gantry(far):
    mesh = Mesh('gantry')
    # RTG-style stationary yard crane. Four wheel housings and steel columns
    # keep the truck lane between them open. Crossbeams stay above 9 m.
    for sign in (-1,1):
        x=6*sign
        for z in (-2.95,2.95):
            mesh.box(DARK,(x,.48,z),(1,.96,1.10),solid=True)
            mesh.box(FRAME,(x,5.08,z),(.56,8.48,.56),solid=True)
            if not far:
                mesh.box(FITTING,(x,.97,z),(.85,.16,.82))
                mesh.beam(FRAME,(x,7.05,z),(x-sign*2.08,9.58,z),.25,.25,solid=True)
        mesh.box(FRAME,(x,1.26,0),(.52,.46,5.9),solid=True)
        mesh.box(FRAME,(x,9.68,0),(.60,.54,6.45),solid=True)
    for z in (-2.95,2.95):
        mesh.box(PANEL,(0,9.95,z),(13,.72,1.10),solid=True)
        mesh.box(FITTING,(0,10.36,z),(12.55,.18,.34))
        if not far:
            for x in (-4.2,-2.1,0,2.1,4.2):
                mesh.box(FRAME,(x,9.94,z),(.11,.76,1.10))
    # Overhead trolley and the parked container spreader. No implied moving
    # lift or crane controls. A minimum 6.7 m loaded clearance remains.
    mesh.box(FRAME,(1,10.00,0),(1.6,.64,5.9),solid=True)
    mesh.box(DARK,(1,9.52,0),(1.1,.42,1.8),solid=True)
    for x in (.46,1.54):
        for z in (-.68,.68):
            mesh.box(FITTING,(x,8.12,z),(.034,2.52,.034))
    mesh.box(FRAME,(1,6.74,0),(2.32,.19,1.12),solid=True)
    if not far:
        for x in (-.08,2.08):
            mesh.box(FRAME,(x,6.74,0),(.22,.19,5.76),solid=True)
            for z in (-2.74,2.74):
                mesh.box(FITTING,(x,6.62,z),(.30,.18,.25))
    # Operator's pod and dim reflected glass, all metal/photographic finish.
    mesh.box(FRAME,(-5.15,8.86,2.20),(1.50,1.36,1.36),solid=True)
    mesh.box(GLASS,(-5.15,9.09,2.888),(1.27,.68,.018))
    mesh.box(GLASS,(-4.392,9.09,2.20),(.018,.68,1.14))
    if not far:
        mesh.box(FITTING,(-5.15,8.13,2.20),(1.72,.10,1.64))
        for z in (2.70,3.05):
            mesh.box(FITTING,(-6.34,4.7,z),(.06,7.4,.06))
        for i in range(19):
            mesh.box(FITTING,(-6.34,1.1+i*.40,2.875),(.06,.033,.38))
    return mesh


def generate(tool):
    data = {}
    geometry = {}
    for name,builder in [('container20',lambda far:container(6.06,far)),
                         ('container40',lambda far:container(12.19,far)),('gantry',gantry)]:
        near,far = builder(False),builder(True)
        a,n,v = near.pack(tool,False)
        b,m,w = far.pack(tool,True)
        assert m<n
        low,high = [tuple(round(fn(p[i] for p in near.points),5) for i in range(3)) for fn in (min,max)]
        if name.startswith('container'):
            expected=(-1.22,0,-(6.06 if name=='container20' else 12.19)/2)
            assert all(abs(q-r)<.001 for q,r in zip(low,expected))
            assert abs(high[1]-2.59)<.001
        print(name,n,m,'triangles',v,w,'vertices',low,high)
        data[name+'.hprop'] = b'HPR5'+a+b
        geometry[name] = dict(low=low,high=high,solids=near.solids)
    data['port-collision.json'] = (json.dumps(geometry,separators=(',',':'))+'\n').encode()
    return data


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check',action='store_true')
    args=parser.parse_args()
    with TemporaryDirectory(prefix='harbor-port-') as work:
        data=generate(compile_visibility(work))
    for name,payload in data.items():
        path=OUT/name
        if args.check:
            if path.read_bytes()!=payload: raise ValueError(f'Stale port model {path}')
        else:
            path.write_bytes(payload)


if __name__=='__main__': main()
