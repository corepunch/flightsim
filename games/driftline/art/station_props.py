"""Original model kit in station metres, +Y up, +Z is the operator face.
Generated separately from the BSP, with smooth curved components and hard
bevel panels. All geometry is reusable in every station and the ship."""
from math import sin,cos,tau,pi
from pathlib import Path
import json
import subprocess,tempfile,os,hashlib
from station_service_bay import sill, louvres
from station_prop_mesh import Mesh,make_labels,make_screens,make_foundry_screen,make_details,make_body_charts,make_galley_charts,make_mess_charts,make_clinic_charts,make_shadows,make_tiles,model_catalog

I='PropIron';S='PropSteel';T='PropTeal';W='PropIvory';O='PropOchre';R='PropRed';B='PropRubber';H='PropHazard';V='PropVent';G='PropGlass';E='PropScreen';A='PropOrange';BL='PropBlue';GN='PropGreen';SI='PropSilver'
def box(m,p,c,s,b=0,t=1):m.box(p,c,s,b,t)
def bolt(m,x,y,z):m.tube(SI,(x,y-.025,z),(x,y+.016,z),.028,6,smooth=False)
def plate(m,label,x,y,z,w=.32,h=.14):m.panel('PropLabel',(x,y,z),w,h,label=label)
def chart(m,detail,x,y,z,w=.16,h=.16):m.panel('PropDetail',(x,y,z),w,h,detail=detail)
def lens(m,x,y,z,w=.10,h=.055,material='LightAmber'):box(m,material,(x,y,z),(w,h,.019),.008)
def face_screen(m,x,y,z,w=.45,h=.31,screen='NAV'):
    box(m,I,(x,y,z-.045),(w+.12,h+.12,.11),.04)
    box(m,B,(x,y,z+.016),(w+.045,h+.045,.035),.025)
    m.panel(E,(x,y,z+.036),w,h,screen=screen)
def trim_feet(m,w,d,y=.07):
    for x in (-w*.36,w*.36):
        for z in (-d*.35,d*.35):box(m,B,(x,y/2,z),(w*.18,y,d*.20),.025)
def keypad(m,x,y,z,w=.38):
    box(m,I,(x,y,z),(w,.045,.24),.03)
    for r in range(2):
        for j in range(5):box(m,W if j<4 else O,(x+(j-2)*w*.17,y+.033,z+(r-.5)*.084),(w*.13,.023,.062),.01)

def crate(m,paint=T):
    trim_feet(m,1.18,1.18)
    box(m,paint,(0,.51,0),(1.13,.91,1.13),.08)
    box(m,B,(0,.91,0),(1.16,.045,1.16),.055)
    box(m,S,(0,.994,0),(1.20,.12,1.20),.075)
    for x in (-.475,.475):
        for z in (-.55,.55):box(m,I,(x,.48,z),(.12,.77,.08),.018)
        bolt(m,x,1.064,.43)
        box(m,SI,(x*.83,.77,.589),(.11,.12,.038),.015)
    box(m,H,(0,.23,.573),(.62,.11,.022),.015)
    plate(m,'CARGO',0,.49,.59,.43,.18)
    box(m,B,(0,.66,.589),(.35,.07,.07),.01)
def freight_case(m):
    # A transport pallet with offset stack, separate load straps and latches.
    trim_feet(m,1.18,1.12);box(m,I,(0,.11,0),(1.18,.16,1.1),.065)
    for x,z,w,d,y,h,p in ((-.18,0,.68,.99,.19,.41,T),(.34,0,.42,.90,.19,.68,O),(-.18,-.06,.64,.80,.60,.37,W)):
        box(m,p,(x,y+h*.49,z),(w,h*.96,d),.055,.94)
        box(m,S,(x,y+h*.96,z),(w+.018,.068,d+.018),.055)
        box(m,B,(x,y+h*.79,z+d*.50),(.23,.05,.037),.014)
        for q in (-.29,.29):
            sx=x+w*q;box(m,I,(sx,y+h*.50,z+d*.50),(.057,h*.96,.035),.008)
            box(m,SI,(sx,y+h*.66,z+d*.52),(.095,.075,.035),.015)
        plate(m,'CARGO',x,y+h*.36,z+d*.51,min(.31,w*.62),.11)
def med_supply(m):
    trim_feet(m,1.12,.99)
    box(m,I,(0,.13,0),(1.10,.14,.95),.06)
    box(m,W,(0,.50,0),(1.06,.64,.92),.10,.92)
    box(m,GN,(0,.81,-.03),(1.02,.16,.91),.09,.92)
    box(m,B,(0,.73,.47),(.47,.055,.055),.02)
    for x in (-.36,.36):
        box(m,S,(x,.71,.476),(.11,.18,.036),.025)
    box(m,GN,(0,.32,.467),(.74,.13,.025),.02)
    plate(m,'MED',0,.52,.479,.48,.21)
def cockpit(m,kind='NAV',wide=1.38,h=1.43,p=T):
    d=.70
    trim_feet(m,wide,d)
    box(m,I,(0,.15,0),(wide*.86,.17,d*.81),.06)
    box(m,p,(0,.53,-.075),(wide*.74,.70,.50),.06,.90)
    box(m,V,(0,.50,.184),(wide*.48,.30,.05),.015)
    box(m,S,(0,.94,0),(wide,.14,d),.055)
    box(m,I,(0,1.025,-.03),(wide*.91,.06,d*.83),.045)
    supportH=max(.12,h-1.10)
    for x in (-wide*.15,wide*.29):
        box(m,p,(x,1.00+supportH/2,-.25),(wide*.14,supportH,.19),.035,.82)
    face_screen(m,-wide*.145,h-.20,-.195,wide*.46,.26,kind)
    face_screen(m,wide*.29,h-.26,-.188,wide*.24,.19,'AUX')
    keypad(m,-wide*.12,1.065,.125,wide*.53)
    for x in (wide*.33,wide*.42):
        m.tube(I,(x,1.077,.125),(x,1.19,.125),.026,8)
        m.tube(O,(x,1.19,.125),(x,1.245,.125),.051,8,tip=.040)
    plate(m,kind,0,.68,.197,wide*.49,.14)
    lens(m,wide*.37,.74,.202,.085,.045,'Light')
def console(m):cockpit(m,'PWR',.86,1.37)
def med_console(m):
    # Standing diagnostic cart: sealed drawer base, separate articulated
    # instrument neck and hooded display, not a reskinned flight desk.
    trim_feet(m,.84,.72);box(m,I,(0,.11,0),(.82,.14,.68),.07)
    box(m,W,(0,.55,-.03),(.74,.78,.62),.08,.94)
    for y in (.43,.65):
        box(m,GN,(0,y,.31),(.59,.18,.044),.035)
        box(m,B,(0,y+.045,.34),(.23,.042,.042),.012)
    box(m,S,(0,.98,0),(.84,.12,.72),.06)
    m.tube(I,(0,1.03,-.20),(0,1.18,-.20),.073,10)
    m.beam(S,(0,1.13,-.20),(.08,1.23,-.13),.08,.07)
    face_screen(m,.08,1.26,-.094,.55,.18,'MED')
    plate(m,'MED',0,.25,.344,.32,.13)
    for x in (-.23,.23):lens(m,x,1.035,.302,.10,.045,'Light')
def helm(m):cockpit(m,'NAV',1.96,1.53,BL)
def trade(m):cockpit(m,'CARGO',2.45,1.91,O)
def contracts(m):
    trim_feet(m,1.32,.68);box(m,I,(0,.11,0),(1.36,.18,.66),.09)
    for x in (-.45,.45):box(m,S,(x,.72,-.06),(.17,1.1,.19),.04)
    box(m,T,(0,1.4,-.062),(1.34,.89,.28),.08)
    face_screen(m,-.25,1.49,.12,.68,.53,'CONTRACT');face_screen(m,.40,1.49,.12,.36,.53,'CARGO')
    box(m,I,(0,.99,.10),(1.27,.13,.38),.045)
    for x in (-.35,0,.35):lens(m,x,1.075,.289,.20,.045,'Light')
    plate(m,'DATA',0,1.91,.083,.46,.12)
def airlock(m):
    for x in (-1.55,1.55):
        box(m,I,(x,1.5,0),(.23,3.0,.38),.045)
        box(m,O,(x,1.5,.205),(.22,2.77,.035),.022)
        box(m,H,(x, .28,.235),(.25,.39,.025),.008)
        for y in (.70,1.84):lens(m,x,y,.245,.09,.45,'Light')
        for side in (-1,1):box(m,S,(x+side*.12,1.42,-.19),(.06,2.75,.10),.018)
    box(m,I,(0,3.05,0),(3.36,.30,.43),.06)
    box(m,S,(0,3.05,.235),(2.65,.16,.065),.035)
    lens(m,0,3.08,.285,.72,.10)
    plate(m,'LOCK',0,2.955,.268,.43,.095)
def scanner(m):
    for x in (-1.7,1.7):
        box(m,I,(x,1.55,0),(.30,3.10,.44),.07)
        box(m,BL,(x,1.7,.24),(.22,2.76,.045),.024)
        box(m,H,(x,.29,.269),(.23,.40,.022),.015)
        box(m,'PropScanStatus',(x,2.13,.28),(.11,.78,.035),.012)
        for y in (.68,2.78):box(m,S,(x,y,.262),(.20,.05,.058),.012)
    box(m,S,(0,3.15,0),(3.68,.30,.46),.065)
    box(m,I,(0,3.18,.25),(2.81,.15,.07),.025)
    box(m,'PropScanStatus',(0,3.18,.306),(2.60,.075,.035),.01)
    plate(m,'SCAN',0,3.27,.262,.44,.095)
def seat(m):
    box(m,I,(0,.12,0),(.45,.19,.48),.06)
    m.tube(S,(0,.18,0),(0,.42,0),.13,10)
    box(m,BL,(0,.48,0),(.73,.18,.69),.10,.94)
    box(m,I,(0,.71,-.286),(.58,.39,.10),.06)
    box(m,BL,(0,.92,-.29),(.70,.40,.18),.08,.90)
    for x in (-.335,.335):
        m.tube(S,(x,.48,.15),(x,.69,.15),.038,8);box(m,B,(x,.705,.09),(.10,.065,.30),.025)
def stanchion(m):
    m.tube(I,(0,0,0),(0,.12,0),.18,12,tip=.155)
    m.tube(S,(0,.11,0),(0,1.08,0),.069,10)
    m.tube(O,(0,1.05,0),(0,1.19,0),.125,10,tip=.104)
    box(m,H,(0,.19,.15),(.22,.095,.03),.02)
def holo(m):
    m.lathe(I,(0,0,0),(0,1,0),[(0,.64),(.07,.70),(.13,.69),(.18,.50),(.23,.40),(.30,.39),(.55,.38),(.65,.46),(.70,.56)],16)
    m.tube(S,(0,.70,0),(0,.82,0),.71,16)
    for a in range(6):
        x,z=.55*cos(tau*a/6),.55*sin(tau*a/6);bolt(m,x,.15,z)
    m.tube(T,(0,.82,0),(0,.94,0),.75,12,tip=.72)
    box(m,I,(0,.967,0),(1.14,.085,.83),.12)
    # A shallow tabletop screen, not a tall glowing cube.
    box(m,'PropScreenHolo',(0,1.015,0),(1.00,.023,.68),.09)
    for x in (-.58,.58):box(m,'Light',(x,.962,0),(.04,.055,.47),.01)

def toolcart(m):
    # A compact roll-away maintenance chest with tray and push handle,
    # unmistakably distinct from the fork loader.
    box(m,I,(0,.18,0),(1.13,.14,.88),.065)
    for x in (-.43,.43):
        for z in (-.31,.31):
            m.tube(B,(x-.068,.10,z),(x+.068,.10,z),.095,10)
            m.tube(SI,(x-.081,.10,z),(x+.081,.10,z),.047,8)
    box(m,BL,(0,.57,-.03),(1.04,.64,.76),.08,.95)
    for y in (.43,.64,.82):
        box(m,S,(0,y,.36),(.89,.15,.035),.035)
        box(m,B,(0,y+.035,.386),(.40,.041,.046),.014)
    box(m,I,(0,.94,-.02),(1.12,.11,.84),.06)
    for x in (-.49,.49):m.beam(S,(x,.77,-.34),(x,1.13,-.45),.06)
    m.beam(S,(-.49,1.13,-.45),(.49,1.13,-.45),.065)
    plate(m,'TOOLS',0,.29,.356,.41,.10)
def bar(m):
    box(m,I,(0,.09,0),(3.18,.18,.66),.05)
    box(m,T,(0,.56,0),(3.18,.93,.69),.065)
    for x in (-1.0,0,1.0):
        box(m,S,(x,.51,.363),(.94,.74,.035),.045)
        box(m,B,(x,.72,.390),(.32,.048,.045),.02)
    box(m,W,(0,1.08,0),(3.34,.12,.83),.07)
    box(m,H,(0,.15,.36),(3.10,.095,.024),.015)
    plate(m,'FOOD',0,.31,.397,.40,.11)

def desk_terminal(m):
    box(m,I,(0,.065,0),(.62,.13,.44),.07);box(m,T,(0,.25,-.094),(.49,.26,.24),.04,.91)
    face_screen(m,0,.43,-.082,.49,.28,'SCAN');keypad(m,0,.16,.095,.49)
    lens(m,.255,.19,.149,.055,.04,'Light')
def lab_monitor(m):
    box(m,S,(0,.055,0),(.48,.11,.38),.045)
    m.tube(I,(0,.11,-.055),(0,.30,-.055),.058,10)
    face_screen(m,0,.44,0,.48,.30,'MED')
    plate(m,'MED',0,.09,.194,.25,.09)
def instrument_tray(m):
    box(m,I,(0,.035,0),(.58,.07,.37),.055)
    for x in (-.17,0,.17):
        m.tube(SI,(x,.082,-.115),(x,.082,.107),.018,8)
        m.tube(B,(x,.083,.056),(x,.083,.131),.027,8)
    box(m,BL,(.19,.098,-.055),(.12,.05,.10),.018)
def sample_case(m):
    box(m,W,(0,.115,0),(.50,.23,.38),.055)
    box(m,GN,(0,.245,0),(.52,.045,.40),.045)
    box(m,B,(0,.15,.196),(.24,.055,.038),.016)
    plate(m,'MED',0,.071,.202,.26,.10)
def galley_urn(m):
    box(m,I,(0,.05,.025),(.39,.10,.42),.05)
    m.lathe('PropShellSteel',(0,0,0),(0,1,0),[(.10,.128),(.13,.153),(.18,.158),(.43,.158),(.47,.153),(.495,.135)],20)
    m.lathe(I,(0,0,0),(0,1,0),[(.49,.145),(.515,.142),(.54,.119),(.555,.085)],16)
    m.tube(B,(0,.55,0),(0,.585,0),.045,8)
    m.beam(S,(.15,.44,0),(.235,.40,0),.037);m.beam(B,(.235,.40,0),(.235,.18,0),.045);m.beam(S,(.235,.18,0),(.15,.15,0),.036)
    m.tube(SI,(0,.30,.155),(0,.30,.225),.027,10)
    m.tube(SI,(0,.30,.225),(0,.255,.240),.027,10)
    m.beam(I,(-.048,.322,.225),(.048,.322,.225),.023)
    m.panel('PropPanel',(0,.055,.237),.24,.07,body='URN-STAND')
    chart(m,'THERMAL',0,.398,.160,.088,.088)
def mugs(m):
    box(m,I,(0,.035,0),(.59,.07,.37),.04)
    for x in (-.17,.085):
        m.tube(W,(x,.07,0),(x,.24,0),.075,10,tip=.09)
        m.tube(B,(x,.24,0),(x,.245,0),.067,10)
        m.beam(W,(x+.075,.20,0),(x+.128,.18,0),.023)
        m.beam(W,(x+.128,.18,0),(x+.128,.12,0),.023)
        m.beam(W,(x+.128,.12,0),(x+.075,.10,0),.023)
    box(m,O,(.22,.10,.08),(.10,.06,.12),.02)

def valve_panel(m):
    # wall-mounted, back literally at local Z=0, no floor footprint.
    box(m,I,(0,.32,.055),(.70,.64,.11),.05)
    box(m,S,(0,.32,.13),(.62,.54,.07),.035)
    box(m,I,(0,.34,.17),(.52,.46,.023),.027)
    box(m,T,(0,.34,.19),(.49,.43,.024),.023)
    m.panel('PropPanel',(0,.34,.203),.48,.42,body='VALVE-FACE')
    for x in (-.261,.261):
        for y in (.100,.54):m.tube(SI,(x,y,.17),(x,y,.188),.026,6,closed=False)
    chart(m,'PRESSURE',.208,.49,.205,.135,.135)
    chart(m,'PIPE',-.206,.49,.205,.123,.123)
    for x in (-.23,.23):
        m.tube(O,(x,.18,.204),(x,.30,.204),.045,8)
        m.tube(SI,(x,.15,.204),(x,.18,.204),.050,8)
    m.tube(I,(0,.35,.17),(0,.35,.236),.128,12)
    m.tube(SI,(0,.35,.237),(0,.35,.265),.092,12)
    m.tube(B,(0,.35,.265),(0,.35,.29),.048,10)
    for x in (-.084,.084):
        for y in (.275,.425):m.tube(SI,(x,y,.238),(x,y,.259),.014,6,closed=False)
    for i in range(6):
        a=tau*i/6;m.beam(R,(.02*cos(a),.35+.02*sin(a),.30),(.15*cos(a),.35+.15*sin(a),.30),.031)
    for i in range(12):
        a=tau*i/12;b=tau*(i+1)/12;m.tube(R,(.15*cos(a),.35+.15*sin(a),.30),(.15*cos(b),.35+.15*sin(b),.30),.024,6,closed=False)
    plate(m,'VALVE',0,.095,.205,.19,.075)
def junction(m):
    box(m,I,(0,.33,.06),(.66,.66,.12),.045)
    box(m,T,(0,.33,.145),(.58,.57,.07),.035)
    box(m,V,(0,.22,.188),(.42,.17,.025),.02)
    plate(m,'AUX',0,.43,.188,.35,.14)
    for x in (-.17,.17):lens(m,x,.57,.204,.085,.045,'Light')
def extinguisher(m):
    box(m,I,(0,.39,.04),(.24,.76,.08),.025)
    m.lathe(R,(0,0,.13),(0,1,0),[(.06,.077),(.09,.103),(.14,.111),(.58,.111),(.63,.098),(.67,.072),(.69,.045)],16)
    m.tube(S,(0,.69,.13),(0,.72,.13),.045,10)
    m.tube(I,(0,.70,.13),(0,.76,.13),.049,8)
    m.beam(S,(-.10,.77,.13),(.10,.77,.13),.025)
    m.tube(B,(.044,.72,.13),(.14,.59,.16),.022,8)
    m.tube(B,(.14,.59,.16),(.14,.35,.17),.019,8)
    plate(m,'O2',0,.41,.246,.15,.10)
def toolboard(m):
    box(m,I,(0,.37,.045),(.77,.74,.09),.045)
    box(m,BL,(0,.37,.11),(.69,.66,.049),.035)
    for x,h in ((-.23,.50),(-.045,.38),(.16,.47)):
        m.tube(B,(x,.14,.158),(x,.39,.158),.036,8);m.tube(SI,(x,.39,.158),(x,.14+h,.158),.022,8)
    plate(m,'TOOLS',0,.65,.14,.34,.10)

def tray_return_badge(m):
    # Small enamel operating fascia across the real rear return lower face;
    # neither the opening above nor its original amber practical is covered.
    box(m,I,(0,.13,.012),(.96,.24,.028),.03)
    m.panel('PropGalley',(0,.13,.029),.91,.19,galley='TRAY-RETURN')

def exchange_circulator(m):
    """Low pressure pump, its motor and flanged outlet on one welded skid."""
    box(m,I,(0,.11,0),(3.10,.22,2.24),.12)
    for x in (-1.05,.88):
        box(m,S,(x,.27,0),(.40,.21,1.52),.06)
    m.lathe(T,(-1.43,.68,0),(1,0,0),[(0,.25),(.12,.42),(.24,.48),(.70,.48),(.81,.38),(.91,.28)],12)
    m.tube(S,(-1.39,.68,0),(-1.24,.68,0),.49,12)
    m.tube(I,(-.52,.68,0),(.36,.68,0),.31,12)
    m.lathe(O,(.30,.68,0),(1,0,0),[(0,.29),(.12,.37),(.84,.37),(.98,.30)],12)
    for x in (.46,.71,.96,1.13):m.tube(I,(x,.68,0),(x+.045,.68,0),.40,12)
    m.tube(S,(1.28,.68,0),(1.43,.68,0),.24,10)
    # The upper union physically joins the pipe authored in the level.
    m.tube(I,(-.90,.68,0),(-.90,1.33,0),.17,12)
    m.tube(S,(-.90,1.23,0),(-.90,1.38,0),.25,12)
    box(m,S,(.66,.56,-.52),(.62,.44,.30),.04)
    m.panel('PropDetail',(.66,.56,-.676),.50,.32,yaw=pi,detail='MOTOR')
    for x in (-.99,.99):
        for z in (-.84,.84):bolt(m,x,.23,z)


def exchange_receiver(m):
    """A tall smooth pressure receiver, anchored to a low service skid."""
    box(m,I,(0,.10,0),(2.72,.20,2.24),.12)
    for x in (-.57,.57):
        for z in (-.57,.57):box(m,S,(x,.38,z),(.20,.56,.20),.034)
    m.lathe(T,(0,.6,0),(0,1,0),[(0,.43),(.16,.71),(.40,.83),(1.72,.83),(2.72,.83),(3.23,.83),(3.47,.72),(3.65,.42)],16)
    # The visible collars are actual curved parts; dark/warm restrained metal
    # bands identify valve service and welded pressure vessel seams.
    for y,p in ((1.22,S),(2.83,O),(3.73,S)):
        m.tube(p,(0,y,0),(0,y+.12,0),.86,16)
    m.tube(I,(0,4.12,0),(0,4.83,0),.195,12)
    m.tube(S,(0,4.69,0),(0,4.85,0),.26,12)
    # South-facing sealed service gauge and working side union. Source faces
    # retain the common detail atlas and smooth pressure shell normals.
    box(m,I,(0,2.57,-.78),(.80,.51,.29),.055)
    m.panel('PropDetail',(0,2.57,-.931),.67,.39,yaw=pi,detail='PRESSURE')
    m.tube(S,(.71,1.45,0),(1.14,1.45,0),.19,12)
    m.tube(O,(1.08,1.45,0),(1.25,1.45,0),.29,12)
    for x in (-1.04,1.04):
        for z in (-.83,.83):bolt(m,x,.21,z)

def exchange_header(m,level,outlet,branches):
    """One smooth welded transverse main, two risers and two floor returns.

    This is plant equipment, not vented wall paneling wrapped onto a pipe.
    Reuses the existing small metal tiles; braces and collision remain BSP.
    """
    # Keep only useful added axial rings. With endpoints alone, all 13 m
    # interpolate between distant unlit samples: the actual overhead lamps
    # cannot produce their local pools in a vertex-lit header. These rings
    # capture each lamp, return and intervening shadow without another atlas.
    stations=sorted({0.0,.13,2.10,4.30,6.50,8.70,10.90,12.87,13.0,
                     *(round(x+6.5,6)for x in branches)})
    m.lathe(S,(-6.50,level,0),(1,0,0),[(x,.205 if x in (0.,13.) else .235)for x in stations],16)
    for x in (-6.34,*branches,6.34):
        m.tube(I,(x-.075,level,0),(x+.075,level,0),.305,12)
    for x in branches:
        start=outlet-.045;h=level-start
        profile=[(0,.162),*([(h*.5,.162)]if h>2 else []),(h,.162)]
        m.lathe(S,(x,start,0),(0,1,0),profile,12)
        m.tube(O,(x,level-.28,0),(x,level-.12,0),.235,12)
    for x in (-6.34,6.34):
        h=level-.03
        m.lathe(S,(x,.03,0),(0,1,0),[(y,.195)for y in (0,1.25,2.7,*([4.3]if h>5.0 else []),h)],12)
        m.tube(I,(x,0,0),(x,.25,0),.29,12)
        m.tube(O,(x,level-.21,0),(x,level-.10,0),.28,12)

def exchange_pump_header(m):exchange_header(m,4.42,1.38,(-5.3,3.5))
def exchange_receiver_header(m):exchange_header(m,6.34,4.85,(-4.4,4.4))

# These fixed, noninteractive fixtures are compiled into BSP vertex-lit
# surfaces only. A partial procedural update must not touch the runtime atlas.
PROCEDURAL_BAKED_ONLY={'ServiceSill','ServiceLouvres','ExchangeCirculator','ExchangeReceiver','ExchangePumpHeader','ExchangeReceiverHeader'}

MODELS={
 'ServiceSill':sill,'ServiceLouvres':louvres,
 'Crate':crate,'FreightCase':freight_case,'MedSupply':med_supply,'CryoCanister':None,
 'Console':console,'MedConsole':med_console,'BridgeConsole':None,'Helm':helm,
 'TradeTerminal':trade,'ContractTerminal':contracts,'Airlock':airlock,'ScannerArch':scanner,
 'Seat':seat,'Stanchion':stanchion,'Crane':None,'HoloTable':holo,'CargoLoader':None,
 'ToolCart':toolcart,'BarCounter':bar,'DeskTerminal':desk_terminal,'LabMonitor':lab_monitor,
 'InstrumentTray':instrument_tray,'SampleCase':sample_case,'GalleyUrn':galley_urn,'MugTray':mugs,
 'ReceivingDeskControls':None,'ValvePanel':valve_panel,'ServiceJunction':junction,'Extinguisher':extinguisher,'WallToolBoard':toolboard,
 'GalleyWashKit':None,'GalleyDishRack':None,'GalleyHotLine':None,'GalleyCookware':None,'GalleyChiller':None,
 'GalleyMealTray':None,'GalleyTrayStack':None,'TrayReturnBadge':tray_return_badge,
 'MessTable':None,'MessBench':None,'MessNotice':None,'MessWasteSort':None,
 'ClinicalBed':None,'ClinicalHeadwall':None,'ClinicalPrepCabinet':None,'ClinicalAnalyzer':None,
 'FurnaceCrucible':None,'FurnaceServicePanel':None,'FilterSeparator':None,
 'OrbitalDish':None,'RadiatorWing':None,'ObservationCounter':None,'ObservationSeat':None,
 'ExchangeCirculator':exchange_circulator,'ExchangeReceiver':exchange_receiver,
 'ExchangePumpHeader':exchange_pump_header,'ExchangeReceiverHeader':exchange_receiver_header,
}
WALL_MODELS={'ServiceLouvres','ValvePanel','ServiceJunction','Extinguisher','WallToolBoard','MessNotice','ClinicalHeadwall','FurnaceServicePanel'}
# Exact original playerclip envelopes in all six stations. Small explicit
# authorial dimensions keep rotated corners/jamb trim inside actual walking
# hulls without moving collision, placements, door width, or cargo slots.
FIT_DIMENSIONS={'Crate':(.92,1,.92),'FreightCase':(.988,1,.988),
                'MedConsole':(1,.99,1),'Airlock':(1,1,.82),'ScannerArch':(1,1,.84)}


def build(out,textures,data,font,only=None,*,scener=None,exports=None,baked_only_update=False):
    out.mkdir(parents=True,exist_ok=True);textures.mkdir(parents=True,exist_ok=True);data.mkdir(parents=True,exist_ok=True)
    source=Path(__file__).resolve().parents[3]/'plugins/city/tools/props/bake_props.cpp'
    from station_scener import HERO,SHARED_SCENER,cook_export,cook_shared_export
    meshes={};hero_receipts={}
    prefabs=Path(__file__).parent/'scener'
    wanted=set(MODELS) if only is None else set(only)
    baked_only={'FilterSeparator',*SHARED_SCENER,*PROCEDURAL_BAKED_ONLY}
    if baked_only_update and (not only or not wanted<=(SHARED_SCENER|PROCEDURAL_BAKED_ONLY)):
        raise ValueError("A baked-only update must select approved independent BSP-only props")
    if wanted.intersection(HERO) and not (scener or exports):
        raise ValueError('Hero models require canonical Scener export; pass --scener or verified --exports')
    if exports:
        exports=Path(exports)
        expected={}
        for line in (exports/'SHA256SUMS').read_text().splitlines():
            sha,name=line.split(None,1);expected[name.strip().lstrip('*')]=sha
        for n in wanted.intersection(HERO):
            for ext in ('.obj','.mtl'):
                file=exports/(n+ext)
                assert hashlib.sha256(file.read_bytes()).hexdigest()==expected[file.name]
            check=json.loads((exports/(n+'.check.json')).read_text())
            assert check['errors']==0 and check['warnings']==0,n
    with tempfile.TemporaryDirectory() as work:
        baker=Path(work)/'bake-props'
        # Exact shipping Harbor compiler for both patterned RGB tiles and
        # actual ray-traced vertex visibility; no substitute AO algorithm.
        subprocess.run([os.environ.get('CXX','clang++'),'-O2','-std=c++17',str(source),'-o',str(baker)],check=True)
        for name,recipe in MODELS.items():
            if only and name not in only:continue
            if name in HERO:
                prefab=prefabs/(name+'.blk')
                export=(exports/(name+'.obj') if exports else Path(work)/(name+'.obj'))
                if not exports:
                    check=json.loads(subprocess.check_output([str(scener),'--check',str(prefab),'--json']))
                    if check['errors'] or check['warnings']:raise ValueError(f'{name}: Scener {check}')
                    # The exporter embeds its input argument verbatim in the OBJ
                    # header. Avoid baking a developer's absolute checkout path
                    # into the provenance digest. The encoder still receives
                    # exactly the same bytes independent of our working dir.
                    root=Path(__file__).resolve().parents[3]
                    subprocess.run([str(Path(scener).resolve()),'--export',str(export.resolve()),
                                    str(prefab.resolve().relative_to(root))],cwd=root,check=True)
                m=cook_shared_export(export) if name in SHARED_SCENER else cook_export(export,textures,baker)
                hero_receipts[name]={'source':'scener/'+name+'.blk',
                    'sourceSHA256':hashlib.sha256(prefab.read_bytes()).hexdigest(),
                    'scenerOBJ_SHA256':hashlib.sha256(export.read_bytes()).hexdigest()}
            else:
                m=Mesh(name);recipe(m)
                if name in FIT_DIMENSIONS:m.fit_geometry(FIT_DIMENSIONS[name])
            assert len(m.triangles())<=(1400 if name in HERO else 1200),(name,len(m.triangles()))
            m.write(out,baker);meshes[name]=m
        if not baked_only_update:make_tiles(textures,baker)
    if baked_only_update:
        # Existing texture and contact-card atlas bytes must remain intact.
        # These are already BSP-only fixtures with shared material roles.
        catalog=model_catalog(meshes)
    else:
        make_labels(textures/'prop-labels.png',font)
        make_screens(textures/'prop-screens.png',font)
        make_foundry_screen(textures/'prop-screen-foundry.png',font)
        make_details(textures/'prop-details.png',font)
        make_body_charts(textures,font)
        make_galley_charts(textures,font)
        make_mess_charts(textures,font)
        make_clinic_charts(textures,font)
        catalog=make_shadows(meshes,textures/'prop-shadows.png',baked_only=baked_only)
    for n,r in catalog.items():
        r['wallMount']=n in WALL_MODELS
        if n in hero_receipts:r.update(hero_receipts[n])
    if baked_only_update:
        prior=json.loads((data/'station-props.json').read_text())
        if prior.get('version')!=1:raise ValueError('Existing station catalog required')
        catalog={**prior['models'],**catalog}
    (data/'station-props.json').write_text(json.dumps({'version':1,'models':catalog},indent=2,sort_keys=True)+'\n')
    print(f'{len(meshes)} original separate models, {sum(x["triangles"] for x in catalog.values())} triangles in reusable kit')

if __name__=='__main__':
    import argparse
    parser=argparse.ArgumentParser(description=__doc__)
    source=parser.add_mutually_exclusive_group()
    source.add_argument('--scener',type=Path,help='canonical Scener executable, with OBJ exporter installed')
    source.add_argument('--exports',type=Path,help='verified native Scener export artifact from the exact authored sources')
    parser.add_argument('--update-baked','--update-shared-baked',dest='update_baked',nargs='+',help='rebuild only approved BSP-only fixtures; preserve existing atlas and inventory')
    a=parser.parse_args()
    if not (a.scener or a.exports or a.update_baked):parser.error('full kit requires --scener or --exports')
    game=Path(__file__).resolve().parents[1]
    build(game/'models/props',game/'textures',game/'data',
          game/'art/type/russo-one/RussoOne-Regular.ttf',only=a.update_baked,
          scener=a.scener,exports=a.exports,baked_only_update=bool(a.update_baked))
