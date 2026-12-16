"""Body-specific trim, handles and mirrors."""
import math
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
                mesh.polygon("molding",[(s*x,y,z) for (x,y),z in
                             ((a,-.8425),(b,-.8425),(b,.7625),(a,.7625))],out)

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
    mount=[point(-.027,y,t) for y,t in ((-.041,-.033),(-.041,.033),(.004,.033),(.004,-.033))]
    tip=[point(.074,y,t) for y,t in ((.021,-.021),(.021,.021),(.052,.021),(.052,-.021))]
    for i,normal in enumerate(((0,-1,0),(0,0,1),(0,1,0),(0,0,-1))):
        j=(i+1)%4
        mesh.polygon("rubber",(mount[i],mount[j],tip[j],tip[i]),normal)

    # A tapered cap and a narrow painted lip share the same six corners.
    outline=[(-.100,-.043),(.074,-.043),(.100,-.023),(.100,.020),(.078,.043),(-.100,.043)]
    cap=[point(.141+a*.78,.057+b*.69,-.045) for a,b in outline]
    rim=[point(.141+a,.057+b,.045) for a,b in outline]
    face=[point(.141+a*.93,.057+b*.83,.042) for a,b in outline]
    mesh.polygon("paint",cap,(0,0,-1))
    for i,(a,b) in enumerate(outline):
        c,d=outline[i-1]
        mesh.polygon("paint",(cap[i-1],cap[i],rim[i],rim[i-1]),(s*(b-d),c-a,0))
        mesh.polygon("paint",(rim[i-1],rim[i],face[i],face[i-1]),(0,0,1))
    mesh.polygon("chrome",face,(0,0,1))
    mesh.panel=None


def exterior_trim(mesh,lod):
    utility_trim(mesh,lod)
    if not lod:
        for s in (-1,1):
            # Real small flush handles and molded mirror mounts.
            cuts=mesh.style.cuts
            if mesh.style.body=="van":
                handles=[end-.16 for end in cuts[1:]]
            else:
                handles=(round(cuts[1]-.206,5),.776) if mesh.style.doors==4 else (cuts[1]-.17,)
            for z in handles:
                mesh.panel=mesh.style.door(s,z)
                w,y=section(z)
                for material,y,x in (("rubber",.886,w+.004),("chrome",.896,w+.012)):
                    mesh.polygon(material,[(s*x,y,z-.065),(s*x,y,z+.065),
                                           (s*x,y+.024,z+.065),(s*x,y+.024,z-.065)],(s,0,0))
            mirror(mesh,s)
