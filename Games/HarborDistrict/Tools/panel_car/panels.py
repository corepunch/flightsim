"""Moving door contours, sheet metal and hood reveals."""
import math
from .glazing import door_glass
from .mesh import strip
from .vectors import add, along, arc, bilinear, lerp


def door_skin(mesh,s,grid,rows,rails,start,end,lod,peaks):
    # Closed leaves share the exact body perimeter. Panel ranges let the
    # renderer split them at the hinge without a ring of filler triangles.
    sides=[rows[z][:] for z in grid.lip if start<=z<=end]
    for a,b in zip(sides,sides[1:]):
        mesh.polygon("paint",(a[0],b[0],b[1],a[1]),(s,0,0))
    for row in sides:
        row[0]=row[1]
    top=[rail[0 if s<0 else -1] for rail in rails]
    steps=2 if lod else (4 if mesh.style.body=="van" else 3)
    curves=[]
    for i,j,z in ((0,1,start),(-1,-2,end)):
        if z in mesh.style.cuts[1:-1]:
            curves.append([peaks[i]])
        else:
            tip=along(peaks[i],sides[i][-1],mesh.style.door_corner_run)
            bend=arc(tip,peaks[i],top[j],steps)
            mesh.polygon(mesh.frame,[top[i],*bend],(s,0,0))
            curves.append(bend)
    header=curves[0]+curves[1][::-1]
    mesh.panel=mesh.style.door(s,start)
    for a,b in zip(sides,sides[1:]):
        flank(mesh,s,a,b)
    sill=[rows[z][-1] for z in grid.belt if start<=z<=end]
    door_glass(mesh,s,sill,peaks,header,steps)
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

    # Keep the bend behind the lamps. Unused arch subdivisions end
    # at the fenders instead of extending across the hood.
    control=[0,len(rings)-1] if mesh.distant else [0,1,len(rings)-1]
    if mesh.style.passenger and not mesh.distant:
        # One transverse control row gives the long hood a convex side view.
        target=(rings[1][3][2]+rings[-1][3][2])/2
        middle=min(range(2,len(rings)-1),key=lambda i:abs(rings[i][3][2]-target))
        control.insert(2,middle)
        row=rings[middle]
        row[1:-1]=[(x,y+.024*(1-.5*abs(x)),z) for x,y,z in row[1:-1]]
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
        # Blend the nose into the hood across the hood crown.
        for row,tilt in zip(fixed,(-.65,-.24,-.065,.045)):
            for i,j,s in ((0,1,-1),(-1,-2,1)):
                mesh.surface_normals[mesh.position(row[i])]=(s*.36,1,tilt)
                mesh.surface_normals[mesh.position(row[j])]=(s*.01,1,tilt)
            mesh.surface_normals[mesh.position(row[2])]=(0,1,tilt)
    mesh.panel="hood"
    for a,b in zip(lid,lid[1:]):
        strip(mesh,"paint",a,b,up)
    mesh.panel=None
