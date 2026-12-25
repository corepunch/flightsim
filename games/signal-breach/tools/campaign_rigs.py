"""Signal Breach original rigid plate rigs. Model units are metres, +Z is forward."""
import math
from enemy_mesh import EnemyMesh, add, sub, dot, cross, unit, scale, transform, rigid, loft, section

ARM, EDGE, DARK, LIGHT, VENT, BAND, CORE, FOOT = range(8)


def child(m, parent, name, center):
    """Parent-space motion, model-space authored anchors for rigid skinning."""
    m.joints.append((m.joints[parent][0]+'/'+name, center))
    return len(m.joints)-1


def piece(m, name, joint, start, end, widths, finish=ARM, cap=EDGE, sides=6):
    """Loft connected bevel rings between two authored anchors, owned by one joint."""
    delta = sub(end, start)
    length = math.sqrt(dot(delta, delta))
    z = unit(delta)
    x = unit(cross((0, 1, 0), z)) if abs(z[1]) < .985 else (1, 0, 0)
    y = unit(cross(z, x))
    x = unit(cross(y, z))
    rings = [section(w, h, length * t, sides=sides) for t, w, h in widths]
    loft(m, name, rings, transform(start, x, y, z), [rigid(joint)]*len(rings), finish, (DARK, cap))


def bar(m, name, j, a, b, w, h, surface=ARM, tip=.75, sides=6, cap=EDGE):
    piece(m, name, j, a, b, [(0,w*.72,h*.72),(.18,w,h),(.79,w*.94,h*.94),(1,w*tip,h*tip)],
          surface, cap, sides)


def pin(m, name, j, center, axis, radius, length, face=EDGE):
    z = unit(axis)
    bar(m, name, j, add(center,scale(z,-length/2)),add(center,scale(z,length/2)),
        radius,radius,DARK,tip=.86,sides=8,cap=face)


def optic(m, name, j, center, direction, w, h):
    n = unit(direction)
    bar(m,name+' socket',j,add(center,scale(n,-.035)),center,w*1.25,h*1.32,DARK,tip=1,sides=8)
    bar(m,name+' glass',j,center,add(center,scale(n,.025)),w,h,CORE,tip=.88,sides=8,cap=LIGHT)


def plate(m, name, j, outline, peak, finish=ARM, reverse=DARK):
    """A cambered foil: dramatic planform, real leading edge, separate lower skin."""
    from enemy_mesh import average
    mid = average(outline)
    uv = [(p[0],p[2]) for p in outline]
    for label, offset, material in ((' crown',peak,finish), (' underside',-.35*peak,reverse)):
        c=m.chart(name+label,material)
        for i,p in enumerate(outline):
            k=(i+1)%len(outline)
            c.extend([p,outline[k],add(mid,(0,offset,0))],[rigid(j)]*3,
                     [uv[i],uv[k],average(uv)],mid)


def lantern():
    m=EnemyMesh('Lantern','Body',(0,.67,0))
    piece(m,'Counterweight',0,(0,.38,0),(0,.57,0),[(0,.035,.035),(.34,.105,.105),(1,.076,.076)],DARK,BAND,8)
    optic(m,'Beacon',0,(0,.635,.10),(0,.12,1),.072,.083)
    piece(m,'Light well',0,(0,.53,0),(0,.79,0),[(0,.082,.08),(.30,.135,.135),(.78,.126,.126),(1,.075,.075)],CORE,LIGHT,8)
    piece(m,'Bell canopy',0,(0,.765,0),(0,.92,0),[(0,.249,.249),(.22,.26,.26),(.85,.116,.116),(1,.068,.068)],ARM,BAND,8)
    for i in range(3):
        t=i*2*math.pi/3+.26
        d=(math.cos(t),0,math.sin(t)); base=add((0,.79,0),scale(d,.185))
        j=m.joint('Vane'+str(i),base)
        elbow=add((0,.635,0),scale(d,.327)); toe=add((0,.435,0),scale(d,.205))
        bar(m,'Flying buttress'+str(i),j,base,elbow,.05,.034,EDGE)
        bar(m,'Bell vane'+str(i),j,elbow,toe,.055,.036,ARM,tip=.25)
    return m


def walker(m, h, feet, hipscale, lengths):
    """Same two-link solve and outward pole as the shared planted-foot controller."""
    L,S=lengths
    for i,(x,z) in enumerate(feet):
        rest=(x,0,z); hip=(x*hipscale[0],h,z*hipscale[1])
        axis=unit(sub(rest,hip)); reach=math.dist(rest,hip)
        along=(L*L-S*S+reach*reach)/(2*reach)
        bend=unit(cross(cross(axis,(x,.48,z*.35)),axis))
        knee=add(add(hip,scale(axis,along)),scale(bend,math.sqrt(max(0,L*L-along*along))))
        u=m.joint('Upper'+str(i),hip); l=m.joint('Lower'+str(i),knee)
        bar(m,'Shoulder spar'+str(i),u,hip,knee,.062,.047,ARM)
        pin(m,'Knuckle'+str(i),l,knee,(1,0,0),.052,.085,BAND)
        # Exact terminal ring is above the floor; close it with the point at the floor.
        axis=unit(sub(rest,knee)); side=unit(cross((0,1,0),axis))
        rings=[section(.041,.045,0,sides=6),section(.054,.048,.22*S,sides=6),
               section(.023,.018,.82*S,sides=6)]
        loft(m,'Sabaton'+str(i),rings,transform(knee,side,unit(cross(axis,side)),axis),
             [rigid(l)]*3,EDGE,(DARK,FOOT),tip=(rest,rigid(l)))


def clamp():
    m=EnemyMesh('Clamp','Body',(0,.28,0))
    piece(m,'Foundry shell',0,(0,.29,-.32),(0,.29,.225),[(0,.13,.06),(.26,.26,.12),(.72,.295,.13),(1,.225,.08)],ARM,EDGE,8)
    bar(m,'Top crossbar',0,(-.23,.385,-.02),(.23,.385,-.02),.047,.048,BAND)
    optic(m,'Range slit',0,(0,.322,.216),(0,.15,1),.11,.031)
    walker(m,.28,[(-.49,.18),(.49,-.18),(.49,.18),(-.49,-.18)],(.43,.69),(.243,.375))
    for s,k in [(-1,'L'),(1,'R')]:
        pivot=(s*.234,.287,.106); j=m.joint('Jaw'+k,pivot)
        wrist=(s*.449,.264,.291)
        bar(m,'Yoke'+k,j,pivot,wrist,.080,.067,EDGE)
        pin(m,'Jaw spindle'+k,j,wrist,(0,1,0),.060,.095,BAND)
        bar(m,'Hook'+k,j,wrist,(s*.4,.26,.475),.079,.062,ARM)
        bar(m,'Hook tip'+k,j,(s*.4,.26,.475),(s*.232,.253,.509),.047,.039,EDGE,tip=.13)
        bar(m,'Inner tine'+k,j,wrist,(s*.295,.26,.375),.039,.042,BAND,tip=.23)
    return m


def prism():
    m=EnemyMesh('Prism','Body',(0,0,0))
    for i in range(3):
        t=(2*math.pi*i/3)+math.pi/2
        d=(math.cos(t),0,math.sin(t)); foot=add((0,.032,0),scale(d,.33))
        bar(m,'Tripod'+str(i),0,add((0,.31,0),scale(d,.094)),foot,.056,.046,DARK)
        piece(m,'Foot pad'+str(i),0,add(foot,(0,-.032,0)),add(foot,(0,.041,0)),[(0,.061,.061),(1,.048,.048)],FOOT,BAND,6)
    bar(m,'Mast',0,(0,.055,0),(0,.927,0),.092,.092,DARK,tip=.64,sides=8)
    for i,y in enumerate([.32,.56,.81]):
        bar(m,'Standoff'+str(i),0,(0,y,0),(0,y+.045,0),.12,.12,EDGE,tip=.95)
    j=m.joint('Turret',(0,.86,0))
    piece(m,'Prismatic crown',j,(0,.84,0),(0,1.29,0),[(0,.077,.077),(.39,.221,.196),(.69,.192,.172),(1,.032,.032)],ARM,EDGE,6)
    optic(m,'Survey lens',j,(0,1.045,.171),(0,.18,1),.106,.084)
    for s,k in [(-1,'L'),(1,'R')]:
        root=(s*.14,1.055,.019)
        b=child(m,j,'Blade'+k,root)
        bar(m,'Refractor'+k,b,root,(s*.256,1.265,-.066),.064,.043,CORE,tip=.20,cap=LIGHT)
    return m


def burrower():
    m=EnemyMesh('Burrower','Body',(0,.16,.18))
    # Each overlapping shell inherits the previous joint's rotation.
    previous=0
    bar(m,'Head wedge',0,(0,.161,.13),(0,.161,.522),.18,.117,ARM,tip=.41)
    optic(m,'Nostril',0,(0,.22,.426),(0,.56,1),.065,.031)
    for s in (-1,1):
        bar(m,'Cutter'+str(s),0,(s*.112,.13,.35),(s*.072,.11,.603),.038,.037,EDGE,tip=.13)
    for i,(z,w,h) in enumerate(((.18,.182,.123),(-.046,.151,.105),(-.268,.113,.087),(-.447,.066,.059))):
        j=child(m,previous,'Link'+str(i),(0,.16,z)); previous=j
        length=(.27,.262,.227,.162)[i]
        piece(m,'Dorsal lamella'+str(i),j,(0,.16,z-length),(0,.16,z+.035),
              [(0,.46*w,.45*h),(.35,w,h),(.8,w*.96,h*.90),(1,w*.68,h*.55)],ARM,EDGE,8)
        for s in (-1,1):
            bar(m,'Paddle'+str(i)+str(s),j,(s*w*.61,.136,z-.08),(s*w*1.32,.046,z-.145),.032,.024,DARK,tip=.55)
        bar(m,'Ventral runner'+str(i),j,(0,.027,z-.025),(0,.027,z-length+.03),w*.60,.027,FOOT,tip=.7,sides=4)
    return m


def harrier():
    m=EnemyMesh('Harrier','Body',(0,.88,0))
    bar(m,'Spine',0,(0,.885,-.382),(0,.885,.318),.105,.085,DARK,tip=.54,sides=8)
    bar(m,'Beak',0,(0,.895,.151),(0,.85,.53),.086,.072,EDGE,tip=.12)
    optic(m,'Cockpit',0,(0,.956,.131),(0,.8,.55),.059,.089)
    for s,k in [(-1,'L'),(1,'R')]:
        j=m.joint('Wing'+k,(s*.061,.9,.09))
        plate(m,'Scythe'+k,j,[(s*.066,.922,.238),(s*.336,.968,.190),(s*.655,.99,-.12),
                                 (s*.59,.985,-.245),(s*.355,.946,-.105),(s*.102,.912,-.235)],.068,ARM)
        plate(m,'Wingtip'+k,j,[(s*.348,.97,.18),(s*.637,.992,-.13),(s*.522,.99,-.126)],.018,BAND)
        v=m.joint('Rudder'+k,(s*.047,.897,-.24))
        plate(m,'Tail feather'+k,v,[(s*.04,.915,-.20),(s*.218,.986,-.366),(s*.141,1.018,-.489),(s*.044,.91,-.382)],.026,EDGE)
    return m


def regent():
    m=EnemyMesh('Regent','Body',(0,.59,0))
    piece(m,'Mantle',0,(0,.61,-.374),(0,.61,.296),[(0,.12,.085),(.27,.317,.141),(.69,.265,.182),(1,.149,.106)],ARM,BAND,8)
    feet=[(-.52,.255),(.52,-.255),(.52,.255),(-.52,-.255),(-.628,0),(.628,0)]
    walker(m,.59,feet,(.43,.67),(.39,.56))
    j=m.joint('Crown',(0,.705,.032))
    bar(m,'Neck',j,(0,.69,.01),(0,.997,.071),.097,.12,EDGE)
    piece(m,'Diadem',j,(0,.91,.025),(0,1.235,.025),[(0,.105,.10),(.25,.189,.154),(.57,.154,.118),(1,.049,.036)],CORE,LIGHT,6)
    optic(m,'Command eye',j,(0,1.022,.19),(0,.28,1),.111,.055)
    for s,k in [(-1,'L'),(1,'R')]:
        b=m.joint('Banner'+k,(s*.186,.689,-.082))
        plate(m,'Mantle sail'+k,b,[(s*.16,.67,.092),(s*.31,1.01,-.032),(s*.431,1.254,-.282),
                                     (s*.375,.87,-.392),(s*.208,.689,-.29)],.040,ARM)
        bar(m,'Gold crest'+k,b,(s*.297,.981,-.07),(s*.433,1.252,-.281),.029,.026,BAND,tip=.23)
    return m

MODELS=(lantern,clamp,prism,burrower,harrier,regent)
