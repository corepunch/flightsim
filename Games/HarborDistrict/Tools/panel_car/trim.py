"""Body-specific trim, handles and mirrors."""
import math
from .layout import section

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
                mesh.prism("rubber",x,style.roof_height-.002,z,.061,.092,.117)
    if style.body!="jeep":
        return
    for s in (-1,1):
        mesh.prism("molding",s*.923,.308,-.04,.148,.074,1.605,.06)

    # The spare sits outside the rear lamp plane at full depth.
    n=12 if lod else 20
    def circle(r,d):
        return [(r*math.cos(i*math.tau/n)*1.868/style.width,
                 1.255+r*math.sin(i*math.tau/n),2.24+d) for i in range(n)]
    mesh.prism("molding",0,1.24,2.18,.24,.22,.21)
    back=circle(.348,.015)
    mesh.polygon("rubber",back,(0,0,-1))
    for material,r,z in (("rubber",.37,.05),("rubber",.37,.19),("rubber",.33,.225),
                          ("rubber",.214,.225),("chrome",.195,.214),("molding",.12,.214)):
        front=circle(r,z)
        for i in range(n):
            mesh.polygon(material,(back[i-1],back[i],front[i],front[i-1]),
                         (front[i][0],front[i][1]-1.255,1))
        back=front
    mesh.polygon("chrome",back,(0,0,1))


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
                mesh.prism("rubber",s*(w+.002),.892,z,.013,.031,.131,.006)
                mesh.prism("chrome",s*(w+.011),.898,z,.016,.024,.123,.007)
            mirror=cuts[0]+(.29 if mesh.style.body=="van" else .175)
            mesh.panel=mesh.style.door(s,mirror)
            mesh.prism("rubber",s*.833,1.074,mirror,.141,.064,.125,.02)
            mesh.prism("paint",s*.971,1.088,mirror-.004,.232,.102,.164,.033)
            mesh.prism("chrome",s*.973,1.095,mirror+.084,.181,.068,.018,.009)
            mesh.panel=None
