"""One three-metre repeat with separate lower, upper and overhead services."""

from math import cos, sin, pi


def clipped(u, v, w, h, cut):
    a, b = w/2, h/2
    return [(u+x, v+y) for x, y in (
        (-a+cut,-b), (a-cut,-b), (a,-b+cut), (a,b-cut),
        (a-cut,b), (-a+cut,b), (-a,b-cut), (-a,-b+cut))]


def pipe_bank(m, upper):
    # Each pipe lands on a matching socket at the next bay boundary.
    for i, (x, z, r, finish) in enumerate((
        (1.633,.204,.111,'iron'), (1.787,.387,.108,'copper'),
        (1.922,.573,.092,'steel'), (2.040,.739,.072,'copper'),
        (2.116,.850,.043,'nickel'))):
        if upper:
            z = 3.40-z
        m.rod(finish, (x,0,z), (x,3,z), r, 24)
        for y, length, scale, metal in (
            (.163,.294,1.22,'iron'), (.330,.043,1.33,'nickel'),
            (.392,.069,1.12,'rubber'), (.444,.022,1.14,'steel'),
            (2.824,.107,1.12,'iron'), (2.893,.026,1.17,'nickel'),
            (2.955,.090,1.05,'steel')):
            m.rod(metal, (x,y-length/2,z), (x,y+length/2,z), r*scale, 20)
        if i in (0, 2):
            for k in range(6):
                a = k*pi/3
                u, v = x+r*1.14*cos(a), z+r*1.14*sin(a)
                m.rod('steel', (u,.295,v), (u,.367,v), .013, 6)
        if i == 1:
            for y in (.63,.69):
                m.rod('oxide', (x,y,z), (x,y+.033,z), r+.002, 24)

    # A bent sheet behind the bank and a gusset at its foot.
    plate = [(1.50,.01),(2.24,.01),(2.24,1.075),(2.025,1.075),(1.50,.33)]
    if upper:
        plate = [(x,3.40-z) for x,z in reversed(plate)]
    m.prism('ash', plate, .162, .278, .024)
    m.prism('iron', [(x+.048,z) for x,z in plate], .164, .317, .013)
    m.prism('iron', [(1.74,0),(2.25,0),(2.25,.84)] if not upper else
            [(2.25,2.56),(2.25,3.40),(1.74,3.40)], 1.50, 2.99, .008)

    # Corrugated jackets on two curved bypass hoses.
    for i in range(2):
        path = []
        for j in range(65):
            t = j/64
            x = 1.545 + .42*t - .043*sin(2*pi*t) + .016*i
            y = .057 + i*.107
            z = .249 + .703*t + .069*sin(2*pi*t)
            path.append((x, y, 3.40-z if upper else z))
        m.pipe('rubber', path, [.036]*len(path), 12)
        for j in range(0, len(path)-1, 2):
            m.rod('nickel', path[j], path[j+1], .041, 12)
        for a,b in ((0,6),(58,64)):
            m.rod('steel', path[a], path[b], .051, 8)


def wall(m, lit):
    m.box('iron', (2.243,1.50,1.70), (.074,3,3.40), .008)
    m.box('rubber', (2.185,1.55,1.70), (.05,2.83,1.65), .018)
    # Recessed inspection well and removable slatted cover.
    for x, w, h, metal in [(2.141,2.52,1.74,'steel'),(2.117,2.43,1.63,'iron'),
                            (2.085,2.31,1.49,'void')]:
        m.panel(metal, clipped(1.63,1.70,w,h,.14), x, .043, .012)
    for y in (.72,1.545,2.56):
        m.box('ash', (2.043,y,1.70), (.094,.105,1.36), .013)
        for z in (1.138,2.262):
            m.rod('nickel', (1.976,y,z), (2.0,y,z), .034, 6)
    for i in range(4):
        y = 1.84+i*.159
        m.box('glass' if lit else 'steel', (2.047,y,1.70), (.029,.069,1.18), .009)
    for j in range(15):
        m.box('steel' if j%5==0 else 'iron', (1.997,2.04,1.111+j*.084),
              (.087,.839,.046), .007)
    for y in (1.686,2.386):
        m.box('iron',(1.944,y,1.70),(.028,.031,1.31),.005)
    m.panel('ash',clipped(1.132,1.705,.641,1.288,.081),2.014,.078,.016)
    m.panel('iron',clipped(1.132,1.758,.521,.899,.058),1.965,.025,.007)
    for j in range(8):
        m.box('void',(1.945,1.134,1.884+.034*j),(.025,.408,.019),.003)
    m.box('oxide',(1.943,1.135,1.489),(.018,.443,.086),.004)
    for z in (.974,2.426):
        m.box('iron',(2.059,1.566,z),(.181,2.822,.095),.011)
        m.box('nickel',(1.959,1.566,z),(.022,2.778,.017),.004)
    # Two conduits in the upright spine connect to the bypass hoses.
    m.box('iron', (2.109,.162,1.70),(.245,.321,1.807),.026)
    m.box('ash', (1.983,.162,1.7),(.114,.305,1.399),.015)
    m.box('void', (1.916,.162,1.70),(.032,.221,1.031),.005)
    for y in (.102,.22):
        for z in (1.114,2.286):
            m.rod('nickel',(1.899,y,z),(1.947,y,z),.029,6)
        m.rod('steel',(1.902,y,1.18),(1.902,y,2.22),.031)
    m.box('iron',(1.875,.162,1.687),(.118,.317,.49),.021)
    for j in range(3):
        m.box('gold' if j==0 else 'rubber',(1.812,.162,1.6+j*.07),(.017,.168,.029),.004)
    for z in (1.014,2.386):
        m.box('ash',(1.998,.163,z),(.185,.322,.16),.018)
    for z in (.079,3.321):
        m.box('iron',(1.558,1.50,z),(.106,2.995,.158),.011)
        m.box('steel',(1.497,1.50,z),(.018,2.96,.053),.003)


def deck(m):
    m.box('void',(0,1.5,-.102),(4.48,3,.145))
    for sign in (-1,1):
        for row in range(4):
            y = .375+.75*row
            for x,width,metal in ((.496,.694,'deck'),(1.047,.376,'oxide'),
                                  (1.381,.258,'steel')):
                m.box(metal, (sign*x,y,-.021), (width,.736,.045),.009)
            for x in (.191,.795,1.286):
                for v in (y-.32,y+.32):
                    m.rod('iron',(sign*x,v,.001),(sign*x,v,.0035),.016,8)
            m.box('iron',(sign*.48,y-.297,.002),(.174,.044,.004),.001)
            m.box('steel',(sign*.48,y-.297,.005),(.128,.012,.005),.001)
            for v in (.04,.19,.34):
                m.box('bone',(sign*1.382,y+v-.14,.002),(.033,.095,.002))
        m.box('steel',(sign*.118,1.5,-.005),(.034,2.995,.026),.005)
        m.box('nickel',(sign*.054,1.5,-.021),(.021,2.995,.027),.004)
    for i in range(45):
        m.box('iron',(0,(i+.5)/15,-.005),(.195,.033,.019),.003)
    for y in (.026,2.974):
        m.box('steel',(0,y,.009),(3.005,.046,.017),.004)


def overhead(m):
    m.box('iron',(0,1.5,3.49),(4.52,3,.19),.008)
    for sign in (-1,1):
        for i in range(4):
            x = sign*(.58+i*.245)
            m.rod(('steel','iron','copper','iron')[i],(x,0,3.29),(x,3,3.29),.092,16)
            for y in (.357,1.648,2.894):
                m.rod('nickel',(x,y,3.29),(x,y+.031,3.29),.106,16)
        for x in (.156,.402):
            m.box('steel',(x*sign,1.5,3.252),(.041,2.97,.176),.007)
    for i in range(40):
        m.box('iron',(0,(i+.5)*.075,3.217),(.79,.033,.052),.005)
    for y in (.215,1.715):
        m.box('ash',(0,y,3.135),(3.31,.284,.227),.024)
        m.box('iron',(0,y,3.008),(2.976,.224,.042),.008)
        for x in (-1.382,-.918,-.456,0,.456,.918,1.382):
            m.box('iron',(x,y,3.136),(.173,.341,.254),.018)
            m.rod('steel',(x,y-.195,3.114),(x,y-.159,3.114),.069,8)
            m.rod('nickel',(x,y-.206,3.114),(x,y-.193,3.114),.033,6)
