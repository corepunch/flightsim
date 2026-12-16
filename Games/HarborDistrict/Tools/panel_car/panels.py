"""Door contours, glass and hood reveals."""
import math
from .layout import wheel_distance, ARCH_RADIUS
from .mesh import strip
from .vectors import add, sub, scale, unit, cross, dot, lerp

def bilinear(quad,u,v):
    a,b,c,d=quad
    return lerp(lerp(a,b,u),lerp(d,c,u),v)


def frame_edge(mesh,edge,a,b,out):
    mid=len(edge)//2
    for k,(p,q) in enumerate(zip(edge,edge[1:])):
        mesh.polygon(mesh.frame,(p,q,a if k<mid else b),out)
    mesh.polygon(mesh.frame,(edge[mid],b,a),out)


def pane(mesh,inside,out,shift):
    if mesh.distant or mesh.style.body=="jeep":
        mesh.polygon("window",inside,out)
        return
    center=tuple(sum(v)/len(inside) for v in zip(*inside))
    if mesh.style.body=="van":
        # A visible rubber gasket wraps the side glass and windscreens.
        gasket=[lerp(p,center,.032) for p in inside]
        inset=[sub(p,scale(out,shift)) for p in gasket]
        strip(mesh,"rubber",[*inside,inside[0]],[*inset,inset[0]],out)
        mesh.polygon("window",inset,out)
        return
    inset=[sub(p,scale(out,shift)) for p in inside]
    for i,a in enumerate(inside):
        j=(i+1)%len(inside)
        edge=sub(inside[j],a)
        lip=cross(edge,out)
        if dot(lip,sub(center,a))<0:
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
    if out[2]:
        # Follow the deck crown at the centre so the dashboard stays
        # below the recessed glass. Fan the pane from this same point.
        mid=len(bottom)//2
        foot=lerp(bottom[mid],top[len(top)//2],.075)
        base_left,base_right=[bilinear(poly,u,.075) for u in (.03,.97)]
        right,left=[bilinear(poly,u,.94) for u in (.97,.03)]
        frame_edge(mesh,bottom[:mid+1],base_left,foot,out)
        frame_edge(mesh,bottom[mid:],foot,base_right,out)
        frame_edge(mesh,(poly[1],posts[1],poly[2]),base_right,right,out)
        frame_edge(mesh,top[::-1],right,left,out)
        frame_edge(mesh,(poly[3],posts[0],poly[0]),left,base_left,out)
        pane(mesh,[foot,base_right,right,left,base_left],out,.013)
        return
    margin=.09 if mesh.style.body=="van" else .15
    def trailing(u):
        if solid:
            return .945
        left,right=lerp(poly[0],poly[3],u),lerp(poly[1],poly[2],u)
        # Keep a viable quarter light on short coupes with a raked roof.
        rear=mesh.style.longitudinal(right[2])
        edge=mesh.style.station(rear-mesh.style.rear_pillar)
        return max(.60,(edge-left[2])/(right[2]-left[2]))
    inside=[bilinear(poly,a,b) for a,b in ((.055,margin),(trailing(margin),margin),
                                           (trailing(1-margin),1-margin),(.055,1-margin))]
    if not solid:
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
        if header[i]==peaks[i]:
            curves.append([head[i],along(head[i],head[j],mesh.style.door_corner_run/2)])
            continue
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


def door_skin(mesh,s,grid,rows,rails,start,end,lod,peaks):
    cuts=[z for z in grid.lip if start<=z<=end]
    gap=mesh.style.door_gap
    sides=[rows[z][:] for z in cuts]
    # The rocker belongs to the chassis. Above the tire the sill and
    # wheel opening meet, so there is no vertical strip to draw there.
    for a,b in zip(sides,sides[1:]):
        mesh.polygon("paint",(a[0],b[0],b[1],a[1]),(s,0,0))
    for row in sides:
        row[0]=row[1]
    offsets=[door_offset(mesh.style,s,z,start,end) for z in cuts]
    top=[rail[0 if s<0 else -1] for rail in rails]
    # The reveal follows the wheel opening, both pillars and the roof.
    # The edges coincide at their corners, including the molding bevels.
    # A cab door begins on the steep forward arc. Shift its bottom
    # corner along the opening as well as across the panel gap.
    hem=[(dx,gap+mesh.style.sill(z+dz)-mesh.style.sill(z),dz)
         for z,(dx,_,dz) in zip(cuts,offsets)]
    bottom=door_rim(mesh,s,[row[0] for row in sides],hem)
    steps=2 if lod else 4
    outer_curves=[]
    inner_curves=[]
    inner_peaks=[]
    for i,j,z in ((0,1,start),(-1,-2,end)):
        row=sides[i]
        move=offsets[i]
        center=z in mesh.style.cuts[1:-1]
        tip=peaks[i] if center else along(peaks[i],row[-1],mesh.style.door_corner_run)
        sides[i]=door_rim(mesh,s,row,[hem[i]]*2+[move]*(len(row)-2))
        # Samples on the arch share the upper part of the pillar column.
        for nearby in sides[1:-1]:
            if nearby[-1]==row[-1]:
                nearby[8:]=sides[i][8:]
        peak=add(peaks[i],add(move,(0,-gap,0)))
        inner_peaks.append(peak)
        rail=add(top[j],(s*.0015,-gap,0))
        if center:
            outer=[tip,top[j]]
            inner=[peak,rail]
        else:
            outer=arc(tip,peaks[i],top[j],steps)
            inner=arc(add(tip,move),peak,rail,steps)
            mesh.polygon(mesh.frame,[top[i],*outer],(s,0,0))
        outer_curves.append(outer)
        inner_curves.append(inner)
        mesh.polygon("rubber",(row[-1],tip,inner[0],sides[i][-1]),(s,0,0))
    header=inner_curves[0]+inner_curves[1][::-1]
    mesh.panel_seal(outer_curves[0]+outer_curves[1][::-1],header,(s,0,0))
    for row,point in zip(sides,bottom):
        if row[0]==row[7]:
            row[:8]=[point]*8
        else:
            row[0]=row[1]=point
    mesh.panel=mesh.style.door(s,start)
    for a,b,z,q in zip(sides,sides[1:],cuts,cuts[1:]):
        flank(mesh,s,a,b,z,q)
    door_glass(mesh,s,[row[-1] for z,row in zip(cuts,sides) if z in grid.belt],inner_peaks,header,steps)
    mesh.panel=None


def flank(mesh,s,a,b,z,q):
    on_sill=mesh.style.body!="van" and min(wheel_distance(z),wheel_distance(q))>=ARCH_RADIUS
    for i in range(len(a)-1):
        band=2<=i<=4 and on_sill
        face=(a[i],b[i],b[i+1],a[i+1])
        mesh.polygon("molding" if band else "paint",face,(s,0,0))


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
