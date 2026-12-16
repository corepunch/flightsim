#!/usr/bin/env python3
"""Cook Harbor vehicle bodies and their distant meshes in metres."""
import argparse
from concurrent.futures import ProcessPoolExecutor
from dataclasses import dataclass, field, fields
import json
import math
from pathlib import Path
from panel_car_ao import bake as bake_ao
from panel_car_lamps import FACES, cook_fronts

SURFACE = {
    "paint":"body", "ivory":"ivory", "window":"window", "rubber":"rubber", "fabric":"interior",
    "fascia":"fascia", "tail":"tail", "chrome":"chrome", "molding":"molding",
    "engine":"engine", "floor":"underbody",
}
WHEEL_Z = (-1.32, 1.24)
RADIUS = .34
ARCH_RADIUS = .385
DOOR_CUTS=(-.89,.11,1.19)
# Last beltline station under the rear glass in the reference chassis.
CABIN_END={"sedan":1.19,"fastback":1.72,"hatch":1.89,"wagon":2.09,"van":2.09,"jeep":2.09}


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


# Pixel centres on the fabric tile or the two shared mechanical maps.
def fitted_uv(tile,u,v):
    if tile=="fabric":
        return ((132.5+119*clamp(u))/512,(4.5+119*clamp(v))/128)
    width=256 if tile=="engine" else 128
    return ((.5+(width-1)*clamp(u))/width,(.5+255*clamp(v))/256)


def metres(default,low,high):
    return field(default=default,metadata={"range":(low,high)})


@dataclass(frozen=True)
class BodyStyle:
    """Dimensions and cabin layout on the common indexed body shell."""
    body: str = "sedan"
    doors: int = 4
    front: str = "standard"
    wheelbase: float = metres(2.56,2.1,3.25)
    tire_radius: float = metres(.34,.31,.42)
    width: float = metres(1.868,1.82,2.02)
    overhang: float = metres(.98,.58,1.29)
    roof_height: float = metres(1.50,1.40,2.30)
    roof_width: float = metres(1.312,1.21,1.61)
    windshield_run: float = metres(.545,.13,.68)
    rear_pillar: float = metres(.22,.14,.29)
    backlight_run: float = metres(.44,.04,.90)
    headlamp_height: float = metres(.213,.14,.226)
    taillamp_height: float = metres(.196,.13,.225)
    bumper_depth: float = metres(.080,.05,.12)
    molding_height: float = metres(.519,.49,.535)
    molding_width: float = metres(.071,.045,.085)
    molding_depth: float = metres(.019,.008,.028)
    van_front_door: float = metres(1.22,1.00,1.35)
    van_rear_door: float = metres(1.24,1.00,1.35)
    door_gap: float = metres(.009,.004,.012)
    door_corner_run: float = metres(.135,.09,.17)

    def __post_init__(self):
        if self.body not in CABIN_END or type(self.doors)!=int or self.doors not in (2,4):
            raise ValueError("Expected a supported body and 2 or 4 side doors")
        if self.front!="standard" and self.front not in FACES:
            raise ValueError(f"Unknown front {self.front}")
        for dimension in fields(self):
            if "range" not in dimension.metadata:
                continue
            low,high=dimension.metadata["range"]
            value=getattr(self,dimension.name)
            if type(value) not in (float,int) or not low<=value<=high:
                raise ValueError(f"{dimension.name} must be between {low} and {high} metres")

        door_end=self.rear-self.backlight_run
        if self.body=="sedan" and self.doors==4:
            door_end=self.sedan_post_start()
        if door_end < self.cuts[1]+.28:
            raise ValueError("Rear glass must leave space for the centre pillar")
        if self.doors==4 and self.body!="sedan" and self.rear-self.backlight_run < self.cuts[-1]+.24:
            raise ValueError("Rear glass would cross the rear door")

    @property
    def cuts(self):
        if self.body=="van":
            # The cab-over windshield meets the fixed nose above the grille.
            cowl=-2.055
            # Measure from the cab in finished metres. Invert the chassis
            # mapping at each pillar so wheelbase changes go into cargo space.
            def pillar(width):
                return self.station(self.longitudinal(cowl)+width)
            front=(cowl,pillar(self.van_front_door))
            return front if self.cargo else (*front,pillar(self.van_front_door+self.van_rear_door))
        return DOOR_CUTS if self.doors==4 else (DOOR_CUTS[0],.45)

    @property
    def cab_shift(self):
        # Keep the driver just ahead of the centre pillar.
        return max(-1.16,self.cuts[1]-.11) if self.body=="van" else 0

    @property
    def rear(self):
        # Extend the fixed roof behind the sedan door without moving
        # its latch, wheel cutout or shoulder seam.
        if self.body=="sedan" and self.doors==4:
            return self.station(self.longitudinal(self.cuts[-1])+self.rear_pillar)
        return CABIN_END[self.body]

    @property
    def cargo(self):
        return self.body=="van" and self.doors==2

    def door(self,s,z):
        if self.cuts[0]<=z<self.cuts[-1]:
            return ("front" if z<self.cuts[1] else "rear")+("Left" if s<0 else "Right")

    def sign(self):
        """Longitudinal centre, height and width for a 2:1 side graphic."""
        if self.cargo:
            # Centre the sign on the solid quarter behind the cab. Allow
            # room for the D-pillar rake and keep the ink below the roof.
            front=self.longitudinal(self.cuts[-1])
            _,rail,rear=self.fit(self.roof_ends()[1])
            width=min(1.84,.78*(rear-front),rail-.12)
            return ((front+rear)/2,rail-.025-width/4,width)
        cuts=[self.longitudinal(z) for z in self.cuts]
        if self.body=="van":
            return ((cuts[1]+cuts[2])/2,.84,self.van_rear_door-.18)
        # Clear the molding below and the chromed door handle above.
        y=(self.molding_height+self.molding_width/2+.88)/2
        return ((cuts[0]+cuts[1])/2,self.fit((0,y,0))[1],min(.66,cuts[1]-cuts[0]-.10))

    def wheels(self):
        width=round(.215*self.tire_radius/RADIUS,5)
        track=.8*self.width/1.868
        if self.body=="van":
            # Set the outside face below the shoulder, leaving room
            # between the inboard sidewall and the wheel well liner.
            track=max(self.width/2-.06-width/2,.64*self.width/1.868+width/2+.015)
        return [[round(s*track,5),self.tire_radius,round(self.longitudinal(z),5)]
                for z in WHEEL_Z for s in (-1,1)],width

    def longitudinal(self,z):
        # Alter the passenger compartment between the wells and the two
        # overhangs beyond them. Keep each well concentric with its tire.
        span=self.wheelbase
        scale=self.tire_radius/RADIUS
        rear=z>-.04
        axle=WHEEL_Z[int(rear)]
        direction=1 if rear else -1
        d=(z-axle)*direction
        if span==2.56 and scale==1 and d<=.41:
            return z
        if d<-.41:
            return -.04+(z+.04)*(span-.82*scale)/(2.56-.82)
        run=d*scale
        if d>.41:
            # Stretch only the sheet metal between the arch and the
            # lamp plane. Each bumper projects by the same real depth.
            end=abs(SECTIONS[-1 if rear else 0][0]-axle)
            if d>=end:
                run=self.overhang+(d-end)
            else:
                run=.41*scale+(d-.41)*(self.overhang-.41*scale)/(end-.41)
        return -.04+direction*(span/2+run)

    def station(self,z):
        """Invert longitudinal() for dimensions measured on the finished body."""
        scale=self.tire_radius/RADIUS
        rear=z>-.04
        axle=WHEEL_Z[int(rear)]
        direction=1 if rear else -1
        d=(z-self.longitudinal(axle))*direction
        if d<-.41*scale:
            return -.04+(z+.04)*(2.56-.82)/(self.wheelbase-.82*scale)
        if d<=.41*scale:
            return axle+direction*d/scale
        end=abs(SECTIONS[-1 if rear else 0][0]-axle)
        if d>=self.overhang:
            return axle+direction*(end+d-self.overhang)
        outer=(d-.41*scale)*(end-.41)/(self.overhang-.41*scale)
        return axle+direction*(.41+outer)

    def lift(self,z):
        """Start height, blend length and rise of the lower body in metres."""
        if self.body=="van":
            # A level window sill runs from the windshield to the tail.
            belt=section(max(z,self.cuts[0]))[1]
            return .45,.47,(1.365-belt)*clamp((self.roof_height-1.45)/.45)
        if self.body=="jeep":
            # Fill out just the rolled lip of the hood.
            front=clamp((DOOR_CUTS[0]-z)/(DOOR_CUTS[0]-SECTIONS[1][0]))
            return .60,.23,.05*front**3
        return 0,1,0

    def fit(self,point):
        x,y,z=point
        if self.body in ("van","jeep"):
            x*=1+.066*clamp((-z-.89)/1.39)
            base,run,rise=self.lift(z)
            if self.body=="van":
                rise*=clamp((self.roof_height-y)/(self.roof_height-1.03))
            y+=rise*clamp((y-base)/run)
        return (x*self.width/1.868,y+2*(self.tire_radius-RADIUS),self.longitudinal(z))

    def arch(self,z):
        d=wheel_distance(z)
        if d>=ARCH_RADIUS:
            return .262
        # The longitudinal map scales the well with the tire. Match that
        # scale vertically about the actual hub, then undo the body lift
        # so fit() places the lip on the circle even on a raised cab.
        height=self.tire_radius+math.sqrt(ARCH_RADIUS**2-d*d)*self.tire_radius/RADIUS
        y=height-2*(self.tire_radius-RADIUS)
        base,run,rise=self.lift(z)
        return y-rise*clamp((y-base)/(run+rise))

    def sedan_post_start(self):
        rear=self.rear-self.backlight_run
        return self.station(self.longitudinal(rear)-.78*self.rear_pillar)

    def roof_ends(self):
        w=self.roof_width*.5*1.868/self.width
        h=self.roof_height-.054
        return (w,h,self.cuts[0]+self.windshield_run),(w+.018,h-.003,self.rear-self.backlight_run)

    def trim_rows(self):
        # A rolled metal blade below a projecting black insert. The two
        # bevels return into the paint along the doors and wheel openings.
        lo=self.molding_height-self.molding_width*.5
        hi=self.molding_height+self.molding_width*.5
        return ((lo-.077,0),(lo,0),(lo+.009,self.molding_depth),
                (hi-.009,self.molding_depth),(hi,0),(hi+.019,0))


class Mesh:
    def __init__(self,style):
        self.style = style
        self.parts = {}
        self.lookup = {}
        self.panel = None
        self.panel_seams = {}
        self.flank_normals = {}
        self.roof = "ivory" if style.body=="van" else "paint"
        self.frame = self.roof if not style.cargo else "paint"

    def position(self,p):
        return tuple(round(v,5) for v in self.style.fit(p))

    def panel_seal(self,fixed,moving,out):
        # Record the correspondence before articulation. The two leaves
        # of a four-door body both refer to the same centre post.
        for outer,inner in zip(fixed,moving):
            self.panel_seams[self.position(inner)]=self.position(outer)
        strip(self,"rubber",fixed,moving,out)

    def polygon(self, tile, p, toward, crop=(0,0,1,1), recipe=None):
        p = [self.style.fit(point) for point in p]
        tex = None
        if tile in ("fabric","engine","floor","fascia","tail"):
            if recipe is None:
                recipe = ((0,1),(1,1),(1,0),(0,0))
            left, top, right, bottom = crop
            tex = [(left+u*(right-left),top+v*(bottom-top)) for u,v in recipe]
            if tile in ("fabric","engine","floor"):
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
# The same fractions join both end panels, decks, windows and roof.
CROWN=((0,1),(.5,.83),(.89,.46),(1,0))


def crown(width,y,z,rise):
    half=[(width*f,y+rise*h,z) for f,h in CROWN]
    return [(-x,y,z) for x,y,z in reversed(half[1:])]+half



def section(z):
    for (a,w,y),(b,v,h) in zip(SECTIONS,SECTIONS[1:]):
        if z <= b:
            f=clamp((z-a)/(b-a))
            return w+(v-w)*f,y+(h-y)*f
    return SECTIONS[-1][1:]


def wheel_distance(z):
    return min(abs(z-a) for a in WHEEL_Z)


def flank_x(z,y):
    width,belt=section(z)
    shoulder=belt-.158
    return width-.003-.094*((shoulder-y)/(shoulder-.262))**2


def side(z,s,low=.262):
    w,b=section(z)
    # Cut the opening out of a continuous curved flank. Every row below
    # the shoulder samples the same cross-section, even at the arch crown.
    shoulder=b-.158
    flank=[]
    for f in (0,.33,.67,1):
        y=low+(shoulder-low)*f
        flank.append((s*flank_x(z,y),y,z))
    return flank+[(s*(w-.014),b-.032,z),(s*(w-.052),b,z)]


def side_x_at(z,y):
    profile=side(z,1)
    for a,b in zip(profile,profile[1:]):
        if y <= b[1]:
            return a[0]+(b[0]-a[0])*clamp((y-a[1])/max(.001,b[1]-a[1]))
    return profile[-1][0]


def floor_panel(mesh,face):
    # The muffler is at the top and the front crossmember at the bottom.
    # Keep one mapping through the returns below both bumpers.
    nose,tail=SECTIONS[0][0]+.035,SECTIONS[-1][0]-.035
    mesh.polygon("floor",face,(0,-1,0),recipe=[(.5-x/1.68,(tail-z)/(tail-nose)) for x,y,z in face])


def trimmed_side(style,z,s):
    low=style.arch(z)
    profile=side(z,s,low)
    # Merge the extra rows into a single flank vertex above the wheels.
    # A full-height end on each side of the arch keeps the molding square.
    if low>.262:
        trim=[profile[1]]*len(style.trim_rows())
    else:
        taper=0 if style.body=="van" else clamp((wheel_distance(z)-ARCH_RADIUS)/.024)
        trim=[(s*(flank_x(z,y)+d*taper),y,z) for y,d in style.trim_rows()]
    return [profile[0],*trim,*profile[2:]]


def end_panels(mesh,sign):
    """Continue the bumper and valance around each corner into the fender."""
    style=mesh.style
    front=sign<0
    z,bend,join=[row[0] for row in (SECTIONS[:3] if front else SECTIONS[:-4:-1])]
    if front:
        join=min(join,style.cuts[0])
    for s in (-1,1):
        edge,turn=side(z,s),side(bend,s)
        flank=trimmed_side(style,join,s)
        top=edge[4][1] if front else .834
        bottom=top-(style.headlamp_height if front else style.taillamp_height)
        rows=[]
        # The bumper profile has identical heights at the corners and
        # side stations. Only its projection and metal finish change.
        for index,(y,depth) in enumerate(((.262,0),*style.trim_rows())):
            projection=(-.045 if index==0 else
                        style.bumper_depth+depth-(.031 if index==1 else 0))
            overhang=0 if index==0 else depth+.018
            x=side_x_at(z,y)+overhang
            flat=(s*x*.89,y,z+sign*projection)
            corner=(s*x,y,z+sign*(projection*.58-.009))
            outer=(s*(side_x_at(bend,y)+overhang),y,bend)
            rows.append([(0,y,z+sign*projection),(s*x*.6,y,z+sign*projection),
                         flat,lerp(corner,flat,.32),lerp(corner,outer,.21),outer,flank[index]])
        lamp=len(rows)
        for y,index in ((bottom,7),(top,8)):
            x=s*side_x_at(z,y)
            rows.append([(x*f,y,z) for f,_ in CROWN]+[(s*side_x_at(bend,y),y,bend),flank[index]])
        if front:
            # Merge the lamp top with the shoulder before the hood edge.
            rows.append(rows[-1][:-1]+[flank[9]])
        else:
            rows.append([(edge[4][0]*f,edge[4][1],z) for f,_ in CROWN]+[turn[4],flank[9]])
        rows.append([(edge[5][0]*f,edge[5][1],z) for f,_ in CROWN]+[turn[5],flank[10]])
        for i,(low,high) in enumerate(zip(rows,rows[1:])):
            if i==lamp-1:
                high=high[:3]+[high[3]]+high[3:]
            for j in range(len(low)-1):
                face=(low[j],low[j+1],high[j+1],high[j])
                out=(0,0,sign) if j<3 else (s,0,0)
                if front and i==lamp and j<4:
                    u,v=(0,.395,.703,.79,1)[j:j+2]
                    mesh.polygon("fascia",face,out,crop=(u,0,v,1))
                elif not front and i==lamp and j<3:
                    # Both halves share the plate centre, without mirroring.
                    u,v=(.5+.5*s*f for f,_ in CROWN[j:j+2])
                    mesh.polygon("tail",face,out,crop=(u,0,v,1))
                elif 2<=i<=4:
                    mesh.polygon("molding",face,out)
                elif i in (1,5,6) and j<5 and (style.body!="van" or i!=6):
                    finish="molding" if style.body in ("jeep","hatch") else "chrome"
                    mesh.polygon(finish,face,out)
                else:
                    mesh.polygon("paint",face,out)
        border=rows[0]+[(s*.64,.262,join),(0,.262,join)]
        middle=(s*.38,.262,bend)
        for a,b in zip(border,border[1:]+border[:1]):
            floor_panel(mesh,(middle,a,b))


def bilinear(quad,u,v):
    a,b,c,d=quad
    return lerp(lerp(a,b,u),lerp(d,c,u),v)


def frame_edge(mesh,edge,a,b,out):
    mid=len(edge)//2
    for k,(p,q) in enumerate(zip(edge,edge[1:])):
        mesh.polygon(mesh.frame,(p,q,a if k<mid else b),out)
    mesh.polygon(mesh.frame,(edge[mid],b,a),out)


def pane(mesh,inside,out,shift):
    if mesh.style.body=="van":
        # A visible rubber gasket wraps the side glass and windscreens.
        center=tuple(sum(v)/len(inside) for v in zip(*inside))
        gasket=[lerp(p,center,.032) for p in inside]
        strip(mesh,"rubber",[*inside,inside[0]],[*gasket,gasket[0]],out)
        inside=gasket
    inset=[sub(p,scale(out,shift)) for p in inside]
    for i,a in enumerate(inside):
        j=(i+1)%len(inside)
        edge=sub(inside[j],a)
        lip=cross(edge,out)
        if dot(lip,sub(inside[(j+1)%len(inside)],a))<0:
            lip=scale(lip,-1)
        mesh.polygon("rubber",(a,inside[j],inset[j],inset[i]),lip)
    mesh.polygon("window",inset,out)


def rear_glass_foot(style,left,foot,head):
    # The outer post follows the backlight. Keep the inner edge nearly
    # upright, leaving a broad wedge of sheet metal at the beltline.
    # Work in finished metres even where the tail changes scale.
    z=min(style.longitudinal(foot[2]),style.longitudinal(head[2])+.045)
    return lerp(left,foot,(style.station(z)-left[2])/(foot[2]-left[2]))


def framed_glass(mesh,bottom,top,out,posts,solid=False):
    """The windshield and backlight share their outer posts with the doors."""
    poly=(bottom[0],bottom[-1],top[-1],top[0])
    margin=.09 if mesh.style.body=="van" and out[0] else .15
    def trailing(u):
        if not out[0] or solid:
            return .945
        left,right=lerp(poly[0],poly[3],u),lerp(poly[1],poly[2],u)
        # Keep a viable quarter light on short coupes with a raked roof.
        rear=mesh.style.longitudinal(right[2])
        edge=mesh.style.station(rear-mesh.style.rear_pillar)
        return max(.60,(edge-left[2])/(right[2]-left[2]))
    inside=[bilinear(poly,a,b) for a,b in ((.055,margin),(trailing(margin),margin),
                                           (trailing(1-margin),1-margin),(.055,1-margin))]
    if out[0] and not solid:
        inside[1]=rear_glass_foot(mesh.style,inside[0],inside[1],inside[2])
    edges=(bottom,(poly[1],posts[1],poly[2]),top[::-1],(poly[3],posts[0],poly[0]))
    for i,edge in enumerate(edges):
        frame_edge(mesh,edge,inside[i],inside[(i+1)%4],out)
    if solid:
        mesh.polygon(mesh.frame,inside,out)
    else:
        pane(mesh,inside,out,.013)


def arc(start,corner,end,steps):
    """Quadratic fillet tangent to the post and the roof rail."""
    points=[]
    for i in range(steps+1):
        t=i/steps
        points.append(lerp(lerp(start,corner,t),lerp(corner,end,t),t))
    return points


def along(origin,target,run):
    return add(origin,scale(unit(sub(target,origin)),run))


def strip(mesh,tile,outer,inner,out):
    for a,b,c,d in zip(outer,outer[1:],inner[1:],inner):
        mesh.polygon(tile,(a,b,c,d),out)


def door_glass(mesh,s,bottom,peaks,header,steps):
    # The glass follows the door contour with a smaller inner bend. Pair
    # the samples so each painted corner stays the same width around it.
    out=(s,.25,0)
    poly=(bottom[0],bottom[-1],peaks[-1],peaks[0])
    foot=[bilinear(poly,u,.089) for u in (.05,.95)]
    head=[bilinear(poly,u,.911) for u in (.05,.95)]
    if mesh.style.body=="sedan" and mesh.panel in ("rearLeft","rearRight"):
        foot[-1]=rear_glass_foot(mesh.style,foot[0],foot[1],head[1])
    curves=[]
    for i,j in ((0,-1),(-1,0)):
        run=.65*math.dist(header[i],peaks[i])
        start=along(head[i],foot[i],run)
        end=along(head[i],head[j],run)
        curves.append(arc(start,head[i],end,steps))
    inside=curves[0]+curves[1][::-1]
    frame_edge(mesh,bottom,*foot,out)
    for i in (0,-1):
        mesh.polygon(mesh.frame,(bottom[i],header[i],inside[i],foot[i]),out)
    strip(mesh,mesh.frame,header,inside,out)
    pane(mesh,[*foot,*inside[::-1]],out,.012)


def door_rim(mesh,s,edge,offset):
    """Leave a fixed rubber reveal between the body and the moving edge."""
    inner=[add(point,delta) for point,delta in zip(edge,offset)]
    mesh.panel_seal(edge,inner,(s,0,0))
    return inner


def door_offset(style,s,z,start,end):
    # The two leaves share a single reveal at the centre pillar.
    gap=style.door_gap
    dz=gap if z==start else -gap if z==end else 0
    return (s*.0015,0,dz*.5 if z in style.cuts[1:-1] else dz)


def door_skin(mesh,s,stations,rails,start,end,lod,peaks):
    cuts=[z for z in stations if start<=z<=end]
    gap=mesh.style.door_gap
    sides=[trimmed_side(mesh.style,z,s) for z in cuts]
    offsets=[door_offset(mesh.style,s,z,start,end) for z in cuts]
    top=[rail[0 if s<0 else -1] for rail in rails]
    # The reveal follows the wheel opening, both pillars and the roof.
    # The edges coincide at their corners, including the molding bevels.
    # A cab door begins on the steep forward arc. Shift its bottom
    # corner along the opening as well as across the panel gap.
    hem=[(dx,gap+mesh.style.arch(z+dz)-mesh.style.arch(z),dz)
         for z,(dx,_,dz) in zip(cuts,offsets)]
    bottom=door_rim(mesh,s,[row[0] for row in sides],hem)
    steps=2 if lod else 4
    outer_curves=[]
    inner_curves=[]
    inner_peaks=[]
    for i,j,z in ((0,1,start),(-1,-2,end)):
        row=sides[i]
        move=offsets[i]
        run=mesh.style.door_corner_run*(.5 if z in mesh.style.cuts[1:-1] else 1)
        tip=along(peaks[i],row[-1],run)
        sides[i]=door_rim(mesh,s,row,[hem[i]]+[move]*(len(row)-1))
        outer=arc(tip,peaks[i],top[j],steps)
        mesh.polygon(mesh.frame,[top[i],*outer],(s,0,0))
        peak=add(peaks[i],add(move,(0,-gap,0)))
        inner_peaks.append(peak)
        inner=arc(add(tip,move),peak,add(top[j],(s*.0015,-gap,0)),steps)
        outer_curves.append(outer)
        inner_curves.append(inner)
        mesh.polygon("rubber",(row[-1],tip,inner[0],sides[i][-1]),(s,0,0))
    header=inner_curves[0]+inner_curves[1][::-1]
    mesh.panel_seal(outer_curves[0]+outer_curves[1][::-1],header,(s,0,0))
    for row,point in zip(sides,bottom):
        row[0]=point
    mesh.panel=mesh.style.door(s,start)
    for a,b,z,q in zip(sides,sides[1:],cuts,cuts[1:]):
        flank(mesh,s,a,b,z,q)
    door_glass(mesh,s,[row[-1] for row in sides],inner_peaks,header,steps)
    mesh.panel=None


def flank(mesh,s,a,b,z,q):
    on_sill=mesh.style.body!="van" and min(wheel_distance(z),wheel_distance(q))>=ARCH_RADIUS
    for i in range(len(a)-1):
        band=2<=i<=4 and on_sill
        mesh.polygon("molding" if band else "paint",(a[i],b[i],b[i+1],a[i+1]),(s,0,0))


def shade_flank(mesh,s,row):
    # Cutting the arch through the trim produces long, skinny triangles.
    # Take tangents on the uninterrupted curved panel instead. Keep the
    # actual bevel normals on the projecting black molding.
    def sample(y,z):
        return mesh.style.fit((s*flank_x(z,y),y,z))
    for i,point in enumerate(row[:-3]):
        x,y,z=point
        if 2<=i<=5 and abs(x)>flank_x(z,y)+1e-6:
            continue
        key=mesh.position(point)
        if key in mesh.flank_normals:
            continue
        dy=sub(sample(y+.001,z),sample(y-.001,z))
        dz=sub(sample(y,z+.001),sample(y,z-.001))
        mesh.flank_normals[key]=scale(cross(dy,dz),s)


def hood_skin(mesh,rings):
    # Keep the outer crown facets on the fenders. Inset the lid along
    # the fitted surface so a short nose still has the same panel gap.
    up=(0,1,0)
    def inset(p,q):
        return lerp(p,q,mesh.style.door_gap/math.dist(mesh.style.fit(p),mesh.style.fit(q)))

    fixed=[row[1:-1] for row in rings]
    lid=[row[:] for row in fixed]
    for i,j in ((0,1),(-1,-2)):
        strip(mesh,"paint",[row[i] for row in rings],[row[j] for row in rings],up)
        lid[i]=[inset(p,q) for p,q in zip(fixed[i],fixed[j])]
    for row in lid:
        row[0]=inset(row[0],row[1])
        row[-1]=inset(row[-1],row[-2])
    for i in (0,-1):
        mesh.panel_seal(fixed[i],lid[i],up)
        mesh.panel_seal([row[i] for row in fixed],[row[i] for row in lid],up)
    mesh.panel="hood"
    for a,b in zip(lid,lid[1:]):
        strip(mesh,"paint",a,b,up)
    mesh.panel=None


def shell(mesh,lod):
    # Every neighboring surface consumes the same station edges. Even the
    # underside follows the wheel openings instead of intersecting a box.
    style=mesh.style
    front,rear=style.cuts[0],style.rear
    stations={z for z,_,_ in SECTIONS[2:-2]} | set(style.cuts) | {rear}
    for axle in WHEEL_Z:
        # Keep the existing door and fender seams. Split only long arcs,
        # evenly by angle, then run almost vertically down to the sill.
        edge=ARCH_RADIUS*math.cos(math.radians(5))
        stations.update((axle-ARCH_RADIUS,axle-edge,axle,axle+edge,axle+ARCH_RADIUS))
        angles=sorted(math.asin((z-axle)/ARCH_RADIUS) for z in stations if abs(z-axle)<ARCH_RADIUS)
        for a,b in zip(angles,angles[1:]):
            steps=math.ceil((b-a)/math.radians(22 if lod else 12))
            for i in range(1,steps):
                stations.add(axle+ARCH_RADIUS*math.sin(a+(b-a)*i/steps))
    stations=sorted(stations)
    for s in (-1,1):
        for z in stations:
            if min(front,SECTIONS[2][0])<z<SECTIONS[-3][0]:
                shade_flank(mesh,s,trimmed_side(style,z,s))
        for z,q in zip(stations,stations[1:]):
            if q>SECTIONS[-3][0]:
                continue  # The rear corner already belongs to end_panels.
            a,b=trimmed_side(mesh.style,z,s),trimmed_side(mesh.style,q,s)
            if not mesh.style.door(s,z):
                flank(mesh,s,a,b,z,q)
            left=[a[0],(s*.64,a[0][1],z),(s*.64,.262,z),(0,.262,z)]
            right=[b[0],(s*.64,b[0][1],q),(s*.64,.262,q),(0,.262,q)]
            for i in range(3):
                face=(left[i],right[i],right[i+1],left[i+1])
                if i==2 or (i==0 and a[0][1]==b[0][1]==.262):
                    floor_panel(mesh,face)
                else:
                    mesh.polygon("rubber",face,(s,0,0) if i==1 else (0,-1,0))

    for sign in (-1,1):
        end_panels(mesh,sign)

    def deck(z):
        x,y,_=side(z,1)[-1]
        distance=min(z-SECTIONS[0][0],SECTIONS[-1][0]-z)
        return crown(x,y,z,.041*clamp(distance/.26))

    decks=[SECTIONS[0][0],SECTIONS[1][0],*stations,SECTIONS[-2][0],SECTIONS[-1][0]]
    nose=[deck(z) for z in decks if z<=front]
    if style.body=="van":
        for a,b in zip(nose,nose[1:]):
            strip(mesh,"paint",a,b,(0,1,0))
    else:
        hood_skin(mesh,nose)
    trunk=[deck(z) for z in decks if z>=rear]
    for a,b in zip(trunk,trunk[1:]):
        strip(mesh,"paint",a,b,(0,1,0))

    # All cabin paint follows the deck indices in the same welded mesh.
    # A two-tone finish can split the draw here without cutting the skin.
    body=mesh.parts["body"]
    body["cabinStart"]=len(body["indices"])
    # Each opening shares its post and roof vertices with its neighbours.
    start,end=style.roof_ends()
    middle=style.cuts[1]
    # Reserve straight sections between the bends even on a short roof.
    span=end[2]-start[2]
    run=min(.17,mesh.style.door_corner_run/span)
    # Changing the windshield slopes can put the roof midpoint far from
    # the door cut. Limit the centre post lean to keep both bends gradual.
    lean=.19*(start[1]-side(middle,1)[-1][1])
    joint=max((middle-lean-start[2])/span,min(.48,(middle+lean-start[2])/span))
    extended=rear>style.cuts[-1]
    sedan_post=style.body=="sedan" and style.doors==4
    if extended and not sedan_post:
        joint=(middle-start[2])/span
    profile=[(0,0),(run,.034),(joint-run/2,.053),(joint,.054)]
    if style.doors==4:
        door_end=style.cuts[-1]
        if sedan_post:
            door_end=style.sedan_post_start()
        last=(door_end-start[2])/span
        profile.extend([(joint+run/2,.053),(last-run,.042 if extended else .034),
                        (last,.041 if extended else 0)])
    split=len(profile)-1
    if extended:
        if not sedan_post:
            profile.append(((profile[-1][0]+1)/2,.035))
        profile.append((1,0))
    roof=[crown(*lerp(start,end,t),rise) for t,rise in profile]
    # Roll the metal inward above each post. Keep the original intersection
    # as a tangent control point so the seal flows into the straight rail.
    corners={}
    for i in range(0,split+1,3):
        for s,j in ((-1,0),(1,-1)):
            corners[i,s]=roof[i][j]
            roof[i][j]=add(roof[i][j],(-s*.030,0,0))
    for a,b in zip(roof,roof[1:]):
        for i in range(len(a)-1):
            mesh.polygon(mesh.roof,(a[i],b[i],b[i+1],a[i+1]),(0,1,0))
    for z,index,sign in ((front,0,-1),(rear,len(roof)-1,1)):
        base=deck(z)
        posts=[along(corners.get((index,s),roof[index][i]),base[i],style.door_corner_run)
               for i,s in ((0,-1),(-1,1))]
        framed_glass(mesh,base,roof[index],(0,.55,sign),posts)
    for s in (-1,1):
        for n,(z,q) in enumerate(zip(style.cuts,style.cuts[1:])):
            i=n*3
            door_skin(mesh,s,stations,roof[i:i+4],z,q,lod,(corners[i,s],corners[i+3,s]))
        if extended:
            sill=[side(z,s)[-1] for z in stations if style.cuts[-1]<=z<=rear]
            header=[r[0 if s<0 else -1] for r in roof[split:]]
            posts=[along(corners[split,s],sill[0],style.door_corner_run),
                   along(header[-1],sill[-1],style.door_corner_run)]
            framed_glass(mesh,sill,header,(s,.25,0),posts,solid=style.cargo or sedan_post)


def engine_bay(mesh):
    # The bay texture follows the raised cam cover and the lower side trays.
    # Orient its radiator edge toward the nose and its firewall toward the cab.
    cowl=mesh.style.cuts[0]
    rear=cowl-.038
    def bay(u,v):
        lift=.105 if .33<=u<=.75 and .10<=v<=.80 else 0
        return (1.45*(.5-u),.778+lift,rear-(rear+2.2)*v)
    us=(0,.29,.4,.69,.8,1)
    vs=(0,.13,.69,.89,1)
    for u,r in zip(us,us[1:]):
        for v,b in zip(vs,vs[1:]):
            mesh.polygon("engine",(bay(u,b),bay(r,b),bay(r,v),bay(u,v)),(0,1,0),crop=(u,v,r,b))
    # Box in the radiator, inner fenders and firewall, including the cowl
    # beneath the windshield. Neither footwell opens onto the engine bay.
    mesh.prism("rubber",0,.772,-2.208,1.47,.116,.096)
    rail_front,rail_end=-2.199,cowl-.027
    for s in (-1,1):
        mesh.prism("rubber",s*.75,.772,(rail_front+rail_end)/2,.104,.102,rail_end-rail_front)
    mesh.prism("rubber",0,.699,-.867,1.636,.664,.15)


def van_footwell(mesh):
    # Keep the cab floor between the front wheel wells.
    cowl=mesh.style.cuts[0]
    top=section(cowl-.052)[1]-.02
    mesh.prism("rubber",0,(top+.736)/2,cowl+.023,1.56,top-.736,.15)
    mesh.prism("rubber",0,.56,cowl+.023,1.24,.39,.15)
    mesh.prism("rubber",0,.365,(cowl-.85)/2,1.24,.123,-.85-cowl)


def dashboard(mesh):
    # Begin on the windshield seam so no sightline from the cabin passes
    # above the firewall and below the hood. Roll the pad over a recessed
    # fascia, with rows along the lip and reveal for contact AO.
    z=mesh.style.cuts[0]
    shift=mesh.style.cab_shift
    x,y,_=side(z,1)[-1]
    row=crown(x,y,z,.041*clamp((z-SECTIONS[0][0])/.26))
    first=row
    for height,depth,rise in ((1.024,-.66,.018),(1.022,-.55,.018),
                              (1.001,-.518,.018),(.976,-.518,.018),
                              (.963,-.558,.014),(.901,-.558,.01),
                              (.878,-.522,.008),(.814,-.534,0),(.775,-.805,0)):
        depth+=shift
        nxt=crown(.773,height,depth,rise)
        out=(0,depth-row[0][2],row[0][1]-height)
        for i in range(len(row)-1):
            mesh.polygon("rubber",(row[i],nxt[i],nxt[i+1],row[i+1]),out)
        # Cap the ends exposed when either front door is open.
        for s,index in ((-1,0),(1,-1)):
            center=(s*.773,.93,-.755+shift)
            mesh.polygon("rubber",(center,row[index],nxt[index]),(s,0,0))
        row=nxt
    for s,index in ((-1,0),(1,-1)):
        mesh.polygon("rubber",((s*.773,.93,-.755+shift),row[index],first[index]),(s,0,0))


def interior(mesh,lod):
    # Sills below the open windows, with no solid cabin volumes.
    mesh.prism("rubber",0,.365,.124,1.646,.123,1.97)
    mesh.prism("rubber",0,.708,1.116,1.581,.657,.102)
    style=mesh.style
    for s in (-1,1):
        mesh.prism("rubber",s*.768,.351,.015,.095,.14,1.716)
        post=style.cuts[1]
        lower=max(.399,style.arch(post)+.025)
        mesh.prism("rubber",s*.803,(1.005+lower)/2,post,.049,1.005-lower,.045)
    dashboard(mesh)
    shift=style.cab_shift
    mesh.prism("fabric",0,.76,shift, .195,.125,1.01,.038)
    mesh.prism("rubber",0,.839,.085+shift,.157,.028,.49,.019)
    for s in (-1,1):
        x=s*.405
        mesh.prism("rubber",x,.565,.025+shift,.423,.304,.46)
        mesh.prism("fabric",x,.789,.005+shift,.435,.145,.49,.061)
        # Lean backrest, formed from two shaped trapezoid surfaces and proper sides.
        base=[(x-.226,.764,.20),(x+.226,.764,.20),(x+.217,.785,.40),(x-.217,.785,.40)]
        top=[(x-.174,1.128,.30),(x+.174,1.128,.30),(x+.169,1.141,.435),(x-.169,1.141,.435)]
        base=[add(p,(0,0,shift)) for p in base]
        top=[add(p,(0,0,shift)) for p in top]
        for i in range(4):
            j=(i+1)%4
            toward=((0,0,-1),(1,0,0),(0,0,1),(-1,0,0))[i]
            mesh.polygon("fabric",(base[i],base[j],top[j],top[i]),toward)
        mesh.polygon("fabric",top,(0,1,0))
        if not lod:
            for k in (-.07,.07):
                mesh.prism("chrome",x+k,1.146,.382+shift,.022,.081,.022)
        mesh.prism("fabric",x,1.212,.394+shift,.261,.142,.126,.04)
        for z,q in zip(style.cuts,style.cuts[1:]):
            mesh.panel=mesh.style.door(s,z)
            # Let the liner rise over the tire and swing with its own door.
            cuts=[z+.04]+[t for t in (WHEEL_Z[0],-1.08,-.92,.86,.98) if z+.04<t<q-.04]+[q-.04]
            for a,b in zip(cuts,cuts[1:]):
                def hem(t):
                    return (s*.79,max(.49,style.arch(t)+.05),t)
                mesh.polygon("fabric",(hem(a),hem(b),(s*.79,.996,b),(s*.79,.996,a)),(-s,0,0))
        mesh.panel=None
    if style.rear>1.19:
        mesh.prism("rubber",0,.722,1.52,1.44,.062,1.11)
    if not style.cargo:
        bench=style.cuts[-1]-.94 if style.body=="van" else 0
        mesh.prism("rubber",0,.57,.745+bench,1.41,.32,.45)
        mesh.prism("fabric",0,.795,.752+bench,1.43,.148,.49,.055)
        # Place the entire backrest and both headrests below the inside
        # plane of the rear glass. Reserve 32 mm measured normal to the pane.
        _,rail=mesh.style.roof_ends()
        _,belt,z=side(style.rear,1)[-1]
        slope=(z-rail[2])/(rail[1]-belt)
        def limit(height):
            return z-.013-slope*(height+.55*.013-belt)-.032*math.hypot(1,slope)
        head=min(.92+bench,limit(1.194)-.053)
        back=min(.969+bench,limit(1.108)-.09,head+.048)
        mesh.prism("fabric",0,.948,back,1.44,.32,.18,.054)
        mesh.prism("rubber",0,1.035,1.045+bench,1.52,.038,.15,.035)
        for x in (-.444,.444):
            mesh.prism("fabric",x,1.14,head,.236,.108,.106,.033)
    if not lod:
        wheel=(-.408,.981,-.381+shift)
        radial_y=unit((0,.85,-.52))
        mesh.ring("rubber",wheel,(1,0,0),radial_y,.146,.015)
        mesh.prism("rubber",*wheel,.087,.067,.053,.015)
        for s in (-1,1):
            mesh.prism("rubber",wheel[0]+s*.077,wheel[1]+.005,wheel[2],.109,.029,.028)
        mesh.prism("chrome",.075,.901,-.06+shift,.023,.132,.027)
        mesh.prism("rubber",.075,.967,-.06+shift,.045,.029,.045,.01)


def utility_trim(mesh,lod):
    style=mesh.style
    if style.body=="wagon" or (style.body=="jeep" and style.doors==4):
        # Put the two runners on feet just inside the rolled roof edges.
        start,end=style.roof_ends()
        a,b=start[2]+.16,end[2]-.16
        for s in (-1,1):
            x=s*start[0]*.78
            mesh.prism("molding",x,style.roof_height+.062,(a+b)/2,.046,.048,b-a)
            for z in (a+.06,b-.06):
                mesh.prism("rubber",x,style.roof_height-.002,z,.061,.092,.117)
    if style.body!="jeep":
        return
    for s in (-1,1):
        mesh.prism("molding",s*.923,.308,-.04,.148,.074,1.605,.06)

    # The spare sits outside the rear lamp plane at full depth.
    n=12 if lod else 20
    def circle(r,d):
        return [(r*math.cos(i*math.tau/n)*1.868/style.width,
                 1.255+r*math.sin(i*math.tau/n),2.24+d) for i in range(n)]
    mesh.prism("molding",0,1.24,2.18,.24,.22,.21)
    back=circle(.348,.015)
    mesh.polygon("rubber",back,(0,0,-1))
    for material,r,z in (("rubber",.37,.05),("rubber",.37,.19),("rubber",.33,.225),
                          ("rubber",.214,.225),("chrome",.195,.214),("molding",.12,.214)):
        front=circle(r,z)
        for i in range(n):
            mesh.polygon(material,(back[i-1],back[i],front[i],front[i-1]),
                         (front[i][0],front[i][1]-1.255,1))
        back=front
    mesh.polygon("chrome",back,(0,0,1))


def exterior_trim(mesh,lod):
    utility_trim(mesh,lod)
    if not lod:
        for s in (-1,1):
            # Real small flush handles and molded mirror mounts.
            cuts=mesh.style.cuts
            if mesh.style.body=="van":
                handles=[end-.16 for end in cuts[1:]]
            else:
                handles=(round(cuts[1]-.206,5),.776) if mesh.style.doors==4 else (cuts[1]-.17,)
            for z in handles:
                mesh.panel=mesh.style.door(s,z)
                w,y=section(z)
                mesh.prism("rubber",s*(w+.002),.892,z,.013,.031,.131,.006)
                mesh.prism("chrome",s*(w+.011),.898,z,.016,.024,.123,.007)
            mirror=cuts[0]+(.29 if mesh.style.body=="van" else .175)
            mesh.panel=mesh.style.door(s,mirror)
            mesh.prism("rubber",s*.833,1.074,mirror,.141,.064,.125,.02)
            mesh.prism("paint",s*.971,1.088,mirror-.004,.232,.102,.164,.033)
            mesh.prism("chrome",s*.973,1.095,mirror+.084,.181,.068,.018,.009)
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
            seal=part["material"] in ("underbody","rubber")
            target=returns if seal else sums
            normal=unit(cross(sub(b,a),sub(c,a)))
            for p,q,r in ((a,b,c),(b,c,a),(c,a,b)):
                cosine=dot(unit(sub(q,p)),unit(sub(r,p)))
                angle=math.acos(max(-1,min(1,cosine)))
                key=mesh.panel_seams.get(p,p)
                target[key]=add(target.get(key,(0,0,0)),scale(normal,angle))
    sums={**returns,**sums,**mesh.flank_normals}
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
            n=normals.get(mesh.panel_seams.get(p,p),tuple(ns[i*3:i*3+3]))
            key=(p,n,tuple(uv[i*2:i*2+2]))
            remap.append(lookup.setdefault(key,len(lookup)))
        part["positions"]=[v for p,n,t in lookup for v in p]
        part["normals"]=[v for p,n,t in lookup for v in n]
        if uv:
            part["uvs"]=[v for p,n,t in lookup for v in t]
        part["indices"]=[remap[i] for i in part["indices"]]


def render_mesh(lod,style=BodyStyle()):
    m=Mesh(style)
    shell(m,lod)
    for part in m.parts.values():
        part["shellIndexCount"]=len(part["indices"])
    if style.body=="van":
        van_footwell(m)
    else:
        engine_bay(m)
    interior(m,lod)
    exterior_trim(m,lod)
    weld_shell(m)
    return list(m.parts.values())


def cook(out,style=BodyStyle(),name="harbor-panel-sedan",*,parallel=True):
    near,far=render_mesh(False,style),render_mesh(True,style)
    centers,width=style.wheels()
    # Batch mode parallelizes cars instead of nesting pools for their LODs.
    if parallel:
        with ProcessPoolExecutor(max_workers=1) as pool:
            result=pool.submit(bake_ao,near,centers,style.tire_radius,width)
            bake_ao(far,centers,style.tire_radius,width)
            near=result.result()
    else:
        for parts in (near,far):
            bake_ao(parts,centers,style.tire_radius,width)
    cowl=style.cuts[0]
    hinges=[]
    if style.body!="van":
        hinges.append(dict(name="hood",pivot=[0,*style.fit((0,1.05,cowl))[1:]],axis=[1,0,0],radians=1.04))
    for s in (-1,1):
        for z in style.cuts[:-1]:
            hinges.append(dict(name=style.door(s,z),pivot=style.fit((s*.898,.8,z)),axis=[0,1,0],radians=s*1.08))
    asset=dict(version=3,hinges=hinges,sideGraphic=style.sign(),atlas="harbor-panel-sedan.jpg",solidPanelFinish=True,reflectionMap="harbor-car-reflection.jpg",
               wheelCenters=centers,wheelRadius=style.tire_radius,wheelWidth=width,
               parts=near,farParts=far)
    if style.front!="standard":
        asset["frontStrip"]=FACES.index(style.front)
    out.mkdir(parents=True,exist_ok=True)
    (out/(name+".json")).write_text(json.dumps(asset,separators=(",",":"))+"\n")
    print(name,*(sum(len(p["indices"]) for p in level)//3 for level in (near,far)),flush=True)


def lineup():
    path=Path(__file__).parent/"VehicleSource/Lineup.json"
    return [(entry["id"],BodyStyle(**entry["profile"])) for entry in json.loads(path.read_text())]


def cook_lineup(out):
    variants=lineup()
    out.mkdir(parents=True,exist_ok=True)
    cook_fronts(out/"harbor-fronts.jpg")
    with ProcessPoolExecutor(max_workers=3) as pool:
        jobs=[pool.submit(cook,out,style,name,parallel=False) for name,style in variants]
        for job in jobs:
            job.result()


if __name__ == "__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("output",type=Path)
    mode=p.add_mutually_exclusive_group()
    mode.add_argument("--profile",type=Path,help="JSON overrides for BodyStyle, in metres")
    mode.add_argument("--lineup",action="store_true",help="Cook the ten example bodies")
    args=p.parse_args()
    if args.lineup:
        cook_lineup(args.output)
    elif args.profile:
        style=BodyStyle(**json.loads(args.profile.read_text()))
        cook(args.output,style,args.profile.stem)
        if style.front!="standard":
            cook_fronts(args.output/"harbor-fronts.jpg")
    else:
        cook(args.output)
