#!/usr/bin/env python3
"""Build a metric, panel-modeled use of Harbor's 4x2 surface-material atlas."""
import argparse
import json
import math
from pathlib import Path
from panel_car_ao import bake as bake_ao

SURFACE = {
    "paint":"body", "window":"window", "rubber":"rubber", "fabric":"interior",
    "headlamp":"headlamp", "amber":"amber", "tail":"tail", "grille":"grille", "chrome":"chrome",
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


def fitted_uv(u,v):
    # The only UV-mapped body geometry is upholstery (second tile).
    return ((256+8+239*clamp(u))/1024,(8+239*clamp(v))/256)


class Mesh:
    def __init__(self):
        self.parts = {}
        self.lookup = {}

    def polygon(self, tile, p, toward, crop=(0,0,1,1), recipe=None):
        p = list(p)
        if recipe is None:
            recipe = ((0,1),(1,1),(1,0),(0,0))
        left, top, right, bottom = crop
        tex = ([fitted_uv(left+u*(right-left),top+v*(bottom-top)) for u,v in recipe]
               if tile=="fabric" else None)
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
DOOR_CUTS=(-.78,.11,.99)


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
    y=arch(z)
    wheel_lip=.037*clamp((y-.262)/.30)
    # Continuous sheet metal past the shoulder. The crease is a change in
    # slope, not a dark outline or an applied rub strip.
    return [(s*(w-.139+wheel_lip),y,z),(s*(w-.044),y+(b-y)*.28,z),
            (s*(w-.011),y+(b-y)*.64,z),(s*(w-.003),b-.158,z),
            (s*(w-.014),b-.032,z),(s*(w-.052),b,z)]


def side_x_at(z,y):
    profile=side(z,1)
    for a,b in zip(profile,profile[1:]):
        if y <= b[1]:
            return a[0]+(b[0]-a[0])*clamp((y-a[1])/max(.001,b[1]-a[1]))
    return profile[-1][0]


def bumper(mesh,z,s,lod):
    # Wraps with the fender; the thick fascia lives level with the corner body
    # rather than on a forward-projecting rectangular box.
    def ring(y,front,taper=0):
        edge=.75*(1-taper)
        p=[(0,y,z+s*front),(.57*(1-taper),y,z+s*front),
           (edge,y,z+s*(front*.69+.007)),(.783*(1-taper),y,z+s*.015)]
        for setback in (.072,.168):
            q=z-s*setback
            p.append((side_x_at(q,y)+.012-taper*.043,y,q))
        return [(-x,yy,zz) for x,yy,zz in reversed(p[1:])]+p
    sections=[("paint",ring(.420,.020,.073),ring(.460,.064,.023)),
              ("paint",ring(.460,.064,.023),ring(.491,.089)),
              ("rubber",ring(.491,.089),ring(.533,.091)),
              ("paint",ring(.533,.091),ring(.597,.060,.013)),
              ("paint",ring(.597,.060,.013),ring(.630,.015,.045))]
    for tile,low,hi in sections:
        for i in range(len(low)-1):
            j=i+1
            q=(low[i],low[j],hi[j],hi[i])
            outer=(1 if low[i][0]+low[j][0]>0 else -1,0,s) if i in (0,1,len(low)-3,len(low)-2) else (0,0,s)
            mesh.polygon(tile,q,outer,recipe=[(x/1.76+.5,(.63-y)/.22) for x,y,_ in q])
    # Thin trim sits on the same curved rubber face rather than floating off its corners.
    if not lod:
        low=ring(.526,.0932); hi=ring(.532,.0938,.001)
        for i in range(1,len(low)-2):
            j=i+1
            mesh.polygon("chrome",(low[i],low[j],hi[j],hi[i]),(0,0,s))


def bilinear(quad,u,v):
    a,b,c,d=quad
    return lerp(lerp(a,b,u),lerp(d,c,u),v)


def framed_glass(mesh, poly, out, gaps, shift, lod):
    """Four exterior frame faces and an independently inset glazing plane.

    The perimeter joins neighboring stations; the frame owns the opening and
    does not place opaque polygons behind the glazing.
    """
    u,v=gaps
    inside=[bilinear(poly,a,b) for a,b in ((u,v),(1-u,v),(1-u,1-v),(u,1-v))]
    inset=[sub(p,scale(out,shift)) for p in inside]
    for i in range(4):
        j=(i+1)%4
        mesh.polygon("paint",(poly[i],poly[j],inside[j],inside[i]),out)
        lip=scale(add(sub(inside[i],poly[i]),sub(inside[j],poly[j])),.5)
        mesh.polygon("rubber",(inside[i],inside[j],inset[j],inset[i]),add(lip,out))
    mesh.polygon("window",inset,out)


def shell(mesh,lod):
    z0=SECTIONS[0][0]; z1=SECTIONS[-1][0]
    stations=[s[0] for s in SECTIONS]
    if lod:
        stations=stations[::2]+[z1]
    arch_stations=[a+off for a in WHEEL_Z for off in
                   ((-.385,-.347,-.235,0,.235,.347,.385) if lod else
                    (-.385,-.370,-.347,-.30,-.215,-.112,0,.112,.215,.30,.347,.37,.385))]
    seam=.0035
    door_stations=[x for c in DOOR_CUTS for x in ((c,) if lod else (c-seam,c+seam))]
    stations=sorted(set(stations+arch_stations+door_stations))
    for z,q in zip(stations,stations[1:]):
        for s in (-1,1):
            a,b=side(z,s),side(q,s)
            slit=not lod and any(abs((z+q)*.5-k)<seam for k in DOOR_CUTS)
            for i in range(len(a)-1):
                points=(a[i],b[i],b[i+1],a[i+1])
                def side_uv(vertices):
                    return [((pt[2]-z0)/(z1-z0),clamp((1.10-pt[1])/.85)) for pt in vertices]
                if slit:
                    # Same paint inside the shallow door shut line. Only the
                    # millimetric paint returns darken from their true normals.
                    k=.004*s
                    inner=[(p[0]-k,p[1],p[2]) for p in points]
                    mesh.polygon("paint",inner,(s,0,0),recipe=side_uv(inner))
                    for f,g,n in ((0,3,(0,0,1)),(2,1,(0,0,-1))):
                        edge=(points[f],points[g],inner[g],inner[f])
                        mesh.polygon("paint",edge,n,recipe=side_uv(edge))
                else:
                    mesh.polygon("paint",points,(s,0,0),recipe=side_uv(points))
            # Curved rolled fender edge as a narrow normal-facing reveal. It
            # follows the wheel cutout and catches light without an extra outline.
            if max(a[0][1],b[0][1])>.27:
                ap=(a[0][0]-.019*s,a[0][1]-.021,z)
                bp=(b[0][0]-.019*s,b[0][1]-.021,q)
                mesh.polygon("paint",(a[0],b[0],bp,ap),(s,-.8,0))
            else:
                ap,bp=a[0],b[0]
            underside=[(ap[0]-.086*s,ap[1]-.018,z),(bp[0]-.086*s,bp[1]-.018,q)]
            mesh.polygon("rubber",(ap,bp,underside[1],underside[0]),(0,-1,0))
    # Narrow floor is below the glazing and inside the wheel wells.
    mesh.prism("rubber",0,.43,0,1.35,.20,4.14,.11)
    # Front and rear cap, with full rectangular bumper and tapered returns.
    for z,sign in ((z0,-1),(z1,1)):
        lo,hi=side(z,-1),side(z,1)
        for i in range(len(lo)-1):
            mesh.polygon("paint",(lo[i],hi[i],hi[i+1],lo[i+1]),(0,0,sign))
        bumper(mesh,z,sign,lod)
    # Crowned hood and trunk, with a precise edge seam and perimeter return.
    for a,b,is_hood in ((z0,-.872,True),(1.15,z1,False)):
        intervals=[a]+[z for z in stations if a<z<b]+[b]
        if lod and len(intervals)>6:
            intervals=intervals[::2]+([] if intervals[-1]==b else [b])
        for z,q in zip(intervals,intervals[1:]):
            rings=[]
            for t in (z,q):
                w,y=section(t)
                edge=w-.052
                rings.append([(edge*f,y+c,t) for f,c in
                              ((-1,0),(-.93,.017),(-.55,.034),(0,.043),(.55,.034),(.93,.017),(1,0))])
            p,r=rings
            inner_p=[(h[0]*.990,h[1]+.004,h[2]) for h in p]
            inner_r=[(h[0]*.990,h[1]+.004,h[2]) for h in r]
            for i in range(6):
                surface=(inner_p[i],inner_r[i],inner_r[i+1],inner_p[i+1])
                uv=[((x/1.82)+.5,(zz-a)/(b-a)) for x,_,zz in surface]
                mesh.polygon("paint",surface,(0,1,0),recipe=uv)
            for i in (0,-1):
                edge=(p[i],r[i],inner_r[i],inner_p[i])
                mesh.polygon("paint",edge,(0,1,0),recipe=[(x/1.82+.5,(zz-a)/(b-a)) for x,_,zz in edge])
        # Close front or rear transition into the existing fascia, not through the cabin.
        for t in (a,b):
            w,y=section(t)
            width=(w-.052)*.990
            ridge=[(width*f,y+c+.004,t) for f,c in
                   ((-1,0),(-.93,.017),(-.55,.034),(0,.043),(.55,.034),(.93,.017),(1,0))]
            for p,q in zip(ridge,ridge[1:]):
                mesh.polygon("paint",((p[0],y-.008,t),(q[0],y-.008,t),q,p),
                             (0,.6,-1 if t==a else 1))
    # The canopy is independent from the body deck, but the cowl and rear parcel deck close the body below glass.
    for z,y,l in ((-.86,1.005,.125),(1.12,1.014,.16)):
        mesh.prism("paint",0,y,z,1.7,.032,l,.038)


def cabin(mesh,lod):
    # Four corner rails define the roof and the glass planes. Same rail vertex
    # shared by the neighboring side, windshield and roof panels.
    low_z=(-.890,1.191); high_z=(-.345,.75)
    for s in (-1,1):
        a=(s*.842,1.02,low_z[0]); b=(s*.851,1.033,low_z[1])
        d=(s*.656,1.446,high_z[0]); c=(s*.674,1.443,high_z[1])
        side_quad=(a,b,c,d)
        # Separate front/rear openings leave a true solid B-pillar.
        for u,v in ((0,.487),(.487,1)):
            poly=(bilinear(side_quad,u,0),bilinear(side_quad,v,0),
                  bilinear(side_quad,v,1),bilinear(side_quad,u,1))
            framed_glass(mesh,poly,(s,.25,0),(.05 if u==0 else .046,.089),.012,lod)
    for data,sign in (((low_z[0],high_z[0],1.02,1.446,.842,.656),-1),
                      ((low_z[1],high_z[1],1.033,1.443,.851,.674),1)):
        bottom,top,ly,hy,r,k=data
        poly=((-r,ly,bottom),(r,ly,bottom),(k,hy,top),(-k,hy,top))
        framed_glass(mesh,poly,(0,.55,sign),(.055,.105),.013,lod)
    # Carved crown and a thin drip edge; dark underside only when viewed through glass.
    curves=[]
    for z in (-.348,.02,.40,.753):
        width=.659+(z+.348)*.015
        curves.append([(width*f,1.445+r,z) for f,r in
                       ((-1,0),(-.92,.025),(-.6,.044),(0,.053),(.6,.044),(.92,.025),(1,0))])
    for a,b in zip(curves,curves[1:]):
        for i in range(6):
            mesh.polygon("paint",(a[i],b[i],b[i+1],a[i+1]),(0,1,0),
                         recipe=[(x/1.37+.5,(z+.35)/1.104) for x,y,z in (a[i],b[i],b[i+1],a[i+1])])
        for i in (0,-1):
            p,q=a[i],b[i]; p0=(p[0],p[1]-.022,p[2]); q0=(q[0],q[1]-.022,q[2])
            mesh.polygon("paint",(p,q,q0,p0),(-1 if i==0 else 1,0,0))
        inner=[(x,y-.025,z) for x,y,z in (a[0],b[0],b[-1],a[-1])]
        mesh.polygon("fabric",inner,(0,-1,0),crop=(.25,.25,.72,.72))
    # Close the crown to the windshield/rear rails. Matching the true roof
    # profile here prevents an open slit or coplanar trim on a glancing camera.
    for ring,z,y,sign in ((curves[0],-.345,1.442,-1),(curves[-1],.75,1.438,1)):
        for p,q in zip(ring,ring[1:]):
            p0=(p[0],y,z-sign*.004); q0=(q[0],y,z-sign*.004)
            mesh.polygon("paint",(p0,q0,q,p),(0,0,sign))


def interior(mesh,lod):
    # Sills below the open windows, with no solid cabin volumes.
    mesh.prism("fabric",0,.666,.165,1.57,.065,1.92,.10)
    mesh.prism("rubber",0,.897,-.658,1.55,.19,.31,.06)
    mesh.prism("rubber",0,1.004,-.680,1.51,.075,.29,.076)
    mesh.prism("grille",-.411,1.036,-.567,.416,.072,.126,.021)
    mesh.prism("fabric",0,.76,0, .195,.125,1.01,.038)
    mesh.prism("rubber",0,.839,.085,.157,.028,.49,.019)
    for s in (-1,1):
        x=s*.405
        mesh.prism("rubber",x,.726,.025,.456,.082,.48,.055)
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
        mesh.prism("fabric",s*.761,.849,.238,.055,.32,1.57,.042)
    mesh.prism("fabric",0,.795,.752,1.43,.148,.49,.055)
    mesh.prism("fabric",0,.962,.974,1.44,.32,.185,.054)
    mesh.prism("rubber",0,1.078,1.087,1.52,.045,.268,.035)
    for x in (-.444,.444):
        mesh.prism("fabric",x,1.142,.992,.236,.13,.115,.033)
    if not lod:
        wheel=(-.408,1.034,-.437)
        radial_y=unit((0,.85,-.52))
        mesh.ring("rubber",wheel,(1,0,0),radial_y,.146,.015)
        mesh.prism("rubber",*wheel,.087,.067,.053,.015)
        for s in (-1,1):
            mesh.prism("rubber",wheel[0]+s*.077,wheel[1]+.005,wheel[2],.109,.029,.028)
        mesh.prism("chrome",.075,.901,-.06,.023,.132,.027)
        mesh.prism("rubber",.075,.967,-.06,.045,.029,.045,.01)


def lens(mesh,tile,x,z,sign,w,y,h,crop,depth):
    """A lens inset into a rubber border, with bevel facets and inset glass."""
    x0,x1=x-w/2,x+w/2
    y0,y1=y-h/2,y+h/2
    outline=((x0,y0,z),(x1,y0,z),(x1,y1,z),(x0,y1,z))
    d=.013
    o=.010
    center=((x0+d,y0+d,z+sign*depth),(x1-d,y0+d,z+sign*depth),
            (x1-d,y1-o,z+sign*depth),(x0+d,y1-o,z+sign*depth))
    for i in range(4):
        j=(i+1)%4
        mesh.polygon("rubber",(outline[i],outline[j],center[j],center[i]),(0,0,sign))
    mesh.polygon(tile,center,(0,0,sign),crop=crop)
    return center


def fascia(mesh,lod):
    for s in (-1,1):
        for tile,z,sign,width,y,height,uv in (
                ("headlamp",-2.287,-1,.400,.790,.154,(.06,.06,.748,.78)),
                ("tail",2.248,1,.400,.877,.158,(.025,.10,.95,.91))):
            inner=lens(mesh,tile,s*.576,z,sign,width,y,height,uv,.014)
            bottom,top=(inner[1],inner[2]) if s>0 else (inner[0],inner[3])
            # Use the actual front lens edge as the start of the corner lens.
            # No overlapping amber block or detached little rear corner patch.
            kind=(.81,.20,.975,.68) if sign==-1 else (.04,.28,.36,.78)
            rows=[bottom,lerp(bottom,top,.36),lerp(bottom,top,.68),top]
            for depth,t in ((.004,.03),(.043,.18),(.083,.42),(.132,.67),(.187,1)):
                end=z-sign*depth
                yl=y-height/2+.013+.014*t; yh=y+height/2-.010+.002*t
                next_rows=[]
                for mix_y in (0,.36,.68,1):
                    yy=yl+(yh-yl)*mix_y
                    next_rows.append((s*(side_x_at(end,yy)+.013),yy,end))
                for i in range(len(rows)-1):
                    j=i+1
                    xmin,ymin,xmax,ymax=kind
                    row_uv=(xmin,ymin+(ymax-ymin)*i/3,xmax,ymin+(ymax-ymin)*j/3)
                    mesh.polygon("amber" if sign==-1 else "tail",(rows[i],next_rows[i],next_rows[j],rows[j]),(s,0,sign*.55),crop=row_uv)
                rows=next_rows
    grille=[(-.36,.708,-2.306),(.36,.708,-2.306),(.36,.856,-2.306),(-.36,.856,-2.306)]
    mesh.polygon("grille",grille,(0,0,-1))
    for y in (.744,.809):
        mesh.prism("chrome",0,y,-2.319,.731,.018,.021,.007)
    mesh.prism("rubber",0,.717,2.294,.345,.162,.034,.023)
    mesh.prism("chrome",0,.724,2.314,.291,.109,.011,.008)
    if not lod:
        mesh.prism("chrome",0,.883,-2.324,.080,.028,.018,.006)
        for s in (-1,1):
            # Real small flush handles and molded mirror mounts.
            for z in (-.096,.776):
                w,y=section(z)
                mesh.prism("rubber",s*(w+.002),.892,z,.013,.031,.131,.006)
                mesh.prism("chrome",s*(w+.011),.898,z,.016,.024,.123,.007)
            mesh.prism("rubber",s*.833,1.074,-.715,.141,.064,.125,.02)
            mesh.prism("paint",s*.971,1.088,-.719,.232,.102,.164,.033)
            mesh.prism("chrome",s*.973,1.095,-.631,.181,.068,.018,.009)


def smooth_paint(part):
    # Join smooth neighbors that share actual geometry, never UV islands or
    # unrelated positions. Keep pronounced returns and actual panel lips hard.
    ps,ns=part["positions"],part["normals"]
    source=[tuple(ns[i:i+3]) for i in range(0,len(ns),3)]
    groups={}
    for i,normal in enumerate(source):
        groups.setdefault(tuple(ps[3*i:3*i+3]),set()).add(normal)
    for i,normal in enumerate(source):
        joined=[n for n in sorted(groups[tuple(ps[3*i:3*i+3])]) if dot(normal,n)>.86]
        if len(joined)>1:
            ns[3*i:3*i+3]=[round(v,5) for v in unit(tuple(map(sum,zip(*joined))))]


def render_mesh(lod):
    m=Mesh()
    shell(m,lod)
    cabin(m,lod)
    interior(m,lod)
    fascia(m,lod)
    smooth_paint(m.parts["body"])
    return list(m.parts.values())


def cook(out):
    near,far=render_mesh(False),render_mesh(True)
    bake_ao(near,far)
    asset=dict(version=1,atlas="harbor-panel-sedan.png",solidPanelFinish=True,reflectionMap="harbor-car-reflection.png",
               wheelCenters=[[s*.8,RADIUS,z] for z in WHEEL_Z for s in (-1,1)],
               wheelRadius=RADIUS,wheelWidth=.215,parts=near,farParts=far)
    out.mkdir(parents=True,exist_ok=True)
    (out/"harbor-panel-sedan.json").write_text(json.dumps(asset,separators=(",",":"))+"\n")
    for name,lod in (("near",near),("far",far)):
        stats={p["material"]:len(p["indices"])//3 for p in lod}
        print(name,sum(stats.values()),stats)


if __name__ == "__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("output",type=Path)
    cook(p.parse_args().output)
