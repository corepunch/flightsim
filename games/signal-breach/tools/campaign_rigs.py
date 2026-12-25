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


def paired(front,outer,back,mid=None):
    a,b,c=front,outer,back
    if mid is None: return ((-a[0],a[1]),(c[0],c[1]),(a[0],a[1]),(-c[0],c[1]),(-b[0],b[1]),b)
    d=mid
    return ((-a[0],a[1]),c,(a[0],a[1]),(-c[0],c[1]),(-b[0],b[1]),d,b,(-d[0],d[1]))


STANCES={
    'Clamp':Stance((0,.24,.065),paired((.38,.38),(.545,.16),(.41,-.36),(.55,-.13)),(.37,.45),(.255,.39),.11,.064,.073,2),
    'Prism':Stance((0,.405,.055),paired((.33,.43),(.49,.20),(.36,-.39),(.52,-.13)),(.28,.28),(.30,.505),.13,.061,.14,1),
    'Burrower':Stance((0,.166,.026),paired((.32,.19),(.498,-.06),(.36,-.34)),(.45,.44),(.241,.319),.09,.043,.039,2),
    'Regent':Stance((0,.42,.074),paired((.38,.39),(.53,.19),(.412,-.40),(.536,-.157)),(.35,.39),(.326,.487),.14,.085,.164,3)}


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


def anchored_legs(m,style):
    spec=STANCES[m.name];h=spec.origin
    thick={'trapdoor':.039,'weaver':.022,'whip':.030,'brood':.051}[style]
    upper_len,lower_len=spec.lengths
    for i,(x,z) in enumerate(spec.feet):
        foot=(x,0,z);hip=add(h,(x*spec.hip[0],0,z*spec.hip[1]))
        axis=unit(sub(foot,hip));reach=math.dist(foot,hip)
        along=(upper_len**2-lower_len**2+reach**2)/(2*reach)
        bend=unit(cross(cross(axis,(x,.48,z*.35)),axis))
        knee=add(add(hip,scale(axis,along)),scale(bend,math.sqrt(upper_len**2-along**2)))
        u=m.joint('Upper'+str(i),hip);l=m.joint('Lower'+str(i),knee)
        # A swollen proximal femur, raised patella and an angular tapered tibia/tarsus.
        lobe(m,'Femur '+str(i),u,hip,knee,[(0,thick*.63,thick*.70),(.26,thick*1.39,thick*1.27),
             (.62,thick*1.12,thick*.96),(1,thick*.59,thick*.63)],CHITIN,6)
        orb(m,'Patella '+str(i),l,knee,thick*.80,thick*.72,thick*.80,SPINE)
        d=unit(sub(foot,knee));side=unit(cross((0,1,0),d));perp=unit(cross(d,side))
        # Bow the tibia medially, then hook it out to the actual sole point.
        rings=[ring(thick*.62,thick*.76,0,5),ring(thick*.79,thick*.73,.20*lower_len,5),
               ring(thick*.44,thick*.47,.66*lower_len,5,-thick*.68),ring(thick*.27,thick*.23,.87*lower_len,5,-thick*.39)]
        loft(m,'Tibia '+str(i),rings,transform(knee,side,perp,d),[rigid(l)]*4,CHITIN,(BELLY,TIP),tip=(foot,rigid(l)))
        m.charts[-3].smooth=True
        if style in ('brood','trapdoor'):
            # Directional setae along the big species' legs, readable at a normal tactics lens.
            anchor=add(knee,scale(sub(hip,knee),.32))
            thorn(m,'Seta '+str(i),u,anchor,add(anchor,(math.copysign(.045,x),.054,-.032)),thick*.37,TIP)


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
        for n in range(3):
            a=(s*.054,.696,.118-.047*n);b=(s*(.074+.014*n),.627,.11-.075*n)
            feeler(m,'Tucked tarsus'+k+str(n),0,a,b,(b[0]+s*.03,.608,b[2]-.033),.009)
    return m


def biting_palp(m,name,j,a,b,c,r):
    spindle(m,name+' coxa',j,a,b,r,r*.79,CHITIN)
    spindle(m,name+' hooked fang',j,b,c,r*.64,r*.54,TIP)


def clamp():
    m=EnemyMesh('Clamp','Body',STANCES['Clamp'].origin);anchored_legs(m,'trapdoor')
    lobe(m,'Opisthosoma',0,(0,.249,-.353),(0,.258,.017),
         [(0,.072,.077),(.20,.167,.129),(.49,.194,.151),(.79,.156,.118),(1,.079,.069)],CARAPACE,10)
    lobe(m,'Low prosoma',0,(0,.247,-.017),(0,.241,.294),
         [(0,.106,.065),(.29,.159,.117),(.69,.146,.094),(1,.090,.061)],CARAPACE,10)
    eyes(m,0,.044,.304,.265,.028)
    for s,k in ((-1,'L'),(1,'R')):
        a=(s*.092,.225,.224);b=(s*.143,.194,.367);c=(s*.083,.127,.416)
        j=m.joint('Jaw'+k,a);biting_palp(m,'Chelicera '+k,j,a,b,c,.047)
        p=(s*.144,.211,.158)
        biting_palp(m,'Palp '+k,0,p,(s*.227,.186,.265),(s*.203,.135,.323),.030)
    return m


def prism():
    m=EnemyMesh('Prism','Body',STANCES['Prism'].origin);anchored_legs(m,'weaver')
    orb(m,'Pearled prosoma',0,(0,.432,.111),.108,.109,.138,CHITIN)
    root=(0,.478,-.028);j=m.joint('Turret',root)
    lobe(m,'Tall prism abdomen',j,root,(0,1.016,-.182),
         [(0,.044,.046),(.19,.084,.085),(.49,.165,.161),(.70,.151,.137),(.92,.088,.081),(1,.033,.031)],CARAPACE,8)
    focus=(0,.776,-.011); iris=child(m,j,'Iris',focus)
    orb(m,'Iridescent folium',iris,focus,.086,.145,.041,SAC)
    eyes(m,0,.043,.471,.231,.028)
    for s,k in ((-1,'L'),(1,'R')):
        a=(s*.107,.747,-.106);b=(s*.209,.957,-.167)
        c=child(m,j,'Blade'+k,a)
        spindle(m,'Refracting abdominal spine '+k,c,a,b,.039,.037,SPINE)
        biting_palp(m,'Forepalp '+k,0,(s*.069,.405,.209),(s*.112,.381,.264),(s*.081,.343,.315),.022)
    return m


def burrower():
    # A tailless whip-scorpion. Three pairs of walking legs and one long, tactile
    # first pair; separate grasping pedipalps distinguish it from the eight-foot walkers.
    m=EnemyMesh('Burrower','Body',STANCES['Burrower'].origin);anchored_legs(m,'whip')
    lobe(m,'Flattened abdomen',0,(0,.138,-.378),(0,.159,-.014),
         [(0,.027,.036),(.18,.101,.063),(.50,.136,.075),(.77,.116,.061),(1,.063,.042)],CARAPACE,8)
    lobe(m,'Broad head shield',0,(0,.157,-.025),(0,.157,.215),
         [(0,.103,.043),(.32,.189,.078),(.73,.163,.072),(1,.108,.042)],CARAPACE,10)
    eyes(m,0,.043,.212,.195,.026)
    for s,k in ((-1,'L'),(1,'R')):
        a=(s*.128,.173,.088);b=(s*.358,.140,.264);tip=(s*.233,.109,.458)
        j=m.joint('Palp'+k,a);spindle(m,'Raptorial femur '+k,j,a,b,.057,.044,CHITIN)
        spindle(m,'Grasping tibia '+k,j,b,tip,.037,.036,SPINE)
        for i,t in enumerate((.20,.43,.65)):
            c=add(b,scale(sub(tip,b),t));thorn(m,'Basket thorn '+k+str(i),j,c,add(c,(-s*(.056-.010*i),.006,.043)),.014,TIP)
        a=(s*.158,.152,.073);j=m.joint('Feeler'+k,a)
        feeler(m,'Antenniform leg '+k,j,a,(s*.398,.118,.123),(s*.575,.154,.247),.014)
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
        for i in range(3):
            a=(s*.053,.83,.116-i*.059);b=(s*(.092+.015*i),.745,.13-i*.095)
            feeler(m,'Hanging leg '+k+str(i),0,a,b,(b[0]+s*.028,.699,b[2]-.042),.012)
        biting_palp(m,'Hornet mandible '+k,0,(s*.051,.864,.254),(s*.059,.84,.29),(s*.019,.828,.318),.018)
    return m


def regent():
    m=EnemyMesh('Regent','Body',STANCES['Regent'].origin);anchored_legs(m,'brood')
    orb(m,'Cephalothorax',0,(0,.441,.139),.165,.134,.194,CARAPACE)
    root=(0,.439,.008);j=m.joint('Brood',root)
    lobe(m,'Brood abdomen',j,(0,.478,-.467),(0,.445,-.022),
         [(0,.069,.061),(.19,.176,.143,.044),(.46,.238,.197,.060),(.67,.218,.173,.045),(.91,.116,.119),(1,.061,.047)],CARAPACE,12)
    for s,k in ((-1,'L'),(1,'R')):
        # Brood capsules sit on the dorsal shell, not inside it. The two
        # swept lateral spines give the gaster a wide crown even in silhouette.
        for n,(x,y,z,r) in enumerate(((.123,.637,-.180,.060),(.161,.658,-.258,.068),(.112,.657,-.345,.052))):
            orb(m,'Pearled brood node '+k+str(n),j,(s*x,y,z),r,r*1.05,r*.87,SAC)
        thorn(m,'Anterior abdominal spine '+k,j,(s*.194,.553,-.214),(s*.445,.647,-.136),.062,SPINE)
        thorn(m,'Posterior abdominal spine '+k,j,(s*.146,.557,-.337),(s*.347,.745,-.473),.065,SPINE)
        a=(s*.103,.421,.281);g=m.joint('Fang'+k,a)
        biting_palp(m,'Fang '+k,g,a,(s*.127,.357,.376),(s*.055,.303,.421),.057)
        biting_palp(m,'Tactile palp '+k,0,(s*.142,.427,.21),(s*.24,.365,.282),(s*.203,.295,.355),.035)
    eyes(m,0,.053,.49,.307,.034)
    return m


MODELS=(lantern,clamp,prism,burrower,harrier,regent)
