"""Hardtop, nose and bolt-on equipment for the short trail 4×4."""
import math
from .layout import WHEEL_Z, ARCH_RADIUS, SECTIONS, UPPER_SCALE, deck
from .vectors import lerp


def hardtop(mesh,roof):
    # Keep the seal on the existing header. Roll the cap inboard on all
    # four edges, with a single broad crown clear of the door cut lines.
    ends=[]
    for row,sign in ((roof[0],1),(roof[-1],-1)):
        edge=[row[0],row[3],row[-1]]
        raised=[(x*.925,y+(.043 if x else .037),z+sign*.065) for x,y,z in edge]
        ends.append(raised)
        for i in (0,1):
            mesh.polygon("ivory",(edge[i],edge[i+1],raised[i+1],raised[i]),(0,1,0))
    front,rear=ends
    for i in (0,-1):
        rail=[r[i] for r in roof]
        mid=len(rail)//2
        for j,(p,q) in enumerate(zip(rail,rail[1:])):
            mesh.polygon("ivory",(p,q,front[i] if j<mid else rear[i]),(0,1,0))
        mesh.polygon("ivory",(front[i],rail[mid],rear[i]),(0,1,0))
        mesh.polygon("ivory",(front[i],rear[i],rear[1],front[1]),(0,1,0))
    for edge in ends:
        for x,y,z in edge:
            mesh.surface_normals[mesh.position((x,y,z))]=(x*.23,1,0)


def nose(mesh,face,j):
    """The mirrored trail strip has slots up to pixel 121 and a lamp centred at 155."""
    a,b,c,d=face
    out=(0,0,-1)
    def recess(p,depth):
        x,y,z=p
        return (x,y,mesh.style.station(mesh.style.longitudinal(z)+depth))
    if j==0:
        # Keep the folded edge behind the lamp and clear of the radiator.
        inner=[recess(lerp(p,q,.065),.017) for p,q in ((a,d),(b,c),(c,b),(d,a))]
        # The narrow return must not tilt the painted nose into the bumper.
        for point in (a,b,*inner):
            mesh.surface_normals[mesh.position(point)]=out
        for i in (0,1,2):
            mesh.polygon("paint",(face[i],face[i+1],inner[i+1],inner[i]),out)
        mesh.polygon("fascia",inner,out,crop=(0,0,.493,1))
    elif j==1 and not mesh.distant:
        def point(u,v):
            return lerp(lerp(a,b,u),lerp(d,c,u),v)
        # One ring gives the lens a physical rim. Its map already carries
        # the reflector and flutes, so the lens itself stays planar.
        angles=[math.tau*(i+.5)/8 for i in range(8)]
        circle=[(math.cos(t),math.sin(t)) for t in angles]
        outer=[recess(point(.5+.50*u,.5+.48*v),.014) for u,v in circle]
        lens=[point(.5+.44*u,.5+.42*v) for u,v in circle]
        corners=[c,c,d,d,a,a,b,b]
        for p in lens:
            mesh.surface_normals[mesh.position(p)]=out
        for i,p in enumerate(outer):
            mesh.polygon("paint",(corners[i-1],corners[i],p,outer[i-1]),out)
            mesh.polygon("chrome",(outer[i-1],p,lens[i],lens[i-1]),out)
        mesh.polygon("fascia",lens,out,recipe=[((156+26*u)/248,.5-.42*v) for u,v in circle])
    elif j==2:
        mesh.polygon("paint",face,out)
    else:
        u,v=(.493,.78) if j==1 else (.79,1)
        mesh.polygon("fascia",face,out,crop=(u,0,v,1))


def flares(mesh,s,grid,rows):
    # Split the upper edge of each opening in two. The original circular
    # edge moves out over the tire and the shoulder rises to meet the lip.
    # The liner still ends on the same circle at both levels of detail.
    liner=rows.copy()
    for axle in WHEEL_Z:
        # End the flare exactly where the upper molding meets the opening.
        lo,hi=sorted(upper for edge,_,upper in grid.trim if abs(edge-axle)<=ARCH_RADIUS+1e-6)
        arc=[z for z in grid.lip if lo<=z<=hi]
        previous=None
        for z in arc:
            row=rows[z]
            foot=row[0]
            x,y,_=foot
            rise=math.sqrt(1-((z-axle)/ARCH_RADIUS)**2)
            end=z in (arc[0],arc[-1])
            lip=(x+s*(.033 if end else .079),y,z)
            root=foot if end else (x,y+.057,z)
            liner[z]=[lip,*row[1:]]
            rows[z]=[root if p==foot else p for p in row]
            if previous:
                a,b=previous
                mesh.polygon("rubber",(a,lip,root,b),(s,1,0))
            if end:
                lower=grid.lip[grid.lip.index(z)+(-1 if z==lo else 1)]
                mesh.polygon("rubber",(rows[lower][0],lip,root),(0,1,0))
            previous=lip,root
            mesh.surface_normals[mesh.position(lip)]=(s,.55*rise,.55*(z-axle)/ARCH_RADIUS)
    return liner


def gasket(mesh,outline,out):
    # The outer edge stays welded to the painted surround. The glass sits
    # just inboard of the black reveal so reflections stop at the seal.
    center=tuple(sum(values)/len(outline) for values in zip(*outline))
    inner=[]
    for p in outline:
        x,y,z=lerp(p,center,.047)
        if out[0]:
            x-=out[0]*.013
        else:
            z=mesh.style.station(mesh.style.longitudinal(z)-out[2]*.013)
        inner.append((x,y,z))
    for i,p in enumerate(outline):
        mesh.polygon("rubber",(outline[i-1],p,inner[i],inner[i-1]),out)
    return inner


def spare(mesh):
    # Use the same 124 texels across a steel wheel as on the rolling tires.
    n=10 if mesh.distant else 13
    def point(i,front):
        angle=i*math.tau/n
        u,v=math.cos(angle),math.sin(angle)
        # Undo the upper body's vertical compression to keep the rim round.
        radius=.353 if front else .34
        return (radius*u*1.868/mesh.style.width,1.255+radius*v/UPPER_SCALE,
                SECTIONS[-1][0]+(.214 if front else .015))
    rear=[point(i,False) for i in range(n)]
    face=[point(i,True) for i in range(n)]
    mesh.polygon("rubber",rear,(0,0,-1))
    normals=[(math.cos(i*math.tau/n),math.sin(i*math.tau/n),-.065) for i in range(n)]
    for i in range(n):
        mesh.polygon("spare",(rear[i-1],rear[i],face[i],face[i-1]),normals[i],
                     normals=[normals[t] for t in (i-1,i,i,i-1)],
                     recipe=[(u/128,v/128) for u,v in ((2,2),(2,18),(17,18),(17,2))])
    uv=[(.5+62/128*math.cos(i*math.tau/n),.5-62/128*math.sin(i*math.tau/n)) for i in range(n)]
    mesh.polygon("spare",face,(0,0,1),recipe=uv)

def hardware(mesh):
    style=mesh.style
    nose=SECTIONS[0][0]-style.bumper_depth
    cowl=deck(style.cuts[0])
    for s in (-1,1):
        # The back of each rubber guard sits inside the blade.
        profile=[(.45,nose+.046),(.464,nose-.047),(.622,nose-.04),(.58,nose+.065)]
        sides=[]
        for sign in (-1,1):
            side=[(s*.384+sign*.046,y,z) for y,z in profile]
            mesh.polygon("rubber",side,(sign,0,0))
            sides.append(side)
        left,right=sides
        for i,out in enumerate(((0,-1,0),(0,0,-1),(0,1,0))):
            mesh.polygon("rubber",(left[i],right[i],right[i+1],left[i+1]),out)

        # Park the blades above the moving lid. Follow the bowed cowl so
        # both spindles enter the painted strip below the windshield.
        def wiper(x,h):
            origin=lerp(cowl[3],cowl[0 if s<0 else -1],x)
            return (origin[0],origin[1]+h,origin[2]+h*.19-.012)
        for a,b,y,h,width in ((.81,.41,.023,.14,.018),(.09,.74,.145,.12,.021)):
            mesh.polygon("rubber",(wiper(a,y),wiper(b,h),wiper(b,h+width),wiper(a,y+width)),(0,0,-1))
