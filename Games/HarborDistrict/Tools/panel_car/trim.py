"""Body-specific trim, handles and mirrors."""
import math
from . import trail
from .layout import section, side_x_at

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
            # The sill closes the inner face of the running board.
            for face,out in [(((.849,.345),(.997,.345)),(0,1,0)),
                             (((.997,.345),(.997,.271)),(s,0,0))]:
                a,b=face
                finish="molding"
                if style.short_4x4:
                    finish="rubber" if out[1] else "chrome"
                mesh.polygon(finish,[(s*x,y,z) for (x,y),z in
                             ((a,-.8425),(b,-.8425),(b,.7625),(a,.7625))],out)
            if style.short_4x4:
                for z,sign in ((-.8425,-1),(.7625,1)):
                    mesh.polygon("rubber",[(s*x,y,z) for x,y in
                                 ((.849,.345),(.997,.345),(.997,.271))],(0,0,sign))

    if style.short_4x4:
        trail.spare(mesh)
        if not lod:
            trail.hardware(mesh)
        return

    # The spare sits outside the rear lamp plane at full depth.
    n=8 if lod else 12
    def circle(r,d):
        return [(r*math.cos(i*math.tau/n)*1.868/style.width,
                 1.255+r*math.sin(i*math.tau/n),2.24+d) for i in range(n)]

    back=circle(.348,.015)
    mesh.polygon("rubber",back,(0,0,-1))
    for material,r,z in (("rubber",.37,.205),("rubber",.195,.214)):
        front=circle(r,z)
        for i in range(n):
            mesh.polygon(material,(back[i-1],back[i],front[i],front[i-1]),
                         (front[i][0],front[i][1]-1.255,1))
        back=front
    mesh.polygon("chrome",back,(0,0,1))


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


def handle(mesh,s,start,end):
    """A raised chrome pull, measured from the latch in fitted metres."""
    style=mesh.style
    mesh.panel=style.door(s,start)
    latch=style.longitudinal(end)-style.door_gap
    def point(inset,height,depth):
        z=style.station(latch-inset)
        width,belt=section(z)
        # Match the door's shoulder-to-belt facet, including its rake.
        x=width-.052+.049*height/.136+.0015
        return (s*(x+depth*1.868/style.width),belt-height,z)
    # The mounting edge sinks into the skin. A dark return catches
    # the shadow under the grip without an extra floating decal.
    lower=[point(t,.092,-.008) for t in (.205,.050)]
    upper=[point(t,.052,-.008) for t in (.205,.050)]
    lip=[point(t,.067,.030) for t in (.193,.062)]
    mesh.polygon("chrome",(*upper,*lip[::-1]),(s,1,0))
    mesh.polygon("rubber",(*lower,*lip[::-1]),(s,-1,0))
    for i,sign in enumerate((-1,1)):
        mesh.polygon("chrome",(lower[i],upper[i],lip[i]),(0,0,sign))
    mesh.panel=None


def exterior_trim(mesh,lod):
    utility_trim(mesh,lod)
    if not lod:
        cuts=mesh.style.cuts
        for s in (-1,1):
            for start,end in zip(cuts,cuts[1:]):
                handle(mesh,s,start,end)
            mirror(mesh,s)
