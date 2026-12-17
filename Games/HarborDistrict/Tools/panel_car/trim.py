"""Body-specific trim and mirrors."""
import math
from . import trail
from .circles import segments
from .layout import SECTIONS, UPPER_SCALE, section, side_x_at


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
                mesh.polygon("rubber",[(x,style.roof_height+y,z+t) for y,t in
                             ((-.05,-.06),(-.05,.06),(.04,.06),(.04,-.06))],(s,0,0))
    if style.body!="jeep":
        return
    if not lod:
        for s in (-1,1):
            running_board(mesh,s)
    spare(mesh)
    if style.short_4x4 and not lod:
        trail.hardware(mesh)


def running_board(mesh,s):
    # Tuck the ends in towards the sill, leaving a bright rolled edge
    # below the rubber step and a recessed black skirt underneath it.
    profile=[(.849,.345),(.981,.345),(.999,.326),(.988,.282),(.855,.272)]
    rails=[]
    for z,sign in ((-.8425,-1),(.7625,1)):
        rail=[(s*x,y,z-sign*max(x-.86,0)*.62) for x,y in profile]
        mesh.polygon("rubber",rail,(0,0,sign))
        rails.append(rail)
    a,b=rails
    for i,finish in enumerate(("rubber","chrome","molding","rubber")):
        x,y=profile[i]
        u,v=profile[i+1]
        mesh.polygon(finish,(a[i],a[i+1],b[i+1],b[i]),(s*(y-v),u-x,0))


def spare(mesh):
    # Use the same 124 texels across a steel wheel as on the rolling tires.
    n=segments(mesh.style.tire_radius,mesh.distant)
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


def mirror(mesh,s):
    # Anchor the stalk to the painted shoulder of the moving front
    # door, clear of the glass even on the short cab-over nose.
    style=mesh.style
    cowl=style.longitudinal(style.cuts[0])
    z=style.station(cowl+(.29 if style.body=="van" else .22))
    mesh.panel=style.door(s,z)
    belt=section(z)[1]
    x=side_x_at(z,belt-.018)
    def point(dx,dy,dz):
        return (s*(x+dx),belt+dy,style.station(style.longitudinal(z)+dz))
    mount=[point(-.027,-.03,t) for t in (-.033,.033)]
    tip=[point(.074,.042,t) for t in (-.021,.021)]
    mesh.polygon("rubber",(*mount,*tip[::-1]),(0,1,0))
    mesh.polygon("rubber",[point(a,b,0) for a,b in
                 ((-.027,-.041),(.074,.021),(.074,.052),(-.027,.004))],(0,0,1))
    outline=[(-.100,-.043),(.092,-.038),(.092,.038),(-.100,.043)]
    cap=[point(.141+a*.78,.057+b*.69,-.045) for a,b in outline]
    rim=[point(.141+a,.057+b,.045) for a,b in outline]
    mesh.polygon("paint",cap,(0,0,-1))
    for i,(a,b) in enumerate(outline):
        c,d=outline[i-1]
        mesh.polygon("paint",(cap[i-1],cap[i],rim[i],rim[i-1]),(s*(b-d),c-a,0))
    mesh.polygon("chrome",rim,(0,0,1))
    mesh.panel=None


def exterior_trim(mesh,lod):
    utility_trim(mesh,lod)
    if not lod:
        for s in (-1,1):
            mirror(mesh,s)
