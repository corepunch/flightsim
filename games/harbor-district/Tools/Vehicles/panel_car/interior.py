"""Cabin fittings and mechanical surfaces behind the moving panels."""
import math
from .layout import UPPER_SCALE, WHEEL_Z, crown, deck, section
from .vectors import add, unit
from .mesh import strip

def wall(mesh,z,low,high,x):
    mesh.polygon("rubber",[(-x,low,z),(x,low,z),(x,high,z),(-x,high,z)],(0,0,1))


def floor(mesh,y,a,b,x):
    mesh.polygon("rubber",[(-x,y,a),(x,y,a),(x,y,b),(-x,y,b)],(0,1,0))


def van_footwell(mesh):
    cowl=mesh.style.cuts[0]
    wall(mesh,cowl+.023,.4,section(cowl-.052)[1]-.02,.78)
    floor(mesh,.426,cowl,-.85,.62)


def dashboard(mesh):
    # Begin on the windshield seam so no sightline from the cabin passes
    # above the firewall and below the hood. Roll the pad over a recessed
    # fascia, with rows along the lip and reveal for contact AO.
    z=mesh.style.cuts[0]
    shift=mesh.style.cab_shift
    row=deck(z,mesh.style.passenger and not mesh.distant)
    contours=[row]
    profile=((1.010,-.66,.018),(.976,-.518,.018),(.963,-.558,.014),(.775,-.805,0))
    for height,depth,rise in profile:
        depth+=shift
        nxt=crown(.773,height,depth,rise)[::6]
        out=(0,depth-row[0][2],row[0][1]-height)
        edge=[nxt[i] for i in (0,0,0,0,1,1,1)] if len(row)>2 else nxt
        strip(mesh,"rubber",row,edge,out)
        contours.append(nxt)
        row=nxt
    # Close the two exposed ends with a fan from the recessed lip.
    for s,i in ((-1,0),(1,-1)):
        mesh.polygon("rubber",[contours[j][i] for j in (3,4,0,1,2)],(s,0,0))


def interior(mesh,lod):
    style=mesh.style
    shift=style.cab_shift
    floor(mesh,.426,-.861,1.109,.823)
    wall(mesh,1.109,.4,.935,.79)
    dashboard(mesh)
    for s in (-1,1):
        x=s*.405
        if not lod:
            mesh.polygon("fabric",[(x+a,.70,shift+b) for a,b in
                         ((-.22,-.23),(.22,-.23),(.22,.27),(-.22,.27))],(0,1,0))
        # Taper the seat back and carry the side profile into the headrest.
        def seat(a,y,z):
            return (x+a,y,z+shift)
        for sign in (-1,1):
            mesh.polygon("fabric",[seat(a,y,z) for a,y,z in
                         ((-.22,.68,.26+sign*.07),(.22,.68,.26+sign*.07),
                          (.17,1.14,.36+sign*.06),(-.17,1.14,.36+sign*.06))],(0,0,sign))
            mesh.polygon("fabric",[seat(sign*a,y,z) for a,y,z in
                         ((.22,.68,.19),(.22,.68,.33),(.17,1.14,.42),(.17,1.14,.30))],(sign,0,0))
        headrest(mesh,x,1.212,.394+shift,.261,.142,.126)
        for z,q in zip(style.cuts,style.cuts[1:]):
            mesh.panel=mesh.style.door(s,z)
            # Let the liner rise over the tire and swing with its own door.
            cuts=[z+.04]+[t for t in WHEEL_Z if z+.04<t<q-.04]+[q-.04]
            for a,b in zip(cuts,cuts[1:]):
                def hem(t):
                    return (s*.79,max(.49,style.arch(t)+.05),t)
                mesh.polygon("fabric",(hem(a),hem(b),(s*.79,.996,b),(s*.79,.996,a)),(-s,0,0))
        mesh.panel=None
    if style.rear>1.19:
        floor(mesh,.753,.965,2.075,.72)
    if not style.cargo:
        bench=style.cuts[-1]-.94 if style.body=="van" else 0
        if not lod:
            floor(mesh,.70,.51+bench,.99+bench,.715)
        # Fit the seats behind the chord between the posts. The bow of
        # the glass adds clearance towards the centre of the car.
        _,rail=mesh.style.roof_ends()
        z=style.rear
        belt=section(z)[1]
        slope=(z-rail[2])/(rail[1]-belt)
        def limit(height):
            return z-.013-slope*(height+.55*.013-belt)-.032/UPPER_SCALE*math.hypot(1,slope)
        head=min(.92+bench,limit(1.194)-.053)
        back=min(.969+bench,limit(1.108)-.09,head+.048)
        mesh.polygon("fabric",[(-.72,.69,back-.09),(.72,.69,back-.09),
                     (.72,1.108,back),(-.72,1.108,back)],(0,0,-1))
        mesh.polygon("fabric",[(-.72,1.108,back),(.72,1.108,back),
                     (.72,1.108,back+.09),(-.72,1.108,back+.09)],(0,1,0))
        mesh.polygon("fabric",[(-.72,1.108,back+.09),(.72,1.108,back+.09),
                     (.72,.75,back+.09),(-.72,.75,back+.09)],(0,0,1))
        floor(mesh,.947,.97+bench,1.12+bench,.76)
        for x in (-.444,.444):
            headrest(mesh,x,1.14,head,.236,.108,.106)
    if not lod:
        wheel=(-.408,.981,-.381+shift)
        radial_y=unit((0,.85,-.52))
        # The two-sided rim needs a silhouette, not a tubular cross section.
        def point(i,r):
            angle=math.tau*i/8
            return add(wheel,(r*math.cos(angle),r*math.sin(angle)*radial_y[1],r*math.sin(angle)*radial_y[2]))
        for i in range(8):
            mesh.polygon("rubber",[point(i,.16),point(i+1,.16),point(i+1,.13),point(i,.13)],(0,.52,.85))
        mesh.polygon("rubber",[add(wheel,(a,b,0)) for a,b in ((-.14,-.024),(.14,-.024),(.14,.024),(-.14,.024))],(0,0,1))


def headrest(mesh,x,y,z,w,h,d):
    # The seat hides the base. At distance the two broad faces
    # taper to a common ridge, retaining the silhouette from both sides.
    top=0 if mesh.distant else .5
    if top:
        mesh.polygon("fabric",[(x+a*w,y+h/2,z+b*d) for a,b in
                     ((-.5,-top),(.5,-top),(.5,top),(-.5,top))],(0,1,0))
    for sign in (-1,1):
        mesh.polygon("fabric",[(x+a*w,y+b*h,z+sign*c*d) for a,b,c in
                     ((-.5,-.5,.5),(.5,-.5,.5),(.5,.5,top),(-.5,.5,top))],(0,0,sign))
        mesh.polygon("fabric",[(x+sign*w/2,y+b*h,z+a*d) for a,b in
                     ((-.5,-.5),(.5,-.5),(top,.5),(-top,.5))],(sign,0,0))
