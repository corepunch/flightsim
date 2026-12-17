"""The connected exterior and its wheel wells."""
from .layout import WHEEL_Z, ARCH_RADIUS, SECTIONS, CROWN, section, side, side_x_at, trimmed_side, flank_x, deck, sample_stations
from .glazing import framed_glass
from .panels import door_skin, hood_skin, flank
from .mesh import strip
from . import trail
from .vectors import along, scale, cross, sub, clamp, unit, lerp

def floor_panel(mesh,face):
    # The muffler is at the top and the front crossmember at the bottom.
    # Keep one mapping through the returns below both bumpers.
    nose,tail=SECTIONS[0][0]+.035,SECTIONS[-1][0]-.035
    mesh.polygon("floor",face,(0,-1,0),recipe=[(.5-x/1.68,(tail-z)/(tail-nose)) for x,y,z in face])


def end_panels(mesh,sign,lod):
    """Continue the bumper and valance around each corner into the fender."""
    style=mesh.style
    front=sign<0
    bumper="frontBumper" if front else "rearBumper"
    z,bend,join=[row[0] for row in (SECTIONS[:3] if front else SECTIONS[:-4:-1])]
    if front:
        join=min(join,style.cuts[0])
    for s in (-1,1):
        edge,turn=side(z,s),side(bend,s)
        flank=trimmed_side(style,join,s,lod)
        top=edge[4][1] if front else max(.806,style.trim_rows()[-1][0]+style.taillamp_height+.008)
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
            outer=(s*(side_x_at(bend,y)+overhang),y,bend)
            # A straight bumper needs no centre seam. Each side
            # continues independently only after the outer bend.
            center=(-abs(flat[0]),y,flat[2]) if index else (0,y,flat[2])
            rows.append([center,center,flat,flat,outer,outer,flank[index]])
        # Only the heavy utility blade needs a bevel on its face.
        for i,j in ((2,3),(5,4)):
            if style.body=="jeep":
                rows[i][3:-1]=rows[j][3:-1]
            else:
                rows[i]=rows[j]
        rows[6]=rows[5]
        # Raise only the exposed apron. The flat floor still meets the
        # chassis at the same height and the bumper stays level.
        if not front:
            rows[0]=[(x,y+.093*clamp((q-join)/.305),q) for x,y,q in rows[0]]
        lamp=len(rows)
        for y,index in ((bottom,7),(top,8)):
            x=s*side_x_at(z,y)
            fractions=(0,.61,.89,1) if front and style.short_4x4 else [f for f,_ in CROWN]
            rows.append([(x*f,y,z) for f in fractions]+[(s*side_x_at(bend,y),y,bend),flank[index]])
        rows.append(rows[-1][:-1]+[flank[9]])
        rows.append([(edge[5][0]*f,edge[5][1],z) for f,_ in CROWN]+[turn[5],flank[10]])
        for i,(low,high) in enumerate(zip(rows,rows[1:])):
            if i==lamp-1:
                high=high[:3]+[high[3]]+high[3:]
            for j in range(len(low)-1):
                face=(low[j],low[j+1],high[j+1],high[j])
                out=(0,0,sign) if j<3 else (s,0,0)
                if front and i==lamp and j<4 and style.short_4x4:
                    trail.nose(mesh,face,j)
                elif front and i==lamp and j<4:
                    u,v=(0,.395,.703,.79,1)[j:j+2]
                    mesh.polygon("fascia",face,out,crop=(u,0,v,1))
                elif not front and i==lamp and j<3:
                    # Both halves share the plate centre, without mirroring.
                    u,v=(.5+.5*s*f for f,_ in CROWN[j:j+2])
                    mesh.polygon("tail",face,out,crop=(u,0,v,1))
                # Vans have no side molding. End the blade at the bend
                # and close the taper to the fender with body paint.
                elif 2<=i<=4 and (j<5 or style.body!="van"):
                    mesh.polygon("molding",face,out,group=bumper if j<5 else None)
                elif i in (1,5,6) and j<5 and (style.body!="van" or i!=6):
                    finish="molding" if style.body in ("jeep","hatch") else "chrome"
                    if style.short_4x4 and i==6:
                        finish="chrome"
                    mesh.polygon(finish,face,out,group=bumper)
                else:
                    mesh.polygon("paint",face,out)
        border=rows[0]+[(s*.64,.262,join),(0,.262,join)]
        floor_panel(mesh,border)


def shade_flank(mesh,s,row):
    # Cutting the arch through the trim produces long, skinny triangles.
    # Take tangents on the uninterrupted curved panel instead. Keep the
    # actual bevel normals on the projecting black molding.
    def sample(y,z):
        return mesh.style.fit((s*flank_x(z,y),y,z))
    # The upper crease belongs to the side sheet even where the cowl
    # crosses it. Its tangent must not turn along a door cut.
    rail=row[-1]
    def belt_normal(z):
        slope=(section(z+.001)[0]-section(z-.001)[0])/.002
        # The distant flank spans the shoulder and belt in a single facet.
        # Use the rake of that facet where the near mesh has a rolled edge.
        rake=.049/.136 if mesh.distant else .85
        return unit((s,rake,-slope))
    def tangent(y,z):
        dy=sub(sample(y+.001,z),sample(y-.001,z))
        dz=sub(sample(y,z+.001),sample(y,z-.001))
        return unit(scale(cross(dy,dz),s))
    mesh.surface_normals[mesh.position(rail)]=belt_normal(rail[2])
    trim=mesh.style.trim_rows()[3][0]
    for i,point in enumerate(row[:-3]):
        x,y,z=point
        if 2<=i<=5 and abs(x)>flank_x(z,y)+1e-6:
            continue
        key=mesh.position(point)
        if key in mesh.surface_normals:
            continue
        if mesh.distant and y>trim:
            # Interpolate as if the sheet continued across the opening.
            t=clamp((y-trim)/(section(z)[1]-trim))
            mesh.surface_normals[key]=lerp(tangent(trim,z),belt_normal(z),t)
        else:
            mesh.surface_normals[key]=tangent(y,z)


def underbody(mesh,s,grid,rows):
    # The outer arch determines the silhouette. Fan it into a rectangular
    # liner so its subdivisions end at the lip instead of crossing the pan.
    def foot(z):
        return (s*.64,.262,z)
    floor=[z for z in grid.lip if z<=SECTIONS[-3][0] and rows[z][0][1]==.262]
    for axle in WHEEL_Z:
        a,b=axle-ARCH_RADIUS,axle+ARCH_RADIUS
        arc=[rows[z][0] for z in grid.lip if a<=z<=b]
        left,right=[(s*.64,mesh.style.arch(axle),z) for z in (a,b)]
        mesh.polygon("rubber",(foot(a),foot(b),right,left),(s,0,0))
        mesh.polygon("rubber",(foot(a),arc[0],left),(0,0,1))
        mesh.polygon("rubber",(foot(b),arc[-1],right),(0,0,-1))
        for u,v in zip(arc,arc[1:]):
            anchor=left if u[2]<axle else right
            mesh.polygon("rubber",(u,v,anchor),(0,u[2]-v[2],v[1]-u[1]))
        mesh.polygon("rubber",(left,right,rows[axle][0]),(0,-1,0))

    # Span the straight sections at full width. Only split at the two
    # bumper joins and the four well returns.
    for z,q in zip(floor,floor[1:]):
        if not any(z<axle<q for axle in WHEEL_Z):
            floor_panel(mesh,(rows[z][0],rows[q][0],foot(q),foot(z)))
    if s<0:
        edge=[foot(z) for z in floor]
        for i,(a,b) in enumerate(zip(edge,edge[1:])):
            front=(0,.262,a[2])
            rear=(0,.262,b[2])
            c,d=(-b[0],b[1],b[2]),(-a[0],a[1],a[2])
            if i==0:
                floor_panel(mesh,(front,a,b,c,d))
            elif i==len(edge)-2:
                floor_panel(mesh,(rear,c,d,a,b))
            else:
                floor_panel(mesh,(a,b,c,d))


def shell(mesh,layout,lod):
    # Every neighboring surface consumes the same station edges. Even the
    # underside follows the wheel openings instead of intersecting a box.
    style=mesh.style
    front,rear=style.cuts[0],style.rear

    grid=sample_stations(style,lod)
    stations=grid.belt
    flanks={s:grid.rows(style,s) for s in (-1,1)}
    for s,rows in flanks.items():
        liner=trail.flares(mesh,s,grid,rows) if style.short_4x4 else rows
        for z in grid.lip:
            if z>SECTIONS[-3][0]:
                break
            shade_flank(mesh,s,rows[z])
        for z,q in zip(grid.lip,grid.lip[1:]):
            if q>SECTIONS[-3][0]:
                break
            a,b=rows[z],rows[q]
            if not style.door(s,z):
                flank(mesh,s,a,b)
        underbody(mesh,s,grid,liner)

    for sign in (-1,1):
        end_panels(mesh,sign,lod)

    decks=[SECTIONS[0][0],SECTIONS[1][0],*stations,SECTIONS[-2][0],SECTIONS[-1][0]]
    nose=[deck(z) for z in decks if z<=front]
    if style.body=="van":
        for a,b in zip(nose,nose[1:]):
            strip(mesh,"paint",a,b,(0,1,0))
    else:
        hood_skin(mesh,nose)
    trunk=[deck(z) for z in decks if z>=rear]
    for row in trunk[1:-1]:
        for j in range(1,len(row)-1):
            row[j]=trunk[0][j]
    for a,b in zip(trunk,trunk[1:]):
        strip(mesh,"paint",a,b,(0,1,0))

    # All cabin paint follows the deck indices in the same welded mesh.
    # A two-tone finish can split the draw here without cutting the skin.
    body=mesh.parts["body"]
    body["cabinStart"]=len(body["indices"])

    roof,corners,split=layout.roof,layout.corners,layout.split
    roof=[[r[0],r[0],r[0],r[3],r[-1],r[-1],r[-1]] for r in roof]
    if style.short_4x4:
        trail.hardtop(mesh,roof)
    else:
        for a,b in zip(roof,roof[1:]):
            for i in range(len(a)-1):
                mesh.polygon(mesh.roof,(a[i],b[i],b[i+1],a[i+1]),(0,1,0))
    for z,index,sign in ((front,0,-1),(rear,len(roof)-1,1)):
        # The roof highlight stops at the header. Let the narrow
        # painted surround turn down to the glass over its own width.
        rail=roof[index][3]
        adjacent=roof[index-sign][3]
        slope=sub(style.fit(adjacent),style.fit(rail))
        mesh.surface_normals[mesh.position(rail)]=(0,1,-slope[1]/slope[2])
        base=deck(z)
        posts=[along(corners.get((index,s),roof[index][i]),base[i],style.door_corner_run)
               for i,s in ((0,-1),(-1,1))]
        framed_glass(mesh,base,roof[index],(0,.55,sign),posts)
    for s in (-1,1):
        for n,(z,q) in enumerate(zip(style.cuts,style.cuts[1:])):
            i=n*3
            door_skin(mesh,s,grid,flanks[s],roof[i:i+4],z,q,lod,(corners[i,s],corners[i+3,s]))
        if layout.extended:
            sill=[side(z,s)[-1] for z in stations if style.cuts[-1]<=z<=rear]
            header=[r[0 if s<0 else -1] for r in roof[split:]]
            posts=[along(corners[split,s],sill[0],style.door_corner_run),
                   along(header[-1],sill[-1],style.door_corner_run)]
            framed_glass(mesh,sill,header,(s,.25,0),posts,solid=layout.solid_quarter)
