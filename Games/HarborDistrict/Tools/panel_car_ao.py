"""Small-radius mesh AO, deterministically baked into the car's vertices."""
import math

NEAR = .001
ADD=lambda a,b: tuple(x+y for x,y in zip(a,b))
SUB=lambda a,b: (a[0]-b[0],a[1]-b[1],a[2]-b[2])
DOT=lambda a,b: a[0]*b[0]+a[1]*b[1]+a[2]*b[2]
SCALE=lambda a,f: tuple(x*f for x in a)
def cross(a,b):
    return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])

def unit(v):
    size=math.sqrt(DOT(v,v))
    return SCALE(v,1/size) if size>0 else (0,1,0)

def vectors(v):
    return [tuple(v[i:i+3]) for i in range(0,len(v),3)]

def tire_shells(centers,radius,width):
    # The renderer mounts the rotating wheels separately. Use their swept
    # volume at rest to shade the returns inside both pairs of arches.
    for x,y,z in centers:
        def rim(side):
            return [(x+side*width/2,y+radius*math.cos(i*math.tau/16),
                     z+radius*math.sin(i*math.tau/16)) for i in range(16)]
        left,right=rim(-1),rim(1)
        for i in range(16):
            yield left[i-1],right[i-1],right[i]
            yield left[i-1],right[i],left[i]
        for face in (left,right):
            for i in range(2,16):
                yield face[0],face[i-1],face[i]

def prepare(parts,tires):
    triangles=list(tires)
    for part in parts:
        if part["material"]=="window":
            continue
        p=vectors(part["positions"])
        for i,j,k in vectors(part["indices"]):
            triangles.append((p[i],p[j],p[k]))
    return [(a,SUB(b,a),SUB(c,a),tuple(map(min,zip(a,b,c))),tuple(map(max,zip(a,b,c))))
            for a,b,c in triangles]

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
                if x>y: x,y=y,x
                if x>enter: enter=x
                if y<exit: exit=y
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

def bake(parts,centers,radius,width):
    # One tire diameter includes the road beneath the floor pan.
    reach=2*radius
    geometry=BVH(prepare(parts,tire_shells(centers,radius,width)))
    rays=[]
    for i in range(12):
        # Cosine-weighted hemisphere, low-discrepancy azimuth.
        a=i*math.pi*(3-math.sqrt(5))
        r=math.sqrt((i+.5)/12)
        rays.append((r*math.cos(a),r*math.sin(a),math.sqrt(1-r*r)))
    cache={}
    for part in parts:
        if part["material"] in ("window","fascia","tail"):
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
                    # A contact vertex can be on the floor while its normal
                    # bias puts the ray origin just beneath it.
                    floor=max(NEAR,-origin[1]/ray[1]) if ray[1]<0 else reach
                    d=geometry.hit(origin,ray,inv,min(reach,floor))
                    total+=(1-d/reach)**1.4
                # AO is contact shading, never a black outline; clamp to 12%.
                cache[key]=round(1-.12*total/len(rays),3)
            values.append(cache[key])
        part["ambientOcclusion"]=values
    return parts
