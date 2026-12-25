"""Original campaign arthropods. Metres in a one-cell reference frame, +Z forward.
Enlarged roles are uniformly scaled only with their corresponding grid footprint.
"""
from dataclasses import dataclass
import math
from enemy_mesh import EnemyMesh, add, sub, dot, cross, unit, scale, transform, rigid, loft, average

CARAPACE, CHITIN, BELLY, EYE, WING, SPINE, SAC, TIP = range(8)


@dataclass(frozen=True)
class Stance:
    origin: tuple
    # In diagonal pairs, so each side retains contacts throughout a swing.
    feet: tuple
    hip: tuple
    lengths: tuple
    speed: float
    lift: float
    drop: float
    cells: int


def quadruped(front,rear):
    # Diagonal pairs alternate. A separate set of mandibles is never a foot.
    return ((-front[0],front[1]),rear,front,(-rear[0],rear[1]))


STANCES={
    'Clamp':Stance((0,.365,-.035),quadruped((.485,.355),(.43,-.425)),(.40,.41),(.326,.455),.10,.104,.14,2),
    'Prism':Stance((0,.405,.055),quadruped((.40,.37),(.38,-.37)),(.28,.28),(.285,.475),.15,.077,.14,1),
    'Burrower':Stance((0,.235,-.075),quadruped((.485,.285),(.45,-.40)),(.50,.40),(.259,.337),.083,.076,.08,2),
    'Regent':Stance((0,.45,-.025),quadruped((.485,.36),(.44,-.42)),(.38,.44),(.326,.51),.135,.112,.164,3),
    'Crawler':Stance((0,.252,-.015),quadruped((.34,.235),(.25,-.255)),(.37,.43),(.213,.308),.083,.062,.105,1)}


def child(m,parent,name,p):
    m.joints.append((m.joints[parent][0]+'/'+name,p))
    return len(m.joints)-1


def ring(w,h,z,n,y=0):
    # The unwrap seam runs under the belly; the central vertical atlas band is dorsal.
    return [(math.sin(2*math.pi*i/n)*w,y-math.cos(2*math.pi*i/n)*h,z) for i in range(n)]


def lobe(m,name,j,a,b,profiles,finish=CARAPACE,n=8,cap=None):
    """Elliptical, off-axis cross sections; independent chitin between real sockets."""
    dv=sub(b,a); length=math.dist(a,b);z=unit(dv)
    x=unit(cross((0,1,0),z)) if abs(z[1])<.98 else (1,0,0)
    y=unit(cross(z,x));x=unit(cross(y,z));rs=[ring(t[1],t[2],t[0]*length,n,t[3] if len(t)>3 else 0) for t in profiles]
    loft(m,name,rs,transform(a,x,y,z),[rigid(j)]*len(rs),finish,(BELLY,finish if cap is None else cap))
    m.charts[-3].smooth=True


def spindle(m,name,j,a,b,w,h,finish=CHITIN,n=6):
    lobe(m,name,j,a,b,[(0,w*.70,h*.65),(.30,w,h),(.70,w*.8,h*.84),(1,w*.24,h*.28)],finish,n)


def thorn(m,name,j,a,b,w,surface=SPINE):
    axis=unit(sub(b,a));side=unit(cross((0,1,0),axis)) if abs(axis[1])<.98 else (1,0,0)
    perp=unit(cross(axis,side));side=unit(cross(perp,axis))
    rings=[ring(w*.64,w*.54,0,5),ring(w,w*.66,.23*math.dist(a,b),5)]
    loft(m,name,rings,transform(a,side,perp,axis),[rigid(j)]*2,surface,(BELLY,surface),tip=(b,rigid(j)))
    m.charts[-3].smooth=True


def orb(m,name,j,at,wx,hy,depth,finish=EYE):
    x,y,z=at
    if wx<.075: # Small ocelli and knuckles: do not spend hero-shell geometry on a few pixels.
        shape=[(0,.37*wx,.37*hy),(.53,wx,hy),(1,.31*wx,.27*hy)];n=6
    else:
        shape=[(0,.40*wx,.40*hy),(.23,.88*wx,.91*hy),(.55,wx,hy),(.83,.78*wx,.72*hy),(1,.31*wx,.27*hy)];n=8
    lobe(m,name,j,(x,y,z-depth),(x,y,z+depth),shape,finish,n,finish)


def eyes(m,j,x,y,z,r,small=True):
    for sign,side in ((-1,'L'),(1,'R')):
        orb(m,'Large ocellus '+side,j,(sign*x,y,z),r,r*.83,r*.65,EYE)
        if small: orb(m,'Small ocellus '+side,j,(sign*(x+r*1.35),y+r*.12,z-r*.45),r*.45,r*.46,r*.38,EYE)


def plate(m,name,j,outline,peak,finish=WING,under=BELLY):
    mid=average(outline);uv=[(p[0],p[2]) for p in outline]
    for label,offset,material in ((' dorsal',peak,finish),(' ventral',-peak*.32,under)):
        chart=m.chart(name+label,material)
        for i,p in enumerate(outline):
            k=(i+1)%len(outline)
            chart.extend([p,outline[k],add(mid,(0,offset,0))],[rigid(j)]*3,[uv[i],uv[k],average(uv)],mid)


def blade_lobe(m,name,j,a,b,profiles,finish=CARAPACE):
    # Broad ventral plates, clipped shoulders, and a raised dorsal keel. Hard
    # chamfers make the exoskeleton read as armour at the top-down game lens.
    dv=sub(b,a); length=math.dist(a,b);z=unit(dv)
    x=unit(cross((0,1,0),z)) if abs(z[1])<.98 else (1,0,0)
    y=unit(cross(z,x));x=unit(cross(y,z));rings=[]
    section=((0,-.68),(.62,-.52),(1,0),(.72,.53),(.20,1),(-.20,1),(-.72,.53),(-1,0),(-.62,-.52))
    for f,w,h,*off in profiles:
        rings.append([(w*u,h*v+(off[0] if off else 0),f*length) for u,v in section])
    loft(m,name,rings,transform(a,x,y,z),[rigid(j)]*len(rings),finish,(BELLY,finish))
    # The geometry preserves sharp tapered sections. Averaging belt normals
    # shares vertices across adjoining panels and avoids triangle-split skin data.
    m.charts[-3].smooth=True


def anchored_legs(m,style):
    spec=STANCES[m.name];h=spec.origin
    thick={'clamp':.053,'prism':.032,'spade':.041,'brood':.062,'crawler':.034}[style]
    upper_len,lower_len=spec.lengths
    for i,(x,z) in enumerate(spec.feet):
        foot=(x,0,z);hip=add(h,(x*spec.hip[0],0,z*spec.hip[1]))
        axis=unit(sub(foot,hip));reach=math.dist(foot,hip)
        along=(upper_len**2-lower_len**2+reach**2)/(2*reach)
        bend=unit(cross(cross(axis,(x,.48,z*.35)),axis))
        knee=add(add(hip,scale(axis,along)),scale(bend,math.sqrt(upper_len**2-along**2)))
        # Actual body-side attachment: sockets reach from the abdomen/thorax
        # through the rotating femur's pivot, with positive overlap at both ends.
        base=(hip[0]*.37,hip[1]-.013,hip[2]);axis2=unit(sub(hip,base))
        distal=add(hip,scale(axis2,thick*.47))
        spindle(m,'Integrated coxa '+str(i),0,base,distal,thick*1.21,thick*.91,CHITIN)
        u=m.joint('Upper'+str(i),hip);l=m.joint('Lower'+str(i),knee)
        # One purposeful upper and lower chitin plate per leg, high joint and
        # tapered hooked foot. No extra appendage can be mistaken for a leg.
        blade_lobe(m,'Femur '+str(i),u,hip,knee,[(0,thick*.63,thick*.72),(.33,thick*1.52,thick*1.28),
             (.74,thick*.92,thick*.84),(1,thick*.50,thick*.54)],CHITIN)
        orb(m,'Patella '+str(i),l,knee,thick*.76,thick*.74,thick*.75,SPINE)
        d=unit(sub(foot,knee));side=unit(cross((0,1,0),d));perp=unit(cross(d,side))
        rings=[ring(thick*.62,thick*.76,0,5),ring(thick*.81,thick*.79,.28*lower_len,5),
               ring(thick*.47,thick*.41,.68*lower_len,5,-thick*.61),ring(thick*.27,thick*.23,.87*lower_len,5,-thick*.39)]
        loft(m,'Tibia '+str(i),rings,transform(knee,side,perp,d),[rigid(l)]*4,CHITIN,(BELLY,TIP),tip=(foot,rigid(l)))
        m.charts[-3].smooth=True
        if style in ('brood','clamp'):
            # Directional chitin ridge grows out of the knee, not another leg.
            a=add(knee,scale(sub(hip,knee),.17))
            thorn(m,'Patellar ridge '+str(i),u,a,add(a,(math.copysign(.041,x),.086,-.035)),thick*.58,SPINE)


def jaw_blade(m,name,j,a,b,c,r):
    # Two short articulated jaw sections ending in a pointed cutting edge.
    blade_lobe(m,name+' basal cuticle',j,a,b,[(0,r*.60,r*.48),(.47,r,r*.75),(1,r*.69,r*.55)],CHITIN)
    thorn(m,name+' inner cutting edge',j,b,c,r*.82,TIP)


def feeler(m,name,j,a,b,c,r=.012):
    thorn(m,name+' stalk',j,a,b,r,CHITIN);thorn(m,name+' filament',j,b,c,r*.58,TIP)


def lantern():
    m=EnemyMesh('Lantern','Body',(0,.72,.01))
    lobe(m,'Photophore',0,(0,.636,-.299),(0,.71,-.028),
         [(0,.027,.02),(.26,.093,.076),(.51,.103,.096),(.78,.089,.073),(1,.048,.045)],SAC,10)
    orb(m,'Thorax',0,(0,.738,.06),.094,.079,.114,CARAPACE)
    orb(m,'Head',0,(0,.743,.184),.061,.060,.068,BELLY)
    eyes(m,0,.048,.76,.211,.028,False)
    for s,k in ((-1,'L'),(1,'R')):
        feeler(m,'Antenna'+k,0,(s*.025,.783,.209),(s*.047,.84,.27),(s*.094,.827,.301))
        j=m.joint('Wing'+k,(s*.063,.758,.082))
        plate(m,'Translucent hindwing '+k,j,[(s*.06,.762,.11),(s*.158,.785,.161),(s*.293,.775,.074),
              (s*.332,.763,-.02),(s*.284,.76,-.105),(s*.092,.748,-.08)],.019,WING,WING)
        c=m.joint('Cover'+k,(s*.053,.78,.062))
        plate(m,'Elytron '+k,c,[(s*.032,.79,.096),(s*.089,.803,.067),(s*.135,.792,-.075),
              (s*.118,.762,-.203),(s*.071,.733,-.274),(s*.038,.748,-.201)],.021,CARAPACE)
        for n in range(2):
            a=(s*.054,.696,.118-.047*n);b=(s*(.074+.014*n),.627,.11-.075*n)
            feeler(m,'Tucked tarsus'+k+str(n),0,a,b,(b[0]+s*.03,.608,b[2]-.033),.009)
    return m


def biting_palp(m,name,j,a,b,c,r):
    spindle(m,name+' coxa',j,a,b,r,r*.79,CHITIN)
    spindle(m,name+' hooked fang',j,b,c,r*.64,r*.54,TIP)


def clamp():
    # A heavily armed close-quarters chitin crawler. Raised body, four strong
    # legs, narrow posterior carapace, broad head and two hooked jaws.
    m=EnemyMesh('Clamp','Body',STANCES['Clamp'].origin);anchored_legs(m,'clamp')
    blade_lobe(m,'Angular rear carapace',0,(0,.377,-.355),(0,.375,.05),
        [(0,.057,.061),(.19,.132,.107),(.50,.169,.155),(.74,.183,.16),(1,.067,.071)],CARAPACE)
    blade_lobe(m,'Wedge thorax',0,(0,.354,-.095),(0,.39,.245),
        [(0,.075,.085),(.36,.149,.129),(.72,.175,.128),(1,.080,.069)],CHITIN)
    blade_lobe(m,'Shovel-like face',0,(0,.386,.158),(0,.37,.352),
        [(0,.075,.062),(.40,.137,.080),(1,.091,.029)],CARAPACE)
    eyes(m,0,.066,.427,.309,.032,False)
    for sign,k in ((-1,'L'),(1,'R')):
        a=(sign*.083,.356,.285);b=(sign*.27,.365,.382);c=(sign*.085,.326,.56)
        j=m.joint('Jaw'+k,a);jaw_blade(m,'Massive hooking jaw '+k,j,a,b,c,.069)
        thorn(m,'Cheek flare '+k,0,(sign*.094,.396,.247),(sign*.205,.461,.275),.038,SPINE)
    return m


def prism():
    # Long-legged, narrow, upright ranged bug. Its optical organ projects above
    # scenery while the two front appendages stay distinctly non-load-bearing.
    m=EnemyMesh('Prism','Body',STANCES['Prism'].origin);anchored_legs(m,'prism')
    blade_lobe(m,'Wasp-like thoracic keel',0,(0,.43,-.24),(0,.455,.238),
        [(0,.041,.045),(.21,.105,.083),(.56,.115,.132),(1,.052,.059)],CHITIN)
    root=(0,.465,-.025);j=m.joint('Turret',root)
    blade_lobe(m,'Blade-shaped optical carapace',j,root,(0,1.016,-.182),
         [(0,.042,.044),(.29,.089,.092),(.53,.140,.148),(.76,.111,.111),(1,.015,.022)],CARAPACE)
    focus=(0,.776,-.011); iris=child(m,j,'Iris',focus)
    orb(m,'Iridescent folium',iris,focus,.088,.145,.041,SAC)
    eyes(m,0,.045,.505,.218,.028,False)
    for sign,k in ((-1,'L'),(1,'R')):
        a=(sign*.090,.728,-.08);b=(sign*.188,.981,-.143)
        c=child(m,j,'Blade'+k,a);thorn(m,'Refracting hood '+k,c,a,b,.056,SPINE)
        jaw_blade(m,'Downturned oral plate '+k,0,(sign*.062,.424,.204),
            (sign*.121,.408,.285),(sign*.049,.39,.388),.028)
    return m


def burrower():
    # Ground ambusher with a low aerodynamic shell, four sturdy legs and two
    # genuinely large serrated shovel claws. No feeler legs or larval segments.
    m=EnemyMesh('Burrower','Body',STANCES['Burrower'].origin);anchored_legs(m,'spade')
    blade_lobe(m,'Flat tunnelling cuirass',0,(0,.230,-.388),(0,.225,.113),
         [(0,.031,.034),(.25,.137,.101),(.55,.187,.117),(.80,.147,.089),(1,.081,.052)],CARAPACE)
    blade_lobe(m,'Spade head shield',0,(0,.252,-.015),(0,.22,.33),
         [(0,.089,.044),(.40,.187,.100),(.74,.201,.079),(1,.132,.026)],CARAPACE)
    eyes(m,0,.066,.275,.293,.029,False)
    for sign,k in ((-1,'L'),(1,'R')):
        a=(sign*.106,.226,.199);b=(sign*.238,.261,.329);tip=(sign*.255,.185,.506)
        j=m.joint('Palp'+k,a)
        blade_lobe(m,'Excavator arm '+k,j,a,b,[(0,.044,.035),(.34,.078,.054),(1,.042,.033)],CHITIN)
        t=child(m,j,'Spade'+k,b)
        blade_lobe(m,'Broad serrated claw '+k,t,b,tip,
            [(0,.051,.035),(.43,.089,.043),(.78,.069,.028),(1,.016,.018)],SPINE)
        for i,knot in enumerate((.27,.50,.70)):
            p=add(b,scale(sub(tip,b),knot));p=add(p,(-sign*.05,0,0))
            thorn(m,'Cutting tooth '+k+str(i),t,p,add(p,(-sign*.052,.014,.042)),.017,TIP)
    return m


def harrier():
    m=EnemyMesh('Harrier','Body',(0,.88,.015))
    orb(m,'Wing muscle',0,(0,.901,.047),.093,.109,.131,CARAPACE)
    orb(m,'Compound head',0,(0,.912,.211),.109,.087,.078,BELLY)
    for s,k in ((-1,'L'),(1,'R')):
        orb(m,'Compound eye '+k,0,(s*.082,.937,.232),.046,.058,.042,EYE)
        feeler(m,'Horn '+k,0,(s*.033,.974,.247),(s*.066,1.029,.296),(s*.035,1.032,.347),.012)
    root=(0,.873,-.071);j=m.joint('Gaster',root)
    spindle(m,'Wasp waist',j,root,(0,.851,-.185),.037,.028,BELLY)
    lobe(m,'Curved striped gaster',j,(0,.86,-.136),(0,.763,-.431),
         [(0,.04,.031),(.27,.088,.065,.022),(.51,.093,.081,.017),(.75,.064,.067),(1,.018,.02,-.029)],SPINE,8)
    thorn(m,'Sting',j,(0,.742,-.405),(0,.69,-.478),.017,TIP)
    for s,k in ((-1,'L'),(1,'R')):
        for p,dy in (('Wing',0),('Hind',-.028)):
            a=(s*.065,.956+dy,.085+dy);w=m.joint(p+k,a)
            if p=='Wing':
                course=[(.059,.952,.129),(.282,.986,.222),(.535,.975,.149),(.648,.962,.026),(.536,.950,-.025),(.241,.944,.018),(.064,.938,.075)]
            else:course=[(.062,.932,.066),(.223,.94,.037),(.384,.928,-.082),(.367,.904,-.156),(.224,.905,-.115),(.066,.917,-.035)]
            plate(m,p+' membrane '+k,w,[(s*x,y,z) for x,y,z in course],.023,WING,WING)
        for i in range(2):
            a=(s*.053,.83,.116-i*.059);b=(s*(.092+.015*i),.745,.13-i*.095)
            feeler(m,'Hanging leg '+k+str(i),0,a,b,(b[0]+s*.028,.699,b[2]-.042),.012)
        biting_palp(m,'Hornet mandible '+k,0,(s*.051,.864,.254),(s*.059,.84,.29),(s*.019,.828,.318),.018)
    return m


def regent():
    # A massive four-legged command arthropod. Crown, armour and the broad
    # armored jaw shield make it distinct from the lean melee pursuers.
    m=EnemyMesh('Regent','Body',STANCES['Regent'].origin);anchored_legs(m,'brood')
    blade_lobe(m,'Command thorax',0,(0,.455,-.135),(0,.45,.26),
         [(0,.094,.084),(.38,.179,.137),(.67,.197,.133),(1,.110,.056)],CARAPACE)
    root=(0,.445,-.028);j=m.joint('Brood',root)
    blade_lobe(m,'Crowned abdomen',j,(0,.492,-.47),(0,.47,-.025),
         [(0,.052,.061),(.22,.169,.149,.021),(.48,.219,.208,.045),(.72,.195,.162,.04),(.91,.101,.078),(1,.041,.041)],CARAPACE)
    blade_lobe(m,'Predatory armored face',0,(0,.458,.179),(0,.423,.361),
         [(0,.097,.069),(.5,.164,.091),(1,.102,.035)],CHITIN)
    for sign,k in ((-1,'L'),(1,'R')):
        for n,(x,y,z,r) in enumerate(((.110,.637,-.180,.060),(.145,.659,-.258,.068),(.103,.66,-.345,.052))):
            orb(m,'Exposed brood node '+k+str(n),j,(sign*x,y,z),r,r*1.05,r*.87,SAC)
        thorn(m,'Anterior abdominal spine '+k,j,(sign*.176,.555,-.214),(sign*.369,.685,-.136),.062,SPINE)
        thorn(m,'Posterior abdominal spine '+k,j,(sign*.142,.557,-.337),(sign*.291,.77,-.44),.065,SPINE)
        a=(sign*.110,.414,.310);g=m.joint('Fang'+k,a)
        jaw_blade(m,'Heavy opening mouth plate '+k,g,a,(sign*.248,.425,.416),(sign*.085,.384,.558),.076)
    eyes(m,0,.073,.505,.328,.041,True)
    orb(m,'Oral sac',0,(0,.407,.379),.058,.044,.038,SAC)
    return m


def crawler():
    # Teaching enemy: compact, fast, and recognisably melee-only. Long narrow
    # abdomen, raised diamond-shaped thorax, four short springy legs and a
    # pair of scythes (never floor contacts). Unlike the broad Clamp this one
    # has a blade-like longitudinal silhouette rather than a round carapace.
    m=EnemyMesh('Crawler','Body',STANCES['Crawler'].origin);anchored_legs(m,'crawler')
    blade_lobe(m,'Lance rear shell',0,(0,.268,-.371),(0,.255,.042),
       [(0,.014,.017),(.24,.062,.060),(.53,.095,.105),(.76,.106,.133),(1,.067,.055)],CARAPACE)
    blade_lobe(m,'Raised diamond thorax',0,(0,.254,-.066),(0,.293,.177),
       [(0,.057,.046),(.36,.103,.119),(.72,.084,.085),(1,.047,.044)],CHITIN)
    blade_lobe(m,'Small shield face',0,(0,.290,.130),(0,.278,.270),
       [(0,.047,.040),(.42,.083,.051),(1,.055,.022)],CARAPACE)
    thorn(m,'Dorsal swept keel',0,(0,.335,-.069),(0,.425,-.257),.040,SPINE)
    eyes(m,0,.039,.316,.242,.023,False)
    for sign,k in ((-1,'L'),(1,'R')):
        a=(sign*.063,.268,.192);b=(sign*.169,.346,.300);c=(sign*.042,.305,.455)
        j=m.joint('Jaw'+k,a)
        blade_lobe(m,'Raised scythe arm '+k,j,a,b,[(0,.033,.030),(.40,.049,.043),(1,.041,.032)],CHITIN)
        thorn(m,'Bright hooked scythe '+k,j,b,c,.047,SPINE)
    return m


MODELS=(lantern,clamp,prism,burrower,harrier,regent,crawler)
