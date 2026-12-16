"""Cabin fittings and mechanical surfaces behind the moving panels."""
import math
from .layout import UPPER_SCALE, WHEEL_Z, crown, deck, section, side
from .vectors import add, unit
from .mesh import strip

def engine_bay(mesh):
    # The bay texture follows the raised cam cover and the lower side trays.
    # Orient its radiator edge toward the nose and its firewall toward the cab.
    cowl=mesh.style.cuts[0]
    rear=cowl-.038
    def bay(u,v):
        lift=.105 if .33<=u<=.75 and .10<=v<=.80 else 0
        return (1.45*(.5-u),.778+lift,rear-(rear+2.2)*v)
    us=vs=(0,1) if mesh.distant else (0,.4,.69,1)
    for u,r in zip(us,us[1:]):
        for v,b in zip(vs,vs[1:]):
            mesh.polygon("engine",(bay(u,b),bay(r,b),bay(r,v),bay(u,v)),(0,1,0),crop=(u,v,r,b))
    # Box in the radiator, inner fenders and firewall, including the cowl
    # beneath the windshield. Neither footwell opens onto the engine bay.
    for s in (-1,1):
        x=s*.725
        mesh.polygon("rubber",[(x,.778,-2.2),(x,.778,rear),(s*.82,.844,rear),(s*.82,.844,-2.2)],(0,1,0))
    mesh.polygon("rubber",[(-.82,.844,-2.2),(.82,.844,-2.2),(.725,.778,-2.2),(-.725,.778,-2.2)],(0,0,1))
    wall(mesh,rear,.425,section(rear)[1]-.010,.82)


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
    first=row=deck(z)
    profile=((1.010,-.66,.018),(1.001,-.518,.018),(.976,-.518,.018),
             (.963,-.558,.014),(.901,-.558,.01),(.878,-.522,.008),(.775,-.805,0))
    for height,depth,rise in ((profile[0],profile[2],profile[3],profile[-1]) if mesh.distant else profile):
        depth+=shift
        nxt=crown(.773,height,depth,rise)[::3]
        out=(0,depth-row[0][2],row[0][1]-height)
        # Meet every cowl vertex before simplifying the rows inside.
        edge=[nxt[i] for i in (0,0,1,1,1,2,2)] if row is first else nxt
        strip(mesh,"rubber",row,edge,out)
        # Cap the ends exposed when either front door is open.
        for s,index in ((-1,0),(1,-1)):
            center=(s*.773,.93,-.755+shift)
            mesh.polygon("rubber",(center,row[index],nxt[index]),(s,0,0))
        row=nxt
    for s,index in ((-1,0),(1,-1)):
        mesh.polygon("rubber",((s*.773,.93,-.755+shift),row[index],first[index]),(s,0,0))


def interior(mesh,lod):
    # Sills below the open windows, with no solid cabin volumes.
    floor(mesh,.426,-.861,1.109,.823)
    wall(mesh,1.109,.4,.935,.79)
    style=mesh.style
    if not lod:
        for s in (-1,1):
            post=style.cuts[1]
            lower=max(.399,style.arch(post)+.025)
            mesh.prism("rubber",s*.803,(1.005+lower)/2,post,.049,1.005-lower,.045)
    dashboard(mesh)
    shift=style.cab_shift
    if not lod:
        mesh.prism("fabric",0,.76,shift,.195,.125,1.01)
    for s in (-1,1):
        x=s*.405
        if not lod:
            mesh.prism("fabric",x,.645,.005+shift,.435,.433,.49)
        # Lean backrest, formed from two shaped trapezoid surfaces and proper sides.
        base=[(x-.226,.764,.20),(x+.226,.764,.20),(x+.217,.785,.40),(x-.217,.785,.40)]
        top=[(x-.174,1.128,.30),(x+.174,1.128,.30),(x+.169,1.141,.435),(x-.169,1.141,.435)]
        base=[add(p,(0,0,shift)) for p in base]
        top=[add(p,(0,0,shift)) for p in top]
        for i in range(4):
            j=(i+1)%4
            toward=((0,0,-1),(1,0,0),(0,0,1),(-1,0,0))[i]
            mesh.polygon("fabric",(base[i],base[j],top[j],top[i]),toward)
        mesh.polygon("fabric",top,(0,1,0))
        headrest(mesh,x,1.212,.394+shift,.261,.142,.126)
        for z,q in zip(style.cuts,style.cuts[1:]):
            mesh.panel=mesh.style.door(s,z)
            # Let the liner rise over the tire and swing with its own door.
            cuts=[z+.04]+[t for t in (WHEEL_Z[0],-1.08,-.92,.86,.98) if z+.04<t<q-.04]+[q-.04]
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
            mesh.prism("fabric",0,.65,.752+bench,1.43,.438,.49)
        # Place the entire backrest and both headrests below the inside
        # plane of the rear glass. Reserve 32 mm measured normal to the pane.
        _,rail=mesh.style.roof_ends()
        _,belt,z=side(style.rear,1)[-1]
        slope=(z-rail[2])/(rail[1]-belt)
        def limit(height):
            return z-.013-slope*(height+.55*.013-belt)-.032/UPPER_SCALE*math.hypot(1,slope)
        head=min(.92+bench,limit(1.194)-.053)
        back=min(.969+bench,limit(1.108)-.09,head+.048)
        mesh.prism("fabric",0,.948,back,1.44,.32,.18)
        floor(mesh,.947,.97+bench,1.12+bench,.76)
        for x in (-.444,.444):
            headrest(mesh,x,1.14,head,.236,.108,.106)
    if not lod:
        wheel=(-.408,.981,-.381+shift)
        radial_y=unit((0,.85,-.52))
        # The two-sided rim needs a silhouette, not a tubular cross section.
        def point(i,r):
            angle=math.tau*i/12
            return add(wheel,(r*math.cos(angle),r*math.sin(angle)*radial_y[1],r*math.sin(angle)*radial_y[2]))
        for i in range(12):
            mesh.polygon("rubber",[point(i,.16),point(i+1,.16),point(i+1,.13),point(i,.13)],(0,.52,.85))
        mesh.prism("rubber",*wheel,.27,.055,.04)


def headrest(mesh,x,y,z,w,h,d):
    # Both profiles need side faces through the transparent side windows.
    mesh.prism("fabric",x,y,z,w,h,d)
