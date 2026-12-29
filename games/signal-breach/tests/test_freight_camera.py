"""Ray-test the actual portrait sightlines to marines in the crane's approach lane.
Static props cannot use a camera-facing shader/depth override to pass this check.
"""
import json, math, sys, unittest
from pathlib import Path
from test_cold_return_bsp import Compiled

ROOT=Path(__file__).resolve().parents[1]
DECK=ROOT/'environment/freight-transfer'
def minus(a,b):return tuple(x-y for x,y in zip(a,b))
def dot(a,b):return sum(x*y for x,y in zip(a,b))
def cross(a,b):return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])

def check(bsp):
    g=json.loads((DECK/'battlefield.json').read_text())['tactics']
    cx,cz,_=g['destinations'][1];ox,oz=g['origin'];bx,bz=ox+cx*1.5,oz+cz*1.5
    b=Compiled(bsp);indices=[p[0] for p in b.rows(11,'i')];tris=[]
    for shader,_,kind,first,_,ix,n,_ in b.faces:
        name=b.shaders[shader][0]
        if '/prop_' not in name or kind not in (1,3):continue
        for i in range(ix,ix+n,3):
            v=[b.verts[first+k] for k in indices[i:i+3]]
            tri=[(t[0]/32,t[2]/32,-t[1]/32) for t in v]
            if max(t[1] for t in tri)<=2.65:continue # overhead structure only
            if max(t[0] for t in tri)<bx-5 or min(t[0] for t in tri)>bx+6:continue
            if max(t[2] for t in tri)<bz-7 or min(t[2] for t in tri)>bz+9:continue
            a,v1,v2=tri;tris.append((a,minus(v1,a),minus(v2,a)))
    # Normal game's cameraForSize 540x1170, default zoom/yaw, centered by
    # tapping a marine portrait. Rays start at actual torso/helmet heights.
    base=(.13,1,.62);factor=(.5*1170/math.tan(math.radians(38/2))*7.5/540)*(1.815*.75)/math.sqrt(dot(base,base))
    blocked=total=0
    for dz in range(-3,4):
        for dx in (-1,0,1):
            if g['tiles'][(cz+dz)*g['width']+cx+dx] not in '.E':continue
            x,z=bx+dx*1.5,bz+dz*1.5
            eye=(x+base[0]*factor,base[1]*factor,z+base[2]*factor)
            for h in (.90,1.35,1.70):
                for shoulder in (-.20,0,.20):
                    target=(x+shoulder,h,z);ray=minus(eye,target);hit=False
                    for a,e1,e2 in tris:
                        p=cross(ray,e2);det=dot(e1,p)
                        if abs(det)<1e-8:continue
                        s=minus(target,a);u=dot(s,p)/det
                        if u<0 or u>1:continue
                        q=cross(s,e1);v=dot(ray,q)/det
                        if v<0 or u+v>1:continue
                        t=dot(e2,q)/det
                        if 0<t<1:hit=True;break
                    total+=1;blocked+=hit
    return blocked,total
class FreightCamera(unittest.TestCase):
    def test_actual_muster_lane_is_not_screened_by_its_overhead_hoist(self):
        blocked,total=check(DECK/'freight-transfer.bsp')
        self.assertEqual(total,180)
        self.assertEqual(blocked,0,(blocked,total))
if __name__=='__main__':print(check(Path(sys.argv[1]) if len(sys.argv)>1 else DECK/'freight-transfer.bsp'))
