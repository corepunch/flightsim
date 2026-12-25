"""Reusable physical exterior service platforms and rail/truss brush kit."""
from math import hypot,sqrt,ceil
from station_observation import extrude
STEEL='industrial/zinc'
IRON='industrial/oxide'
GRATE='industrial/grate'
HAZARD='industrial/hazard'

def beam(w,material,a,b,width,depth=None):
    """Actual convex rectangular steel sweep between two structural points."""
    depth=width if depth is None else depth
    def sub(v,q):return tuple(x-y for x,y in zip(v,q))
    def unit(v):
        n=sqrt(sum(x*x for x in v));return tuple(x/n for x in v)
    def cross(v,q):return (v[1]*q[2]-v[2]*q[1],v[2]*q[0]-v[0]*q[2],v[0]*q[1]-v[1]*q[0])
    axis=unit(sub(b,a));u=unit(cross((0,1,0)if abs(axis[1])<.95 else (0,0,1),axis));v=cross(axis,u)
    def ring(p):
        return [tuple(p[i]+u[i]*x*width*.5+v[i]*y*depth*.5 for i in range(3))for x,y in ((-1,-1),(1,-1),(1,1),(-1,1))]
    extrude(w,material,ring(a),ring(b))


def upright_band(w,role,a,b,y0,y1,width):
    """A fixed-height railing, not a render-only curve or hidden playerclip."""
    dx,dz=b[0]-a[0],b[1]-a[1];L=hypot(dx,dz);nx,nz=-dz/L*width*.5,dx/L*width*.5
    def ring(y):return [(a[0]-nx,y,a[1]-nz),(a[0]+nx,y,a[1]+nz),(b[0]+nx,y,b[1]+nz),(b[0]-nx,y,b[1]-nz)]
    extrude(w,role,ring(y0),ring(y1),detail=True)


def guard_segment(w,a,b,y):
    upright_band(w,IRON,a,b,y,y+.15,.12)
    upright_band(w,STEEL,a,b,y+1.00,y+1.12,.12)
    dx,dz=b[0]-a[0],b[1]-a[1];n=ceil(hypot(dx,dz)/.36)
    for i in range(n+1):
        x,z=a[0]+dx*i/n,a[1]+dz*i/n
        w.box(STEEL,(x-.045,y,z-.045),(x+.045,y+1.12,z+.045))


def external_platform(w,x0,x1,z0,z1,y):
    """Mounted floor and trim modules, actual brush collision and lightmaps."""
    w.box(GRATE,(x0,y-.22,z0),(x1,y,z1))
    w.box(STEEL,(x0-.13,y-.30,z0-.13),(x0+.15,y+.035,z1+.13))
    w.box(STEEL,(x1-.15,y-.30,z0-.13),(x1+.13,y+.035,z1+.13))
    w.box(HAZARD,(x0+.15,y-.045,z0),(x1-.15,y+.018,z0+.12))
    w.box(HAZARD,(x0+.15,y-.045,z1-.12),(x1-.15,y+.018,z1))
    # Repeated actual beam supports under the grate.
    for x in (x0+.4,x1-.4):
        beam(w,IRON,(x,y-.38,z0),(x,y-.38,z1),.23,.27)
