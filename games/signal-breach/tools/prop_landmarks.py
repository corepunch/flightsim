"""Large pieces of derelict machinery that identify Cold Return's switchbacks."""
from math import cos, sin, tau

from enemy_mesh import add, average, cross, rigid, scale, sub, unit


def siphon(m):
    """A ruptured intake with a ribbed prehensile coolant siphon spilling out."""
    m.box("Broken trough", "iron", (0,.09,0), (5.9,.18,2.38), .16)
    m.box("Drain", "vent", (.88,.2,0), (3.81,.08,1.98), .12)
    for s in (-1,1):
        m.box("Lining", "petrol", (.87,.3,s*1.04), (3.88,.28,.16), .12)
        for x in (.12,1.97):
            m.box("Fracture warning", "stripe", (x,.445,s*1.04), (.55,.045,.18))
    # A recessed dark throat and alternating ceramic teeth silhouette the root.
    hub=(-1.72,.87,0)
    axis=unit((.71,.70,0))
    up=(-axis[1],axis[0],0)
    def radial(r,angle,t):
        return add(add(hub,scale(axis,t)),add(scale(up,r*cos(angle)),(0,0,r*sin(angle))))
    def ring(name,finish,a,b,r,tip):
        m.tube(name,finish,radial(0,0,a),radial(0,0,b),r,16,tip=tip)

    m.box("Pump block","petrol",(-1.9,.46,0),(1.86,.8,2.05),.28,.86)
    ring("Gorge","steel",-.59,.02,1.05,1.12)
    ring("Coil","amber",.018,.123,1.09,1.09)
    ring("Outer lip","iron",.12,.28,1.15,1.06)
    ring("Gums","oxblood",.276,.33,.932,.84)
    ring("Throat","black",.324,.344,.754,.734)
    for i in range(16):
        a=tau*i/16
        m.beam("Lock dog","ochre" if i%4==0 else "steel",
               radial(1.088,a,-.31),radial(1.102,a,.245),.204,.151)
        m.tube("Incisor","ivory",radial(.854,a,.30),
               radial(.652 if i%2 else .57,a+.06,.52 if i%2 else .63),.126,6,tip=.018)

    # A continuous, tapering S-curve. Two ridges flank the dark central groove.
    # Roll the cross section with the bend instead of stacking straight pipes.
    path=[(-1.62,1.00,0,.49),(-1.28,1.31,0,.51),(-.98,1.49,.07,.49),
          (-.60,1.53,.22,.46),(-.22,1.30,.38,.43),(.12,.93,.46,.39),
          (.49,.71,.40,.37),(.84,.63,.18,.35),(1.17,.61,-.23,.33),
          (1.51,.64,-.51,.31),(1.922,.70,-.575,.28),(2.28,.89,-.46,.237),
          (2.49,1.13,-.25,.182),(2.54,1.37,.05,.123),(2.45,1.52,.23,.058),
          (2.36,1.56,.30,.013)]
    rings=[]
    colors=("coral","oxblood","oxblood","coral","scarlet","scarlet","oxblood","oxblood",
            "oxblood","oxblood","scarlet","scarlet")
    for j,(x,y,z,r) in enumerate(path):
        tangent=unit(sub(path[min(j+1,len(path)-1)][:3],path[max(0,j-1)][:3]))
        normal=unit(cross((0,0,1),tangent))
        side=cross(tangent,normal)
        points=[]
        for i in range(12):
            angle=tau*(i-2)/12
            lift=cos(angle)*(.6 if i==2 else .87)
            points.append(add((x,y,z),scale(add(scale(normal,lift),scale(side,sin(angle)*1.13)),r)))
        rings.append(points)
        if 2<=j<=11:
            for index in (0,4):
                m.tube("Nerve","amber" if j%3==0 else "coral",points[index],
                       add(points[index],scale(normal,.052)),r*.14,6,tip=r*.098)
    for i,color in enumerate(colors):
        strip=m.chart("Siphon hide",color)
        k=(i+1)%12
        for a,b in zip(rings,rings[1:]):
            # The cross sections twist. Give each triangular facet its own normal.
            centre=average(a+b)
            strip.extend([a[i],a[k],b[k]],[rigid(0)]*3,[(0,0),(1,0),(1,1)],centre)
            strip.extend([a[i],b[k],b[i]],[rigid(0)]*3,[(0,0),(1,1),(0,1)],centre)
    m.tube("Crown","coral",path[-2][:3],path[-1][:3],.042,8,tip=.015)


def accelerator(m):
    """A salvaged ion accelerator lying across a striped heavy transport sled."""
    for side in (-1,1):
        m.box("Runner","iron",(0,.10,side*.80),(8.64,.20,.30),.14)
        m.box("Power bus","petrol",(-2.44,.52,side*.88),(3.55,.76,.55),.18,.88)
        for i in range(5):
            x=-3.85+.676*i
            m.box("Capacitor","ivory",(x,.895,side*.88),(.53,.19,.52),.28,.82)
            m.box("Indicator","cyan",(x,1.0,side*.88),(.30,.05,.096))
        m.box("Guide rail","steel",(1.74,.61,side*.496),(4.36,.41,.204),.12)
        m.box("Inductor","cyan",(1.81,.823,side*.457),(4.23,.055,.077))
    for x in (-3.81,-1.23,.14,3.54):
        m.box("Crosspiece","ochre",(x,.215,0),(.46,.19,2.68),.18)
        for side in (-1,1):
            m.box("Tie down","stripe",(x,.343,side*1.185),(.39,.073,.28))
    m.tube("Chamber","petrol",(-4.39,.72,0),(-.13,.72,0),.64,10,tip=.537)
    m.tube("Plasma jacket","cyan",(-.38,.69,0),(3.63,.69,0),.365,12)
    for i in range(8):
        x=-.13+i*.491
        m.tube("Magnet","iron",(x,.69,0),(x+.275,.69,0),.448,12)
        m.tube("Winding","orange",(x+.03,.69,0),(x+.245,.69,0),.497,12)
    m.tube("Focusing bell","steel",(3.53,.68,0),(4.07,.68,0),.51,10,tip=.672)
    m.tube("End ring","ochre",(4.06,.68,0),(4.32,.68,0),.694,10)
    m.tube("Dark aperture","black",(4.31,.68,0),(4.34,.68,0),.544,10)
    for x in (-4.14,-2.61,-.65):
        m.tube("Sleeve","steel",(x,.72,0),(x+.19,.72,0),.696,10)
    m.box("Cowling","ochre",(-3.281,1.22,0),(1.24,.39,1.05),.26,.78)
    m.box("Heat sink","vent",(-3.281,1.43,0),(.75,.075,.65))
    for side in (-1,1):
        m.beam("Brace","silver",(-2.38,1.19,side*.495),(-.49,1.116,side*.315),.16,.19)
    m.box("Insulator","iron",(-1.51,1.295,0),(1.34,.17,.45),.23)
    m.box("Charge strip","amber",(-1.51,1.391,0),(1.12,.036,.145))
