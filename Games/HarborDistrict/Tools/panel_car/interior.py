"""Cabin fittings and mechanical surfaces behind the moving panels."""
import math
from .layout import SECTIONS, WHEEL_Z, crown, section, side
from .vectors import add, clamp, unit

def engine_bay(mesh):
    # The bay texture follows the raised cam cover and the lower side trays.
    # Orient its radiator edge toward the nose and its firewall toward the cab.
    cowl=mesh.style.cuts[0]
    rear=cowl-.038
    def bay(u,v):
        lift=.105 if .33<=u<=.75 and .10<=v<=.80 else 0
        return (1.45*(.5-u),.778+lift,rear-(rear+2.2)*v)
    us=(0,.29,.4,.69,.8,1)
    vs=(0,.13,.69,.89,1)
    for u,r in zip(us,us[1:]):
        for v,b in zip(vs,vs[1:]):
            mesh.polygon("engine",(bay(u,b),bay(r,b),bay(r,v),bay(u,v)),(0,1,0),crop=(u,v,r,b))
    # Box in the radiator, inner fenders and firewall, including the cowl
    # beneath the windshield. Neither footwell opens onto the engine bay.
    mesh.prism("rubber",0,.772,-2.208,1.47,.116,.096)
    rail_front,rail_end=-2.199,cowl-.027
    for s in (-1,1):
        mesh.prism("rubber",s*.75,.772,(rail_front+rail_end)/2,.104,.102,rail_end-rail_front)
    mesh.prism("rubber",0,.699,-.867,1.636,.664,.15)


def van_footwell(mesh):
    # Keep the cab floor between the front wheel wells.
    cowl=mesh.style.cuts[0]
    top=section(cowl-.052)[1]-.02
    mesh.prism("rubber",0,(top+.736)/2,cowl+.023,1.56,top-.736,.15)
    mesh.prism("rubber",0,.56,cowl+.023,1.24,.39,.15)
    mesh.prism("rubber",0,.365,(cowl-.85)/2,1.24,.123,-.85-cowl)


def dashboard(mesh):
    # Begin on the windshield seam so no sightline from the cabin passes
    # above the firewall and below the hood. Roll the pad over a recessed
    # fascia, with rows along the lip and reveal for contact AO.
    z=mesh.style.cuts[0]
    shift=mesh.style.cab_shift
    x,y,_=side(z,1)[-1]
    row=crown(x,y,z,.041*clamp((z-SECTIONS[0][0])/.26))
    first=row
    for height,depth,rise in ((1.024,-.66,.018),(1.022,-.55,.018),
                              (1.001,-.518,.018),(.976,-.518,.018),
                              (.963,-.558,.014),(.901,-.558,.01),
                              (.878,-.522,.008),(.814,-.534,0),(.775,-.805,0)):
        depth+=shift
        nxt=crown(.773,height,depth,rise)
        out=(0,depth-row[0][2],row[0][1]-height)
        for i in range(len(row)-1):
            mesh.polygon("rubber",(row[i],nxt[i],nxt[i+1],row[i+1]),out)
        # Cap the ends exposed when either front door is open.
        for s,index in ((-1,0),(1,-1)):
            center=(s*.773,.93,-.755+shift)
            mesh.polygon("rubber",(center,row[index],nxt[index]),(s,0,0))
        row=nxt
    for s,index in ((-1,0),(1,-1)):
        mesh.polygon("rubber",((s*.773,.93,-.755+shift),row[index],first[index]),(s,0,0))


def interior(mesh,lod):
    # Sills below the open windows, with no solid cabin volumes.
    mesh.prism("rubber",0,.365,.124,1.646,.123,1.97)
    mesh.prism("rubber",0,.708,1.116,1.581,.657,.102)
    style=mesh.style
    for s in (-1,1):
        mesh.prism("rubber",s*.768,.351,.015,.095,.14,1.716)
        post=style.cuts[1]
        lower=max(.399,style.arch(post)+.025)
        mesh.prism("rubber",s*.803,(1.005+lower)/2,post,.049,1.005-lower,.045)
    dashboard(mesh)
    shift=style.cab_shift
    mesh.prism("fabric",0,.76,shift, .195,.125,1.01,.038)
    mesh.prism("rubber",0,.839,.085+shift,.157,.028,.49,.019)
    for s in (-1,1):
        x=s*.405
        mesh.prism("rubber",x,.565,.025+shift,.423,.304,.46)
        mesh.prism("fabric",x,.789,.005+shift,.435,.145,.49,.061)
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
        if not lod:
            for k in (-.07,.07):
                mesh.prism("chrome",x+k,1.146,.382+shift,.022,.081,.022)
        mesh.prism("fabric",x,1.212,.394+shift,.261,.142,.126,.04)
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
        mesh.prism("rubber",0,.722,1.52,1.44,.062,1.11)
    if not style.cargo:
        bench=style.cuts[-1]-.94 if style.body=="van" else 0
        mesh.prism("rubber",0,.57,.745+bench,1.41,.32,.45)
        mesh.prism("fabric",0,.795,.752+bench,1.43,.148,.49,.055)
        # Place the entire backrest and both headrests below the inside
        # plane of the rear glass. Reserve 32 mm measured normal to the pane.
        _,rail=mesh.style.roof_ends()
        _,belt,z=side(style.rear,1)[-1]
        slope=(z-rail[2])/(rail[1]-belt)
        def limit(height):
            return z-.013-slope*(height+.55*.013-belt)-.032*math.hypot(1,slope)
        head=min(.92+bench,limit(1.194)-.053)
        back=min(.969+bench,limit(1.108)-.09,head+.048)
        mesh.prism("fabric",0,.948,back,1.44,.32,.18,.054)
        mesh.prism("rubber",0,1.035,1.045+bench,1.52,.038,.15,.035)
        for x in (-.444,.444):
            mesh.prism("fabric",x,1.14,head,.236,.108,.106,.033)
    if not lod:
        wheel=(-.408,.981,-.381+shift)
        radial_y=unit((0,.85,-.52))
        mesh.ring("rubber",wheel,(1,0,0),radial_y,.146,.015)
        mesh.prism("rubber",*wheel,.087,.067,.053,.015)
        for s in (-1,1):
            mesh.prism("rubber",wheel[0]+s*.077,wheel[1]+.005,wheel[2],.109,.029,.028)
        mesh.prism("chrome",.075,.901,-.06+shift,.023,.132,.027)
        mesh.prism("rubber",.075,.967,-.06+shift,.045,.029,.045,.01)
