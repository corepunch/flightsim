"""Material batches, panel index ranges and seam-aware shading."""
import math
from .circles import wheel_segments
from .vectors import add, sub, scale, unit, dot, cross, clamp

SURFACE = {
    "paint":"body", "ivory":"ivory", "window":"window", "rubber":"rubber", "fabric":"interior",
    "fascia":"fascia", "tail":"tail", "chrome":"chrome", "molding":"molding",
    "spare":"spare", "engine":"engine", "floor":"underbody", "amber":"amber",
}


def vehicle_asset(hinges,centers,radius,width,near,far):
    """The common VehicleMesh contract for panel bodies and coaches."""
    return dict(version=4,hinges=hinges,atlas="harbor-panel-sedan.jpg",
                solidPanelFinish=True,reflectionMap="harbor-car-reflection.jpg",
                wheelCenters=centers,wheelRadius=radius,wheelSegments=wheel_segments(radius),
                wheelWidth=width,parts=near,farParts=far)


# Pixel centres on the fabric tile or the two shared mechanical maps.
def fitted_uv(tile,u,v):
    if tile=="fabric":
        return ((4.5+119*clamp(u))/128,(4.5+119*clamp(v))/128)
    width=256 if tile=="engine" else 128
    return ((.5+(width-1)*clamp(u))/width,(.5+255*clamp(v))/256)


class Mesh:
    def __init__(self,style,distant=False):
        self.distant = distant
        self.style = style
        self.parts = {}
        self.lookup = {}
        self.panel = None
        self.panel_seams = {}
        self.surface_normals = {}
        self.roof = "ivory" if style.body=="van" else "paint"
        self.frame = self.roof if not style.cargo else "paint"

    def position(self,p):
        return tuple(round(v,5) for v in self.style.fit(p))

    def panel_seal(self,fixed,moving,out):
        # Keep the hood normal continuous across the fixed reveal.
        for outer,inner in zip(fixed,moving):
            self.panel_seams[self.position(inner)]=self.position(outer)
        strip(self,"rubber",fixed,moving,out)

    def polygon(self, tile, p, toward, crop=(0,0,1,1), recipe=None, group=None, normals=None):
        p = [self.style.fit(point) for point in p]
        tex = None
        if tile in ("fabric","engine","floor","fascia","tail","spare"):
            if recipe is None:
                recipe = ((0,1),(1,1),(1,0),(0,0))
            left, top, right, bottom = crop
            tex = [(left+u*(right-left),top+v*(bottom-top)) for u,v in recipe]
            if tile in ("fabric","engine","floor"):
                tex = [fitted_uv(tile,u,v) for u,v in tex]
        if tile=="rubber" and self.style.body!="bus":
            tex=recipe if recipe is not None else [(.08,.5)]*len(p)
        assert tex is None or len(p) == len(tex)
        mat = SURFACE[tile]
        part = self.parts.setdefault(mat,dict(material=mat,positions=[],normals=[],indices=[]))
        if tex is not None:
            part.setdefault("uvs",[])
        idx = self.lookup.setdefault(mat,{})
        for i in range(1,len(p)-1):
            order = (0,i,i+1)
            raw = cross(sub(p[i],p[0]),sub(p[i+1],p[0]))
            if dot(raw,raw) < 1e-14:
                continue
            if dot(raw,toward) < 0:
                raw = scale(raw,-1)
                order = (0,i+1,i)
            face = tuple(round(v,5) for v in unit(raw))
            if self.panel:
                # A closed car draws from one index buffer per material. Only
                # moving panels need to know their ranges within that buffer.
                ranges=part.setdefault("panels",[])
                start=len(part["indices"])
                if ranges and ranges[-1]["name"]==self.panel and ranges[-1]["end"]==start:
                    ranges[-1]["end"]+=3
                else:
                    ranges.append(dict(name=self.panel,start=start,end=start+3))
            for j in order:
                pos = tuple(round(v,5) for v in p[j])
                uv = tuple(round(v,6) for v in tex[j]) if tex is not None else ()
                n = face if normals is None else tuple(round(v,5) for v in unit(normals[j]))
                key = (pos,n,uv,group)
                if key not in idx:
                    idx[key] = len(idx)
                    part["positions"].extend(pos)
                    part["normals"].extend(n)
                    if uv: part["uvs"].extend(uv)
                part["indices"].append(idx[key])

    def prism(self, tile, x, y, z, width, height, length, chamfer=0):
        """Fillet the four plan corners; all faces have UVs."""
        w,l = width/2,length/2
        if chamfer == 0:
            corners = [(-w,-l),(w,-l),(w,l),(-w,l)]
        else:
            c = min(chamfer,w*.45,l*.45)
            corners = [(-w+c,-l),(w-c,-l),(w,-l+c),(w,l-c),(w-c,l),(-w+c,l),(-w,l-c),(-w,-l+c)]
        rings = [[(x+a,y+h,z+b) for a,b in corners] for h in (-height/2,height/2)]
        floor, cap = rings
        for i in range(len(cap)):
            j=(i+1)%len(cap)
            out = scale(add((corners[i][0],0,corners[i][1]),(corners[j][0],0,corners[j][1])),.5)
            self.polygon(tile,(floor[i],floor[j],cap[j],cap[i]),out)
        capuv = [(a/width+.5,b/length+.5) for a,b in corners]
        for face, face_normal in ((floor,(0,-1,0)),(cap,(0,1,0))):
            self.polygon(tile,face,face_normal,recipe=capuv)

def strip(mesh,tile,outer,inner,out):
    for a,b,c,d in zip(outer,outer[1:],inner[1:],inner):
        mesh.polygon(tile,(a,b,c,d),out)


def weld_shell(mesh):
    """One indexed skin with shared angle-weighted normals across material cuts."""
    # Smooth each component independently before batching by material.
    # A bumper meets the shell at the same points but turns away sharply.
    keys={mat:[(group,mesh.panel_seams.get(p,p)) for p,n,uv,group in lookup]
          for mat,lookup in mesh.lookup.items()}
    sums={}
    returns={}
    for part in mesh.parts.values():
        ps,indices=part["positions"],part["indices"]
        positions=list(zip(ps[::3],ps[1::3],ps[2::3]))
        limit=part.get("shellIndexCount",0) if part["material"]!="body" else len(indices)
        indices=indices[:limit]
        samples=keys[part["material"]]
        for i,j,k in zip(indices[::3],indices[1::3],indices[2::3]):
            a,b,c=positions[i],positions[j],positions[k]
            # Returns share the outer edge normal but must not pull the
            # surrounding sheet metal down into the wheel wells or seals.
            seal=part["material"] in ("underbody","rubber")
            target=returns if seal else sums
            normal=unit(cross(sub(b,a),sub(c,a)))
            for index,p,q,r in ((i,a,b,c),(j,b,c,a),(k,c,a,b)):
                cosine=dot(unit(sub(q,p)),unit(sub(r,p)))
                angle=math.acos(max(-1,min(1,cosine)))
                key=samples[index]
                target[key]=add(target.get(key,(0,0,0)),scale(normal,angle))
    sums={**returns,**sums,**{(None,p):n for p,n in mesh.surface_normals.items()}}
    normals={p:tuple(round(v,5) for v in unit(n)) for p,n in sums.items()}
    for part in mesh.parts.values():
        if "shellIndexCount" not in part:
            continue
        # Keep distinct UVs at the mirrored texture seam. Both samples get
        # the same normal, within the same component.
        lookup={}
        ps,ns,uv=part["positions"],part["normals"],part.get("uvs",[])
        remap=[]
        for i in range(len(ps)//3):
            p=tuple(ps[i*3:i*3+3])
            n=normals.get(keys[part["material"]][i],tuple(ns[i*3:i*3+3]))
            key=(p,n,tuple(uv[i*2:i*2+2]))
            remap.append(lookup.setdefault(key,len(lookup)))
        part["positions"]=[v for p,n,t in lookup for v in p]
        part["normals"]=[v for p,n,t in lookup for v in n]
        if uv:
            part["uvs"]=[v for p,n,t in lookup for v in t]
        part["indices"]=[remap[i] for i in part["indices"]]
