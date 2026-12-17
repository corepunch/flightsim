"""Door contours, glass and hood reveals."""
import math
from .mesh import strip
from . import trail
from .vectors import add, sub, scale, unit, lerp

def bilinear(quad,u,v):
    a,b,c,d=quad
    return lerp(lerp(a,b,u),lerp(d,c,u),v)


def frame_edge(mesh,edge,a,b,out):
    mid=len(edge)//2
    for k,(p,q) in enumerate(zip(edge,edge[1:])):
        mesh.polygon(mesh.frame,(p,q,a if k<mid else b),out)
    mesh.polygon(mesh.frame,(edge[mid],b,a),out)


def screen(mesh,bottom,top,out,posts):
    """Three broad facets follow the cowl and the bowed roof header."""
    poly=(bottom[0],bottom[-1],top[-1],top[0])
    def rail(t):
        ends=[bilinear(poly,u,t) for u in (.03,.97)]
        _,y,z=lerp(bottom[3],top[3],t)
        x=ends[1][0]*.32
        return [ends[0],(-x,y,z),(x,y,z),ends[1]]
    base,head=rail(.075),rail(.94)
    # Share the deck and header vertices, without extending their
    # intermediate samples all the way through the glass.
    for outer,inner in ((bottom,base),(top,head)):
        strip(mesh,mesh.frame,outer,[inner[i] for i in (0,0,1,1,2,3,3)],out)
    for i,post in zip((0,-1),posts):
        frame_edge(mesh,(bottom[i],post,top[i]),base[i],head[i],out)
    if mesh.style.short_4x4 and out[2]<0 and not mesh.distant:
        pane=trail.gasket(mesh,base+head[::-1],out)
        base,head=pane[:4],pane[4:][::-1]
    strip(mesh,"window",base,head,out)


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
        screen(mesh,bottom,top,out,posts)
        return
    edges=(bottom,(poly[1],posts[1],poly[2]),top[::-1],(poly[3],posts[0],poly[0]))
    if mesh.style.cargo:
        # Roll into the roof and belt over a narrow perimeter. A fan
        # through the centre would pull both highlights across the sign.
        panel=[bilinear(poly,u,v) for u,v in ((.035,.065),(.94,.065),(.94,.93),(.035,.93))]
        lower,upper=[mesh.style.fit(lerp(a,b,.5)) for a,b in (panel[:2],panel[2:])]
        rake=(abs(lower[0])-abs(upper[0]))/(upper[1]-lower[1])
        for i,edge in enumerate(edges):
            mesh.surface_normals[mesh.position(panel[i])]=(out[0],rake,0)
            frame_edge(mesh,edge,panel[i],panel[(i+1)%4],out)
        mesh.polygon(mesh.frame,panel,out)
        return
    if solid:
        # The fixed rear pillar is one continuous sheet.
        edge=[*bottom,posts[1],*top[::-1],posts[0]]
        center=bilinear(poly,.5,.5)
        for a,b in zip(edge,edge[1:]+edge[:1]):
            mesh.polygon(mesh.frame,(center,a,b),out)
        return
    margin=.09 if mesh.style.body=="van" else .15
    def trailing(u):
        left,right=lerp(poly[0],poly[3],u),lerp(poly[1],poly[2],u)
        # Keep a viable quarter light on short coupes with a raked roof.
        rear=mesh.style.longitudinal(right[2])
        edge=mesh.style.station(rear-mesh.style.rear_pillar)
        return max(.60,(edge-left[2])/(right[2]-left[2]))
    inside=[bilinear(poly,a,b) for a,b in ((.055,margin),(trailing(margin),margin),
                                           (trailing(1-margin),1-margin),(.055,1-margin))]
    inside[1]=rear_glass_foot(mesh.style,inside[0],inside[1],inside[2])
    for i,edge in enumerate(edges):
        frame_edge(mesh,edge,inside[i],inside[(i+1)%4],out)
    if mesh.style.short_4x4 and not mesh.distant:
        inside=trail.gasket(mesh,inside,out)
    mesh.polygon("window",inside,out)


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
            curves.append([head[i]])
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
    if mesh.style.short_4x4:
        # Keep the corner triangles local. Only one diagonal crosses the pane.
        a,b=curves
        mesh.polygon("window",[*foot,b[0],a[0]],out)
        mesh.polygon("window",[a[0],b[0],b[-1],a[-1]],out)
        for corner in curves:
            mesh.polygon("window",corner,out)
    else:
        mesh.polygon("window",[*foot,*inside[::-1]],out)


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
    steps=2 if lod else (3 if mesh.style.short_4x4 else 4)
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
            outer=[tip]
            inner=[peak]
        else:
            outer=arc(tip,peaks[i],top[j],steps)
            # At distance the narrow reveal ends where the corner starts.
            inner=outer if lod else arc(add(tip,move),peak,rail,steps)
            mesh.polygon(mesh.frame,[top[i],*outer],(s,0,0))
        outer_curves.append(outer)
        inner_curves.append(inner)
        mesh.polygon("rubber",(row[-1],tip,inner[0],sides[i][-1]),(s,0,0))
    header=inner_curves[0]+inner_curves[1][::-1]
    mesh.panel_seal(outer_curves[0]+outer_curves[1][::-1],header,(s,0,0))
    # The molding terminates at the same moving lip as the door hem.
    moving={row[0]:point for row,point in zip(sides,bottom)}
    for row,point in zip(sides,bottom):
        row[0]=row[1]=point
        row[2:8]=[moving.get(p,p) for p in row[2:8]]
    mesh.panel=mesh.style.door(s,start)
    for a,b in zip(sides,sides[1:]):
        flank(mesh,s,a,b)
    door_glass(mesh,s,[row[-1] for z,row in zip(cuts,sides) if z in grid.belt],inner_peaks,header,steps)
    mesh.panel=None


def flank(mesh,s,a,b):
    for i in range(len(a)-1):
        band=2<=i<=4 and mesh.style.body!="van"
        face=(a[i],b[i],b[i+1],a[i+1])
        # Run the diagonal to the shoulder on the low side of the
        # arch. The opposite diagonal can cut through a steep lip.
        if i==7 and a[i][1]<b[i][1]:
            face=face[1:]+face[:1]
        mesh.polygon("molding" if band else "paint",face,(s,0,0))


def hood_skin(mesh,rings):
    # Keep the outer crown facets on the fenders. Inset the lid along
    # the fitted surface so a short nose still has the same panel gap.
    up=(0,1,0)
    def inset(p,q):
        style=mesh.style
        a,b=style.fit(p),style.fit(q)
        t=style.door_gap/math.dist(a,b)
        x,y,_=lerp(p,q,t)
        # A long hood can span several different longitudinal scales.
        return (x,y,style.station(lerp(a,b,t)[2]))

    # Keep one bend behind the lamps. All the intermediate arch
    # stations terminate on the fenders, clear of the moving hood.
    control=[0,len(rings)-1] if mesh.distant else [0,1,len(rings)-1]
    fixed=[rings[i][1:-1] for i in control]
    lid=[row[:] for row in fixed]
    for i,j in ((0,1),(-1,-2)):
        for a,b in zip(control,control[1:]):
            flank=[r[i] for r in rings[a:b+1]]
            frame_edge_points=[rings[a][j],*flank,rings[b][j]]
            mesh.polygon("paint",frame_edge_points,up)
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
