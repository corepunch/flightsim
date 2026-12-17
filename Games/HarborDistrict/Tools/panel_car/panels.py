"""Moving door contours, sheet metal and hood reveals."""
import math
from .glazing import door_glass
from .mesh import strip
from .vectors import add, along, arc, bilinear, lerp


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
    # Cab corners cross the stretched wheel stations on their way to the roof.
    steps=2 if lod else (4 if mesh.style.body=="van" else 3)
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


def door_pressing(mesh,s,face):
    """Crown van doors gently. Fold a recess into 4×4 doors."""
    a,b,c,d=face
    out=(s,0,0)
    if mesh.style.body!="jeep":
        crown=[add(lerp(p,q,.18),(s*.009,0,0)) for p,q in zip(face,(c,d,a,b))]
        for i,p in enumerate(crown):
            mesh.polygon("paint",(face[i-1],face[i],p,crown[i-1]),out)
        mesh.polygon("paint",crown,out)
        return
    def ring(u,v,depth):
        loop=[]
        for x,y in ((u+.032,v),(1-u-.032,v),(1-u,v+.11),(1-u,1-v-.11),
                    (1-u-.032,1-v),(u+.032,1-v),(u,1-v-.11),(u,v+.11)):
            w,h,z=bilinear(face,x,y)
            loop.append((w-s*depth,h,z))
        return loop
    lip=ring(.065,.13,0)
    panel=ring(.09,.215,.017)
    # Let the bevel catch a continuous highlight without dragging the
    # large, flat centre into the corner normals.
    for i,p in enumerate(panel):
        mesh.surface_normals[mesh.position(p)]=(s,-.06,0)
        dy,dz=((.43,0),(0,-.36),(-.49,0),(0,.36))[i//2]
        mesh.surface_normals[mesh.position(lip[i])]=(s,dy,dz)
    corners=(a,b,b,c,c,d,d,a)
    for i,p in enumerate(lip):
        mesh.polygon("paint",(corners[i-1],corners[i],p,lip[i-1]),out)
        mesh.polygon("paint",(lip[i-1],p,panel[i],panel[i-1]),out)
    mesh.polygon("paint",panel,out)


def flank(mesh,s,a,b):
    # An arch can divide the lower door into narrow wedges. Shape only
    # uninterrupted sheets with room for both returns above the trim.
    pressing=(mesh.panel and not mesh.style.passenger and not mesh.distant
              and min(row[7][1]-row[6][1] for row in (a,b))>.20
              and mesh.style.longitudinal(b[6][2])-mesh.style.longitudinal(a[6][2])>.50)
    for i in range(len(a)-1):
        band=2<=i<=4 and mesh.style.body!="van"
        face=(a[i],b[i],b[i+1],a[i+1])
        if i==6 and pressing:
            door_pressing(mesh,s,face)
            continue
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
    if mesh.style.passenger and not mesh.distant:
        # Blend the nose into the hood across the three control rows.
        for row,tilt in zip(fixed,(-.65,-.19,-.045)):
            for i,j,s in ((0,1,-1),(-1,-2,1)):
                mesh.surface_normals[mesh.position(row[i])]=(s*.36,1,tilt)
                mesh.surface_normals[mesh.position(row[j])]=(s*.01,1,tilt)
            mesh.surface_normals[mesh.position(row[2])]=(0,1,tilt)
    mesh.panel="hood"
    for a,b in zip(lid,lid[1:]):
        strip(mesh,"paint",a,b,up)
    mesh.panel=None
