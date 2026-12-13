"""Small-radius mesh AO, deterministically baked into the car's vertices."""
import math

BOUND, NEAR = .135, .001
ADD=lambda a,b: tuple(x+y for x,y in zip(a,b))
SUB=lambda a,b: tuple(x-y for x,y in zip(a,b))
DOT=lambda a,b: sum(x*y for x,y in zip(a,b))
SCALE=lambda a,f: tuple(x*f for x in a)
def cross(a,b):
    return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])

def unit(v):
    size=math.sqrt(DOT(v,v))
    return SCALE(v,1/size) if size>0 else (0,1,0)

def vectors(v):
    return [tuple(v[i:i+3]) for i in range(0,len(v),3)]

def prepare(parts):
    triangles=[]
    for part in parts:
        if part["material"]=="window":
            continue
        p=vectors(part["positions"])
        for i,j,k in vectors(part["indices"]):
            a,b,c=p[i],p[j],p[k]
            es=(SUB(b,a),SUB(c,a))
            lo=tuple(min(ax) for ax in zip(a,b,c))
            hi=tuple(max(ax) for ax in zip(a,b,c))
            triangles.append((a,*es,lo,hi))
    return triangles

class BVH:
    def __init__(self,triangles):
        self.lower=tuple(min(t[3][i] for t in triangles) for i in range(3))
        self.upper=tuple(max(t[4][i] for t in triangles) for i in range(3))
        self.triangles,self.children=triangles,()
        if len(triangles)>9:
            axis=max(range(3),key=lambda i:self.upper[i]-self.lower[i])
            triangles=sorted(triangles,key=lambda t:t[3][axis]+t[4][axis])
            mid=len(triangles)//2
            self.children=(BVH(triangles[:mid]),BVH(triangles[mid:]))
            self.triangles=()

    def hit(self, origin, ray, inv, cap):
        enter,exit=NEAR,cap
        for o,inv_d,lo,hi in zip(origin,inv,self.lower,self.upper):
            if inv_d is None:
                if not lo<=o<=hi: return cap
            else:
                x,y=(lo-o)*inv_d,(hi-o)*inv_d
                enter,exit=max(enter,min(x,y)),min(exit,max(x,y))
                if exit<enter: return cap
        if self.children:
            for node in self.children:
                cap=node.hit(origin,ray,inv,cap)
            return cap
        for a,b,c,_,_ in self.triangles:
            h=cross(ray,c); det=DOT(b,h)
            if abs(det)<1e-8: continue
            s=SUB(origin,a); u=DOT(s,h)/det
            if u<0 or u>1: continue
            q=cross(s,b); v=DOT(ray,q)/det
            if v<0 or u+v>1: continue
            t=DOT(c,q)/det
            if NEAR<t<cap: cap=t
        return cap

def bake(near,far):
    geometry=BVH(prepare(near))
    rays=[]
    for i in range(12):
        # Cosine-weighted hemisphere, low-discrepancy azimuth.
        a=i*math.pi*(3-math.sqrt(5))
        r=math.sqrt((i+.5)/12)
        rays.append((r*math.cos(a),r*math.sin(a),math.sqrt(1-r*r)))
    cache={}
    for part in near+far:
        if part["material"] in ("window","headlamp","amber","tail"):
            continue
        values=[]
        for p,n in zip(vectors(part["positions"]),vectors(part["normals"])):
            key=(p,n)
            if key not in cache:
                n=unit(n)
                tangent=unit(cross((0,1,0) if abs(n[1])<.95 else (1,0,0),n))
                bitangent=cross(n,tangent)
                origin=ADD(p,SCALE(n,.0055))
                total=0.
                for x,y,z in rays:
                    ray=ADD(ADD(SCALE(tangent,x),SCALE(bitangent,y)),SCALE(n,z))
                    inv=tuple(1/a if abs(a)>1e-8 else None for a in ray)
                    d=geometry.hit(origin,ray,inv,BOUND)
                    total+=(1-d/BOUND)**1.4
                # AO is contact shading, never a black outline; clamp to 12%.
                cache[key]=round(1-.12*total/len(rays),3)
            values.append(cache[key])
        part["ambientOcclusion"]=values
