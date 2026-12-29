"""Original working freight hoist: structural hardware compiled as vertex-lit Q3 misc_model."""
def add_landmark(d,centers,deck,metres,box,drum,pipe):
    if d.scheme != 'freight':raise ValueError(d.scheme)
    X,Z=metres(centers['H']); rear=Z+7.6
    # The former paired gantry screened troops in the muster lane from the
    # portrait camera. A wall-mounted travelling jib serves the western belt
    # only. The east belt hands off cargo; the center bridge is clear to its sky.
    railX=X-5.50
    for z in (rear-.40,rear+.86):
        box('iron',railX-.72,.025,z-.28,railX+.72,.33,z+.28)
        box('ochre',railX-.29,.33,z-.22,railX+.29,4.52,z+.22)
        box('black',railX-.34,1.30,z-.25,railX+.34,1.59,z+.25)
        box('silver',railX-.33,4.50,z-.25,railX+.33,4.68,z+.25)
    drum('iron',railX,rear+.18,4.65,4.98,1.00)
    drum('ochre',railX,rear+.18,4.98,5.17,.77)
    # Two narrow tied chords in depth, tapered toward the mouth of the belt.
    # No crosspiece spans the squad's central route, even above face height.
    z0=Z-.75
    for a in (-.41,.41):
        sx=railX+a
        pipe('ochre',(sx,5.19,rear+1.50),(sx,4.37,z0),.145)
        pipe('ochre',(sx,5.97,rear+1.35),(sx,4.67,z0),.113)
        for j in range(5):
            f=j/5;g=(j+1)/5;za=z0+(rear+1.35-z0)*f;zb=z0+(rear+1.35-z0)*g
            low=lambda p:4.37+.82*p
            high=lambda p:4.67+1.30*p
            pipe('steel',(sx,low(f) if j%2==0 else high(f),za),(sx,high(g) if j%2==0 else low(g),zb),.073)
    box('iron',railX-.65,4.44,z0-.25,railX+.65,4.82,z0+.20)
    pipe('silver',(railX-.42,4.72,z0),(railX+.42,4.72,z0),.21)
    box('black',railX-.77,5.14,rear+.50,railX+.77,5.82,rear+1.28)
    for k in (-.22,.22):pipe('black',(railX+k,4.49,z0),(railX+k,2.95,z0),.04)
    box('orange',railX-.38,2.73,z0-.25,railX+.38,2.99,z0+.19)
    pipe('brass',(railX,2.74,z0),(railX+.03,2.48,z0),.075)
    pipe('brass',(railX+.03,2.48,z0),(railX+.26,2.54,z0),.067)

def add_boarding_seal(centers,metres,box,pipe):
    """External pressure hatch behind the squad; visibly locked, not another exit."""
    U,V=centers['A'];X,Z=metres((U+1.50,V-3.50))
    # Depths below are <18 cm inside the bulkhead. Their actual collision is
    # already provided by the continuous, thick external wall, not an open door.
    def face(k,x,y,X2,Y,depth0,depth1):
        box(k,X+x,y,Z+depth0,X+X2,Y,Z+depth1)
    face('black',-1.11,.04,1.11,2.38,.006,.045)
    for k in (-1,1):
        a,b=(-.92,-.035) if k<0 else (.035,.92)
        face('petrol',a,.16,b,2.16,.045,.080)
        face('steel',a+.11,.39,b-.11,.67,.080,.098)
        face('glass',a+.14,1.45,b-.14,1.78,.080,.102)
        face('silver',a+.10,1.78,b-.10,1.83,.083,.109)
        c=.98*k
        face('steel',c-.085,.13,c+.085,2.21,.04,.14)
        face('stripe',c-.085,1.03,c+.085,1.21,.14,.152)
        face('iron',c-.12,.27,c+.12,.51,.14,.163)
    face('silver',-1.09,2.17,1.09,2.29,.041,.14)
    face('iron',-.42,1.00,.42,1.19,.084,.144)
    face('orange',-.11,1.00,.11,1.19,.144,.158)
    face('black',1.18,1.22,1.46,1.70,.022,.120)
    face('amber',1.23,1.56,1.41,1.60,.120,.135)
    for y in (1.33,1.43):face('silver',1.24,y,1.39,y+.035,.120,.139)
    face('ochre',-.87,.050,.87,.10,.045,.145)
