#!/usr/bin/env python3
"""Cook both detail levels of Harbor's panel sedan in metres."""
import argparse
import json
import math
from pathlib import Path
from panel_car_ao import bake as bake_ao

SURFACE = {
    "paint":"body", "window":"window", "rubber":"rubber", "fabric":"interior",
    "fascia":"fascia", "tail":"tail", "chrome":"chrome",
    "engine":"mechanical", "floor":"mechanical",
}
WHEEL_Z = (-1.32, 1.24)
RADIUS = .34


def add(a, b):
    return tuple(x+y for x, y in zip(a, b))


def sub(a, b):
    return tuple(x-y for x, y in zip(a, b))


def scale(a, k):
    return tuple(x*k for x in a)


def unit(p):
    return scale(p, 1/math.sqrt(sum(x*x for x in p)))


def lerp(a, b, t):
    return add(a, scale(sub(b, a), t))


def cross(a, b):
    x, y, z = a
    u, v, w = b
    return (y*w-z*v, z*u-x*w, x*v-y*u)


def dot(a, b):
    return sum(x*y for x,y in zip(a,b))


def clamp(t):
    return max(0, min(1, t))


# Pixel centres inside the four-pixel gutters of the shared sheet.
TILES={"fabric":(132,4,120,120), "engine":(4,132,248,120), "floor":(260,132,248,120)}


def fitted_uv(tile,u,v):
    x,y,w,h=TILES[tile]
    return ((x+.5+(w-1)*clamp(u))/512,(y+.5+(h-1)*clamp(v))/256)


class Mesh:
    def __init__(self):
        self.parts = {}
        self.lookup = {}
        self.panel = None

    def polygon(self, tile, p, toward, crop=(0,0,1,1), recipe=None):
        p = list(p)
        tex = None
        if tile in TILES or tile in ("fascia","tail"):
            if recipe is None:
                recipe = ((0,1),(1,1),(1,0),(0,0))
            left, top, right, bottom = crop
            tex = [(left+u*(right-left),top+v*(bottom-top)) for u,v in recipe]
            if tile in TILES:
                tex = [fitted_uv(tile,u,v) for u,v in tex]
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
            n = tuple(round(v,5) for v in unit(raw))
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
                key = (pos,n,uv)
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

    def ring(self,tile,center,radial_x,radial_y,radius,tube,sides=12,segments=5):
        """Open toroidal rim, usable for a genuine steering wheel."""
        axis=unit(cross(radial_x,radial_y))
        r=[]
        for i in range(sides):
            a=math.tau*i/sides
            d=add(scale(radial_x,math.cos(a)),scale(radial_y,math.sin(a)))
            row=[]
            for j in range(segments):
                b=math.tau*j/segments
                n=add(scale(d,math.cos(b)),scale(axis,math.sin(b)))
                row.append((add(add(center,scale(d,radius)),scale(n,tube)),n))
            r.append(row)
        for i in range(sides):
            for j in range(segments):
                a,normal=r[i][j]
                b=r[(i+1)%sides][j][0]
                c=r[(i+1)%sides][(j+1)%segments][0]
                d=r[i][(j+1)%segments][0]
                self.polygon(tile,(a,b,c,d),normal)


# Body half-width and beltline read as broad planar facets with a modest
# tuck, not a chamfered cuboid. z<0 is the front.
SECTIONS = [
    (-2.28,.779,.867),(-2.16,.850,.915),(-1.89,.883,.967),(-1.61,.91,.995),
    (-1.08,.928,1.013),(-.86,.932,1.024),(-.64,.934,1.026),(.03,.931,1.022),
    (.63,.929,1.026),(1.04,.924,1.031),(1.5,.922,1.037),
    (1.89,.895,1.045),(2.09,.864,1.037),(2.24,.810,1.012),
]
DOOR_CUTS=(-.89,.11,1.19)
# The same fractions join both end panels, decks, windows and roof.
CROWN=((0,1),(.5,.83),(.89,.46),(1,0))


def door(s,z):
    if DOOR_CUTS[0]<=z<DOOR_CUTS[-1]:
        return ("front" if z<DOOR_CUTS[1] else "rear")+("Left" if s<0 else "Right")


def crown(width,y,z,rise):
    half=[(width*f,y+rise*h,z) for f,h in CROWN]
    return [(-x,y,z) for x,y,z in reversed(half[1:])]+half



def section(z):
    for (a,w,y),(b,v,h) in zip(SECTIONS,SECTIONS[1:]):
        if z <= b:
            f=clamp((z-a)/(b-a))
            return w+(v-w)*f,y+(h-y)*f
    return SECTIONS[-1][1:]


def arch(z):
    # Profile wheel openings in the body proper so wheels don't pierce a box.
    d=min(abs(z-a) for a in WHEEL_Z)
    if d >= .384:
        return .262
    v=RADIUS+math.sqrt(max(0,.387**2-d*d))
    if d < .36:
        return v
    return .262+(v-.262)*clamp((.384-d)/.024)


def side(z, s):
    w,b=section(z)
    # Cut the opening out of a continuous curved flank. Every row below
    # the shoulder samples the same cross-section, even at the arch crown.
    low,shoulder=arch(z),b-.158
    flank=[]
    for f in (0,.33,.67,1):
        y=low+(shoulder-low)*f
        inset=.094*((shoulder-y)/(shoulder-.262))**2
        flank.append((s*(w-.003-inset),y,z))
    return flank+[(s*(w-.014),b-.032,z),(s*(w-.052),b,z)]


def side_x_at(z,y):
    profile=side(z,1)
    for a,b in zip(profile,profile[1:]):
        if y <= b[1]:
            return a[0]+(b[0]-a[0])*clamp((y-a[1])/max(.001,b[1]-a[1]))
    return profile[-1][0]


def floor_panel(mesh,face):
    # The transaxle is at the right edge of the rotated image. Use one
    # mapping across both halves, including the returns below the bumpers.
    nose,tail=SECTIONS[0][0]+.035,SECTIONS[-1][0]-.035
    mesh.polygon("floor",face,(0,-1,0),recipe=[((tail-z)/(tail-nose),.5+x/1.68) for x,y,z in face])


def end_panels(mesh,sign):
    """Continue the bumper and valance around each corner into the fender."""
    front=sign<0
    z,bend,join=[row[0] for row in (SECTIONS[:3] if front else SECTIONS[:-4:-1])]
    for s in (-1,1):
        edge,turn,flank=(side(t,s) for t in (z,bend,join))
        rows=[]
        for y,projection,overhang,index in (
                (.262,-.045,0,0),(.407,.010,.008,1),(.465,.050,.016,2),
                (.497,.055,.017,2),(.532,.055,.017,2),(.585,.049,.015,2),
                (.622,.008,.003,2)):
            x=side_x_at(z,y)+overhang
            # Roll the bumper into the fender with two tangency points.
            # The rub strip follows this same cross-section all the way round.
            flat=(s*x*.89,y,z+sign*projection)
            corner=(s*x,y,z+sign*(projection*.58-.009))
            outer=(s*(side_x_at(bend,y)+overhang),y,bend)
            rows.append([(0,y,z+sign*projection),(s*x*.6,y,z+sign*projection),
                         flat,lerp(corner,flat,.32),lerp(corner,outer,.21),outer,flank[index]])
        shoulder=len(rows)
        for i in range(3,6):
            x,y,_=edge[i]
            rows.append([(x*f,y,z) for f,_ in CROWN]+[turn[i],flank[i]])
        for i,(low,high) in enumerate(zip(rows,rows[1:])):
            # The last bevel converges into the single lamp corner.
            if i==shoulder-1:
                high=high[:3]+[high[3]]+high[3:]
            for j in range(len(low)-1):
                face=(low[j],low[j+1],high[j+1],high[j])
                out=(0,0,sign) if j<3 else (s,0,0)
                if front and i==0 and j==0:
                    a,b,c,d=face
                    p,q=lerp(a,d,.28),lerp(a,d,.82)
                    r,t=lerp(p,lerp(b,c,.28),.90),lerp(q,lerp(b,c,.82),.99)
                    mesh.polygon("paint",(a,b,r,p),out)
                    mesh.polygon("paint",(b,c,t,r),out)
                    mesh.polygon("paint",(q,t,c,d),out)
                    mesh.polygon("fascia",(p,r,t,q),out,crop=(.06,.10,.35,.47))
                elif front and i==shoulder and j<4:
                    u,v=(0,.395,.703,.79,1)[j:j+2]
                    mesh.polygon("fascia",face,out,crop=(u,0,v,1))
                elif not front and i==shoulder and 1<=j<4:
                    u,v=(0,.56,.74,1)[j-1:j+1]
                    mesh.polygon("tail",face,out,crop=(u,0,v,1))
                else:
                    mesh.polygon("rubber" if i==3 and j<5 else "paint",face,out)
        # Close the underside up to the first full chassis section.
        border=rows[0]+[(s*.64,.262,join),(0,.262,join)]
        middle=(s*.38,.262,bend)
        for a,b in zip(border,border[1:]+border[:1]):
            floor_panel(mesh,(middle,a,b))


def bilinear(quad,u,v):
    a,b,c,d=quad
    return lerp(lerp(a,b,u),lerp(d,c,u),v)


def framed_glass(mesh, bottom, top, out, gaps, shift):
    """Bridge every deck and roof vertex to the four corners of an inset pane."""
    poly=(bottom[0],bottom[-1],top[-1],top[0])
    u,v=gaps
    inside=[bilinear(poly,a,b) for a,b in ((u,v),(1-u,v),(1-u,1-v),(u,1-v))]
    inset=[sub(p,scale(out,shift)) for p in inside]
    for i,edge in enumerate((bottom,poly[1:3],top[::-1],(poly[3],poly[0]))):
        j=(i+1)%4
        mid=len(edge)//2
        for k,(a,b) in enumerate(zip(edge,edge[1:])):
            mesh.polygon("paint",(a,b,inside[i if k<mid else j]),out)
        mesh.polygon("paint",(edge[mid],inside[j],inside[i]),out)
        lip=scale(add(sub(inside[i],poly[i]),sub(inside[j],poly[j])),.5)
        mesh.polygon("rubber",(inside[i],inside[j],inset[j],inset[i]),lip)
    mesh.polygon("window",inset,out)


def shell(mesh,lod):
    # Every neighboring surface consumes the same station edges. Even the
    # underside follows the wheel openings instead of intersecting a box.
    offsets=((-.385,-.347,-.235,0,.235,.347,.385) if lod else
             (-.385,-.37,-.347,-.30,-.215,-.112,0,.112,.215,.30,.347,.37,.385))
    stations=sorted(set([z for z,_,_ in SECTIONS[2:-2]]+list(DOOR_CUTS)+
                        [a+off for a in WHEEL_Z for off in offsets]))
    for s in (-1,1):
        for z,q in zip(stations,stations[1:]):
            a,b=side(z,s),side(q,s)
            mesh.panel=door(s,z)
            for i in range(len(a)-1):
                mesh.polygon("paint",(a[i],b[i],b[i+1],a[i+1]),(s,0,0))
            mesh.panel=None
            left=[a[0],(s*.64,a[0][1],z),(s*.64,.262,z),(0,.262,z)]
            right=[b[0],(s*.64,b[0][1],q),(s*.64,.262,q),(0,.262,q)]
            for i in range(3):
                face=(left[i],right[i],right[i+1],left[i+1])
                if i==2 or (i==0 and arch(z)==arch(q)==.262):
                    floor_panel(mesh,face)
                else:
                    mesh.polygon("rubber",face,(s,0,0) if i==1 else (0,-1,0))

    for sign in (-1,1):
        end_panels(mesh,sign)

    def deck(z):
        x,y,_=side(z,1)[-1]
        distance=min(z-SECTIONS[0][0],SECTIONS[-1][0]-z)
        return crown(x,y,z,.041*clamp(distance/.26))

    front,middle,rear=DOOR_CUTS
    for start,end,panel in ((SECTIONS[0][0],front,"hood"),(rear,SECTIONS[-1][0],None)):
        mesh.panel=panel
        rings=[deck(z) for z in [start]+[z for z in [SECTIONS[1][0],*stations,SECTIONS[-2][0]]
                                        if start<z<end]+[end]]
        for a,b in zip(rings,rings[1:]):
            for i in range(len(a)-1):
                mesh.polygon("paint",(a[i],b[i],b[i+1],a[i+1]),(0,1,0))
    mesh.panel=None

    profile=((0,0),(.09,.031),(.34,.051),(.48,.054),(.68,.051),(.91,.031),(1,0))
    if lod:
        profile=((0,0),(.21,.045),(.48,.054),(.79,.045),(1,0))
    roof=[crown(*lerp((.656,1.446,-.345),(.674,1.443,.75),t),rise) for t,rise in profile]
    for a,b in zip(roof,roof[1:]):
        for i in range(len(a)-1):
            mesh.polygon("paint",(a[i],b[i],b[i+1],a[i+1]),(0,1,0))
    for z,rail,sign in ((front,roof[0],-1),(rear,roof[-1],1)):
        framed_glass(mesh,deck(z),rail,(0,.55,sign),(.055,.15),.013)
    split=len(roof)//2
    for s in (-1,1):
        for start,end,rails in ((front,middle,roof[:split+1]),(middle,rear,roof[split:])):
            mesh.panel=door(s,start)
            sill=[side(z,s)[-1] for z in stations if start<=z<=end]
            top=[rail[0 if s<0 else -1] for rail in rails]
            framed_glass(mesh,sill,top,(s,.25,0),(.05,.089),.012)
    mesh.panel=None


def engine_bay(mesh):
    # The bay photo follows the raised cam cover and the lower side trays.
    # Orient its radiator edge toward the nose and its firewall toward the cab.
    def bay(u,v):
        lift=.105 if .33<=u<=.75 and .10<=v<=.80 else 0
        return (1.45*(.5-u),.778+lift,-.928-1.272*v)
    us=(0,.29,.4,.69,.8,1)
    vs=(0,.13,.69,.89,1)
    for u,r in zip(us,us[1:]):
        for v,b in zip(vs,vs[1:]):
            mesh.polygon("engine",(bay(u,b),bay(r,b),bay(r,v),bay(u,v)),(0,1,0),crop=(u,v,r,b))
    # Box in the radiator, inner fenders and firewall, including the cowl
    # beneath the windshield. Neither footwell opens onto the engine bay.
    mesh.prism("rubber",0,.772,-2.208,1.47,.116,.096)
    for s in (-1,1):
        mesh.prism("rubber",s*.75,.772,-1.558,.104,.102,1.282)
    mesh.prism("rubber",0,.699,-.867,1.636,.664,.15)


def dashboard(mesh):
    # Begin on the windshield seam so no sightline from the cabin passes
    # above the firewall and below the hood. Roll the pad over a recessed
    # fascia, with rows along the lip and reveal for contact AO.
    z=DOOR_CUTS[0]
    x,y,_=side(z,1)[-1]
    row=crown(x,y,z,.041)
    first=row
    for height,depth,rise in ((1.024,-.66,.018),(1.022,-.55,.018),
                              (1.001,-.518,.018),(.976,-.518,.018),
                              (.963,-.558,.014),(.901,-.558,.01),
                              (.878,-.522,.008),(.814,-.534,0),(.775,-.805,0)):
        nxt=crown(.773,height,depth,rise)
        out=(0,depth-row[0][2],row[0][1]-height)
        for i in range(len(row)-1):
            mesh.polygon("rubber",(row[i],nxt[i],nxt[i+1],row[i+1]),out)
        # Cap the ends exposed when either front door is open.
        for s,index in ((-1,0),(1,-1)):
            center=(s*.773,.93,-.755)
            mesh.polygon("rubber",(center,row[index],nxt[index]),(s,0,0))
        row=nxt
    for s,index in ((-1,0),(1,-1)):
        mesh.polygon("rubber",((s*.773,.93,-.755),row[index],first[index]),(s,0,0))


def interior(mesh,lod):
    # Sills below the open windows, with no solid cabin volumes.
    mesh.prism("rubber",0,.365,.124,1.646,.123,1.97)
    mesh.prism("rubber",0,.708,1.116,1.581,.657,.102)
    for s in (-1,1):
        mesh.prism("rubber",s*.768,.351,.015,.095,.14,1.716)
        mesh.prism("rubber",s*.803,.702,.11,.049,.606,.045)
    dashboard(mesh)
    mesh.prism("fabric",0,.76,0, .195,.125,1.01,.038)
    mesh.prism("rubber",0,.839,.085,.157,.028,.49,.019)
    for s in (-1,1):
        x=s*.405
        mesh.prism("rubber",x,.565,.025,.423,.304,.46)
        mesh.prism("fabric",x,.789,.005,.435,.145,.49,.061)
        # Lean backrest, formed from two shaped trapezoid surfaces and proper sides.
        base=[(x-.226,.764,.20),(x+.226,.764,.20),(x+.217,.785,.40),(x-.217,.785,.40)]
        top=[(x-.174,1.128,.30),(x+.174,1.128,.30),(x+.169,1.141,.435),(x-.169,1.141,.435)]
        for i in range(4):
            j=(i+1)%4
            toward=((0,0,-1),(1,0,0),(0,0,1),(-1,0,0))[i]
            mesh.polygon("fabric",(base[i],base[j],top[j],top[i]),toward)
        mesh.polygon("fabric",top,(0,1,0))
        if not lod:
            for k in (-.07,.07):
                mesh.prism("chrome",x+k,1.146,.382,.022,.081,.022)
        mesh.prism("fabric",x,1.212,.394,.261,.142,.126,.04)
        for z,q in zip(DOOR_CUTS,DOOR_CUTS[1:]):
            mesh.panel=door(s,z)
            # Let the liner rise over the tire and swing with its own door.
            cuts=[z+.04,q-.04] if q<1 else [z+.04,.86,.98,q-.04]
            for a,b in zip(cuts,cuts[1:]):
                def hem(t):
                    return (s*.79,max(.49,arch(t)+.05),t)
                mesh.polygon("fabric",(hem(a),hem(b),(s*.79,.996,b),(s*.79,.996,a)),(-s,0,0))
        mesh.panel=None
    mesh.prism("rubber",0,.57,.745,1.41,.32,.45)
    mesh.prism("fabric",0,.795,.752,1.43,.148,.49,.055)
    mesh.prism("fabric",0,.962,.974,1.44,.32,.185,.054)
    mesh.prism("rubber",0,1.054,1.043,1.52,.045,.158,.035)
    for x in (-.444,.444):
        mesh.prism("fabric",x,1.142,.992,.236,.13,.115,.033)
    if not lod:
        wheel=(-.408,.981,-.381)
        radial_y=unit((0,.85,-.52))
        mesh.ring("rubber",wheel,(1,0,0),radial_y,.146,.015)
        mesh.prism("rubber",*wheel,.087,.067,.053,.015)
        for s in (-1,1):
            mesh.prism("rubber",wheel[0]+s*.077,wheel[1]+.005,wheel[2],.109,.029,.028)
        mesh.prism("chrome",.075,.901,-.06,.023,.132,.027)
        mesh.prism("rubber",.075,.967,-.06,.045,.029,.045,.01)


def exterior_trim(mesh,lod):
    mesh.prism("rubber",0,.717,2.254,.345,.162,.034,.023)
    mesh.prism("chrome",0,.724,2.274,.291,.109,.011,.008)
    if not lod:
        for s in (-1,1):
            # Real small flush handles and molded mirror mounts.
            for z in (-.096,.776):
                mesh.panel=door(s,z)
                w,y=section(z)
                mesh.prism("rubber",s*(w+.002),.892,z,.013,.031,.131,.006)
                mesh.prism("chrome",s*(w+.011),.898,z,.016,.024,.123,.007)
            mesh.panel=door(s,-.715)
            mesh.prism("rubber",s*.833,1.074,-.715,.141,.064,.125,.02)
            mesh.prism("paint",s*.971,1.088,-.719,.232,.102,.164,.033)
            mesh.prism("chrome",s*.973,1.095,-.631,.181,.068,.018,.009)
            mesh.panel=None


def weld_shell(mesh):
    """One indexed skin with shared angle-weighted normals across material cuts."""
    sums={}
    returns={}
    for part in mesh.parts.values():
        ps,indices=part["positions"],part["indices"]
        positions=list(zip(ps[::3],ps[1::3],ps[2::3]))
        limit=part.get("shellIndexCount",0) if part["material"]!="body" else len(indices)
        indices=indices[:limit]
        for i,j,k in zip(indices[::3],indices[1::3],indices[2::3]):
            a,b,c=positions[i],positions[j],positions[k]
            # Returns share the outer edge normal but must not pull the
            # surrounding sheet metal down into the wheel wells or seals.
            seal=part["material"]=="mechanical" or (part["material"]=="rubber" and
                    not all(.49<y<.54 and abs(z)>2 for _,y,z in (a,b,c)))
            target=returns if seal else sums
            normal=unit(cross(sub(b,a),sub(c,a)))
            for p,q,r in ((a,b,c),(b,c,a),(c,a,b)):
                cosine=dot(unit(sub(q,p)),unit(sub(r,p)))
                angle=math.acos(max(-1,min(1,cosine)))
                target[p]=add(target.get(p,(0,0,0)),scale(normal,angle))
    sums={**returns,**sums}
    normals={p:tuple(round(v,5) for v in unit(n)) for p,n in sums.items()}
    for part in mesh.parts.values():
        if "shellIndexCount" not in part:
            continue
        # Keep distinct UVs at the mirrored texture seam. Both samples get
        # the same normal, including the painted edge of a lens or bumper.
        lookup={}
        ps,ns,uv=part["positions"],part["normals"],part.get("uvs",[])
        remap=[]
        for i in range(len(ps)//3):
            p=tuple(ps[i*3:i*3+3])
            n=normals.get(p,tuple(ns[i*3:i*3+3]))
            key=(p,n,tuple(uv[i*2:i*2+2]))
            remap.append(lookup.setdefault(key,len(lookup)))
        part["positions"]=[v for p,n,t in lookup for v in p]
        part["normals"]=[v for p,n,t in lookup for v in n]
        if uv:
            part["uvs"]=[v for p,n,t in lookup for v in t]
        part["indices"]=[remap[i] for i in part["indices"]]


def render_mesh(lod):
    m=Mesh()
    shell(m,lod)
    for part in m.parts.values():
        part["shellIndexCount"]=len(part["indices"])
    engine_bay(m)
    interior(m,lod)
    exterior_trim(m,lod)
    weld_shell(m)
    return list(m.parts.values())


def cook(out):
    near,far=render_mesh(False),render_mesh(True)
    centers=[[s*.8,RADIUS,z] for z in WHEEL_Z for s in (-1,1)]
    width=.215
    for parts in (near,far):
        bake_ao(parts,centers,RADIUS,width)
    hinges=[dict(name="hood",pivot=[0,1.05,DOOR_CUTS[0]],axis=[1,0,0],radians=1.04)]
    for s in (-1,1):
        for z in DOOR_CUTS[:2]:
            hinges.append(dict(name=door(s,z),pivot=[s*.898,.8,z],axis=[0,1,0],radians=s*1.08))
    asset=dict(version=2,hinges=hinges,atlas="harbor-panel-sedan.jpg",solidPanelFinish=True,reflectionMap="harbor-car-reflection.jpg",
               wheelCenters=centers,wheelRadius=RADIUS,wheelWidth=width,
               parts=near,farParts=far)
    out.mkdir(parents=True,exist_ok=True)
    (out/"harbor-panel-sedan.json").write_text(json.dumps(asset,separators=(",",":"))+"\n")
    for name,lod in (("near",near),("far",far)):
        stats={p["material"]:len(p["indices"])//3 for p in lod}
        print(name,sum(stats.values()),stats)


if __name__ == "__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("output",type=Path)
    cook(p.parse_args().output)
