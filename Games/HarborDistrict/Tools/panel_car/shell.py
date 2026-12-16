"""The connected exterior and its wheel wells."""
from .layout import SECTIONS, CROWN, side, side_x_at, trimmed_side, flank_x, crown, sample_stations
from .panels import door_skin, framed_glass, hood_skin, flank, along
from .mesh import strip
from .vectors import scale, cross, sub, lerp, clamp

def floor_panel(mesh,face):
    # The muffler is at the top and the front crossmember at the bottom.
    # Keep one mapping through the returns below both bumpers.
    nose,tail=SECTIONS[0][0]+.035,SECTIONS[-1][0]-.035
    mesh.polygon("floor",face,(0,-1,0),recipe=[(.5-x/1.68,(tail-z)/(tail-nose)) for x,y,z in face])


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


def shell(mesh,layout,lod):
    # Every neighboring surface consumes the same station edges. Even the
    # underside follows the wheel openings instead of intersecting a box.
    style=mesh.style
    front,rear=style.cuts[0],style.rear

    stations=sample_stations(style,lod)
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

    roof,corners,split=layout.roof,layout.corners,layout.split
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
        if layout.extended:
            sill=[side(z,s)[-1] for z in stations if style.cuts[-1]<=z<=rear]
            header=[r[0 if s<0 else -1] for r in roof[split:]]
            posts=[along(corners[split,s],sill[0],style.door_corner_run),
                   along(header[-1],sill[-1],style.door_corner_run)]
            framed_glass(mesh,sill,header,(s,.25,0),posts,solid=layout.solid_quarter)
