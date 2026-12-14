"""Parametric props in metres. +Y up, +Z towards the customer."""
from math import cos, sin, pi, sqrt, dist

WOOD, LEATHER, METAL, SATIN, VELVET, CLOTH, PAPER, SPINE = range(8)

# Linear reflectance of the finish, before light transport and weathering.
oak = WOOD,(.39,.182,.065)
walnut = WOOD,(.177,.066,.028)
ebony = WOOD,(.049,.025,.014)
velvet = VELVET,(.013,.185,.326)
oxblood = LEATHER,(.29,.032,.019)
steel = METAL,(.29,.33,.36)
iron = METAL,(.034,.046,.054)
black = SATIN,(.014,.016,.018)
enamel = METAL,(.019,.133,.123)
brass = SATIN,(.56,.31,.095)
cream = SATIN,(.75,.697,.56)
red = METAL,(.57,.042,.018)
blue = METAL,(.024,.12,.32)


def unit(v):
    scale = sqrt(sum(t*t for t in v))
    return tuple(t/scale for t in v)


def cumulative(points):
    lengths = [0.]
    for a,b in zip(points,points[1:]):
        lengths.append(lengths[-1]+dist(a,b))
    return lengths


class Mesh:
    def __init__(self, far):
        self.far = far
        self.vertices, self.faces = [], []
        self.lookup = {}
        self.chart_count = 0

    def chart(self):
        self.chart_count += 1
        return self.chart_count

    def face(self,points,normals,surface,chart,unwrap,grain=None,finish=None):
        # Chart UVs belong to corners, independent of hard normals and material
        # coordinates. The packer only splits runtime vertices on actual seams.
        slot,tint = surface
        ids = []
        for i,(p,n) in enumerate(zip(points,normals)):
            uv = (-1.,0.) if slot == VELVET else grain(p) if grain else (0,0)
            if finish is not None: uv = finish[i]
            vertex = (*p,*n,*uv,*tint,slot,chart,*unwrap[i])
            if vertex not in self.lookup:
                self.lookup[vertex] = len(self.vertices)
                self.vertices.append(vertex)
            ids.append(self.lookup[vertex])
        for a,b in zip(ids[1:],ids[2:]):
            self.faces.extend((ids[0],a,b))

    def block(self, pos, size, surface, radius=0, bevel=0, tilt=0, phase=0):
        """Unfold a rectangular solid as a net or a rolled edge between two caps."""
        x,y,z = pos
        w,h,d = (s/2 for s in size)
        c,s = cos(tilt),sin(tilt)
        def rotate(i,j,k):
            return i,c*j-s*k,s*j+c*k
        def point(i,j,k):
            a,b,e = rotate(i,j,k)
            return x+a,y+b,z+e
        # Grain follows the board, including its end cuts and rounded corners.
        long,wide,thin = sorted(range(3),key=size.__getitem__,reverse=True)
        def grain(p):
            a,b,e = p[0]-x,p[1]-y,p[2]-z
            local = (a,c*b+s*e,-s*b+c*e)
            return local[long]+phase,local[wide]+.4*local[thin]

        band = self.chart()
        if self.far or not radius:
            # Wrap four faces around the long axis. Keep the two end flaps
            # attached to the widest panel, with the shortest possible cut.
            length,width,depth = size[long],size[wide],size[thin]
            def net(p,axis,side):
                a,b,e = p[long],p[wide],p[thin]
                if axis == long:
                    return (-depth+e if side<0 else length+depth-e,b)
                if axis == thin:
                    return a,b if side>0 else 2*width+depth-b
                return a,width+depth-e if side>0 else 2*width+depth+e

            for axis in range(3):
                u,v = (axis+1)%3,(axis+2)%3
                for side in (-1,1):
                    normal = [0]*3
                    normal[axis] = side
                    points,uv = [],[]
                    for i,j in ((-1,-1),(1,-1),(1,1),(-1,1)):
                        q = [0]*3
                        q[axis],q[u],q[v] = side,side*i,j
                        points.append(point(*(a*b/2 for a,b in zip(q,size))))
                        uv.append(net([(a+1)*b/2 for a,b in zip(q,size)],axis,side))
                    self.face(points,[rotate(*normal)]*4,surface,band,uv,grain)
            return

        assert radius < min(w,d) and (bevel == 0 or 0 < bevel < min(h,radius))
        outline = []
        steps = 2 if radius >= .085 else 1
        for corner,(a,b) in enumerate(((1,1),(-1,1),(-1,-1),(1,-1))):
            for i in range(steps+1):
                angle = (corner+i/steps)*pi/2
                outline.append((a*(w-radius),b*(d-radius),cos(angle),sin(angle)))
        # Put the cut at a rear corner. Parameterize by arc length so long
        # straight portions and short fillets have the same texel density.
        cut = 2*(steps+1)+steps
        outline = outline[cut:]+outline[:cut]
        levels = [(-h,bevel),(-h+bevel,0),(h-bevel,0),(h,bevel)] if bevel else [(-h,0),(h,0)]
        footprints = [[(u+(radius-r)*a,v+(radius-r)*b) for u,v,a,b in outline] for _,r in levels]
        rings = [[point(i,level,k) for i,k in pad] for (level,_),pad in zip(levels,footprints)]
        for idx,sign in ((0,-1),(-1,1)):
            self.face(rings[idx][::-sign],[rotate(0,sign,0)]*len(outline),surface,
                      self.chart(),footprints[idx][::-sign],grain)
        arc = cumulative(rings[1]+rings[1][:1])
        # A long rim can force the entire texture to lose resolution. Split
        # at the opposing corner if the strip would exceed a 512 px sheet.
        opposite = self.chart() if arc[-1]*128 > 512-6 else band
        height = cumulative(levels)
        for k,(lo,hi) in enumerate(zip(rings,rings[1:])):
            for i in range(len(lo)):
                j = (i+1)%len(lo)
                def normal(idx):
                    a,b = outline[idx][2:]
                    return rotate(*unit((a,k-1 if bevel else 0,b)))
                ni,nj = normal(i),normal(j)
                uv = [(arc[a],height[b]) for a,b in ((i,k),(i,k+1),(i+1,k+1),(i+1,k))]
                chart = band if i<len(lo)//2 else opposite
                self.face([lo[i],hi[i],hi[j],lo[j]],[ni,ni,nj,nj],surface,chart,uv,grain)

    def lathe(self, profile, surface, sides=12, center=(0,0,0), axis='y', lean=(0,0), stretch=1):
        """Unroll the profile into one strip, with a planar chart at each pole."""
        def orient(a,b,c,normal=False):
            if axis == 'x': return b,-a,c
            if axis == 'z': return a,-c,b
            if normal: return a,b-a*lean[0]-c*lean[1],c/stretch
            return a+b*lean[0],b,c*stretch+b*lean[1]
        # Cut on the back of a post or underside of a horizontal fitting.
        start = -pi/2 if axis=='y' else 0
        circle = [(cos(start+i*2*pi/sides),sin(start+i*2*pi/sides)) for i in range(sides)]
        arc = cumulative([(a,stretch*b) for a,b in circle+circle[:1]])
        height = cumulative(profile)
        # A constant width avoids shearing the seam on a flared rim. Start
        # another band only where a substantial radius change would stretch it.
        band = None
        for k,((low,r),(high,t)) in enumerate(zip(profile,profile[1:])):
            cap = not r or not t
            if cap:
                chart = self.chart()
                band = None
            else:
                if band is None or min(r,t)<scale*.62 or max(r,t)>scale*1.6:
                    band = self.chart()
                    scale = (r+t)/2
                chart = band
            for i in range(sides):
                points, normals, uv = [], [], []
                for j,row in ((i,k),(i,k+1),(i+1,k+1),(i+1,k)):
                    level,radius = profile[row]
                    a,b = circle[j%sides]
                    offset = orient(radius*a,level,radius*b)
                    p = tuple(v+o for v,o in zip(center,offset))
                    if p in points: continue
                    points.append(p)
                    normals.append(unit(orient((high-low)*a,r-t,(high-low)*b,True)))
                    if cap:
                        uv.append((radius*a,radius*b*stretch))
                    else:
                        uv.append((arc[j]*scale,height[row]))
                self.face(points,normals,surface,chart,uv)


def table(m):
    b = m.block
    b((0,.489,0),(2.10,.082,.93),oak,.133,.012)
    b((0,.433,0),(1.976,.037,.81),ebony,.104)
    for x in (-.827,.827):
        for z in (-.308,.308):
            b((x,.218,z),(.082,.436,.082),walnut,.019)
            if not m.far:
                b((x,.027,z),(.088,.054,.088),brass,.019)
    b((0,.173,0),(1.803,.047,.741),walnut,.058,.009)


def bench(m):
    b = m.block
    for x in (-.689,.689):
        b((x,.049,0),(.133,.098,.53),iron,.035)
        b((x,.212,0),(.089,.302,.173),iron)
        b((x,.358,0),(.097,.087,.57),iron)
        b((x,.598,-.245),(.076,.546,.069),iron,tilt=-.103)
        if not m.far:
            b((x,.49,.196),(.049,.278,.055),iron)
            b((x,.629,.015),(.075,.049,.454),iron,.025)
            for z in (-.184,.184):
                m.lathe([(.098,.021),(.114,.021),(.114,0)],steel,6,(x,0,z))
    count = 2 if m.far else 5
    for i in range(count):
        b((0,.425,-.199+(i+.5)*.509/count),(1.84,.06,.509/count-.012),oak,.016,phase=.15*i)
    for i in range(3):
        b((0,.539+.139*i,-.192-.015*i),(1.84,.126,.055),oak,.016,tilt=-.103,phase=-.18*i)
        if not m.far:
            for x in (-.689,.689):
                m.lathe([(-.007,.014),(.006,.014),(.01,0)],steel,6,(x,.539+.139*i,-.164-.015*i),'z')


def litter_bin(m):
    n = 8 if m.far else 16
    m.lathe([(0,.197),(.07,.22),(.741,.266),(.788,.28),(.823,.28),(.91,.182),(.91,.162)],enamel,n)
    m.lathe([(.91,.162),(.801,.156),(.80,0)],black,n)
    if not m.far:
        m.lathe([(.79,.281),(.822,.281)],steel,n)
        m.lathe([(.065,.223),(.111,.226)],iron,n)
        for i in range(n):
            angle = 2*pi*i/n
            # A rolled vertical rib follows the taper on each panel.
            m.lathe([(.119,.009),(.723,.009),(.73,0)],iron,5,
                    (.216*cos(angle),0,.216*sin(angle)),lean=(.068*cos(angle),.068*sin(angle)))


def booth(m):
    b = m.block
    for side in (-1,1):
        b((0,.196,side*.71),(2.18,.392,.492),ebony)
        for x in (-.57,.57):
            b((x,.42,side*.695),(1.138,.197,.55),oxblood,.072,.031)
        count = 2 if m.far else 4
        for i in range(count):
            x = ((i+.5)/count-.5)*2.28
            b((x,.823,side*.841),(2.28/count-.004,.699,.19),oxblood,.047,.021,side*.085)
        if not m.far:
            b((0,.281,side*.456),(2.18,.022,.021),brass)
    for x in (-.568,.568):
        b((x,.036,0),(.40,.072,.44),iron,.06)
        b((x,.38,0),(.104,.68,.104),steel,.034)
    b((0,.719,0),(1.99,.062,.735),brass,.08)
    b((0,.758,0),(2,.044,.742),oak,.084,.009)


def counter(m):
    b = m.block
    b((0,.063,0),(1.91,.126,.726),ebony)
    b((0,.545,0),(1.982,.87,.802),enamel)
    b((0,1.031,0),(2,.098,.94),walnut,.021,.009)
    b((0,.967,0),(1.997,.035,.856),brass)
    if not m.far:
        for i in range(18):
            b(((i-8.5)*.109,.533,.406),(.09,.78,.024),(SATIN,enamel[1]),.009)
        for x in (-.963,.963):
            b((x,.491,.431),(.044,.841,.027),walnut)
        b((0,.127,.41),(1.99,.035,.029),brass)


def cushion(m, center, size, tilt, seed):
    """Sweep the cushion from the hidden panel through the seam to a soft crown."""
    chart = m.chart()
    w,h,d = (s/2 for s in size)
    c,s = cos(tilt),sin(tilt)
    def rotate(x,y,z):
        return x,c*y-s*z,s*y+c*z

    # Ring normals turn gradually around the stuffed edge. The distance from
    # the seam follows the cloth through the bend, independent of atlas cuts.
    outline = [(1,0),(.985,.84),(.87,.968),(0,1),(-.87,.968),(-.985,.84),
               (-1,0),(-.985,-.84),(-.87,-.968),(0,-1),(.87,-.968),(.985,-.84)]
    profile = [(.91,-.94,-1.7,-.16),(1,-.38,-.16,-.077),
               (1,.40,.19,0),(.925,.79,1.48,.055)]
    if m.far:
        outline = [(1,.89),(.89,1),(-.89,1),(-1,.89),(-1,-.89),(-.89,-1),(.89,-1),(1,-.89)]
        profile = [(.94,-.91,-1.,-.16),(1,0,0,-.045),(.94,.7,1.,.04)]

    def vertex(u,v,r,z,slope,seam):
        # A soft edge bows and the stuffing sags a little between the two corners.
        dip = .014*sin(3.1*seed+1.6*v+2.3*u)
        x = w*u*r + .006*v*sin(seed)
        y = h*v*r + .009*u*cos(seed) - .018*(1-u*u)*max(v,0)
        offset = rotate(x,y,d*z+dip)
        p = tuple(a+b for a,b in zip(center,offset))
        n = rotate(*unit((u**7,v**7,slope)))
        m.vertices.append((*p,*n,seed,seam,*velvet[1],VELVET,-chart,0,0))
        return len(m.vertices)-1

    rings = [[vertex(u,v,*level) for u,v in outline] for level in profile]
    back = rings[0]
    for i in range(1,len(back)-1):
        m.faces.extend((back[0],back[i+1],back[i]))
    for lower,upper in zip(rings,rings[1:]):
        for i in range(len(outline)):
            j = (i+1)%len(outline)
            m.faces.extend((lower[i],lower[j],upper[j],lower[i],upper[j],upper[i]))
    peak = vertex(.075*sin(seed),-.1,1,1,1,.29)
    for i,a in enumerate(rings[-1]):
        m.faces.extend((a,rings[-1][(i+1)%len(outline)],peak))


def sofa(m):
    b = m.block
    for x in (-1.39,1.39):
        for z in (-.41,.41):
            b((x,.065,z),(.14,.13,.14),ebony)
    b((0,.229,-.015),(3.17,.25,1.048),velvet,.074,.025)
    b((0,.465,-.477),(2.81,.59,.186),velvet,.07,.031)
    for side in (-1,1):
        cushion(m,(1.487*side,.418,0),(.286,1.115,.664),-pi/2+.033,7+side)
    for i in (-1,0,1):
        cushion(m,(i*.9,.438,.106),(.904,.918,.222),-pi/2+.033,i+1)
        cushion(m,(i*.9,.759-.013*(1-i*i),-.245),(.907,.554,.302),-.19+.035*i,i+4)


# Each entry gives the board colour, thickness, height and page depth in metres.
editions = [
    ((.018,.132,.132),.052,.313,.222), ((.34,.039,.025),.046,.249,.174),
    ((.044,.078,.172),.061,.286,.218), ((.58,.338,.095),.037,.233,.164),
    ((.137,.042,.028),.064,.324,.238), ((.62,.49,.318),.042,.264,.198),
    ((.064,.151,.088),.055,.292,.203), ((.237,.023,.047),.048,.252,.179),
    ((.026,.061,.084),.067,.337,.244), ((.405,.112,.046),.039,.271,.194),
    ((.166,.185,.092),.051,.235,.171), ((.065,.168,.236),.045,.279,.207),
]


# Keep titles in shelf order. Their material IDs only exist during the bake.
titles = (
    "OCEAN", "Ivory", "DUSK", "West", "PINES", "Atlas",
    "TERRA", "Sun", "EDEN", "Tides", "Waves",
    "ORBIT", "Bay", "FIELD", "North", "Frost", "NIGHT",
    "Rivers", "RED", "Dawn", "PORT", "Ember",
    "AIR", "Sail", "FERN", "Poems",
    "Harbor", "Wild", "GOLD", "Echo", "Sky", "ROSE",
)


def book(m, title, edition, left, base, front, angle):
    """Unfold a closed book as one box, with the cut along the fore edge."""
    tint,width,height,depth = editions[edition]
    c,s = cos(angle),sin(angle)
    def rotate(x,y,z):
        return c*x-s*y,s*x+c*y,z
    def point(x,y,z):
        dx,dy,_ = rotate(x*width,y*height,0)
        return left+dx,base+dy,front-z*depth

    # Reserve enough width for type on the visible spine. The two boards
    # share its full vertical span, including on tilted and stacked copies.
    chart = m.chart()
    jacket = CLOTH,tint
    paper = PAPER,tint
    spine,length = (.30,.58) if m.far else (.50,1.94)
    board = depth
    fore = .16
    edge = 2*board+spine

    def panel(a,b,u0,u1,surface,normal,start,end):
        points = [point(x,y,z) for (x,z),y in ((a,0),(b,0),(b,1),(a,1))]
        uv = [(u0,0),(u1,0),(u1,length),(u0,length)]
        m.face(points,[rotate(*normal)]*4,surface,chart,uv,
               finish=[(start,0),(end,0),(end,1),(start,1)])

    panel((0,1),(0,0),0,board,jacket,(-1,0,0),1,0)
    panel((0,0),(1,0),board,board+spine,(SPINE+title,tint),(0,0,1),0,1)
    panel((1,0),(1,1),board+spine,edge,jacket,(1,0,0),0,1)
    panel((1,1),(0,1),edge,edge+fore,paper,(0,0,-1),1,0)
    # Both paper flaps hinge on the fore edge. No UV cuts cross the jacket.
    for top in (0,1):
        sign = 2*top-1
        rim = [(1,1),(0,1),(0,0),(1,0)][::sign]
        m.face([point(x,top,z) for x,z in rim],[rotate(0,sign,0)]*4,paper,chart,
               [(edge+(1-x)*fore,top*length+sign*(1-z)*board) for x,z in rim],
               finish=[(x,1-z) for x,z in rim])


def library(m):
    labels = iter(range(len(titles)))
    # The last volume leans against its neighbour with one corner on the shelf.
    for left,base,row,lean in [(-1.48,.855,[8,5,9,1,6,2],.27),(-.42,1.3145,[4,3,7,0,11],.19),
                               (.84,.855,[2,10,5,9,6,8],0),(-1.34,1.7995,[0,7,3,4,1],.32),
                               (.59,1.3145,[11,1,6,5],0)]:
        for i,k in enumerate(row):
            _,width,height,_ = editions[k]
            angle = lean if i==len(row)-1 else 0
            front = .247-.009*((i+2*k)%5)
            book(m,next(labels),k,left+sin(angle)*height,base,front,angle)
            left += width+.002
    # On a stack the same binding faces out and the page block faces left.
    for x,base,stack in [(-1.04,1.3145,[8,6,3]),(1.09,1.7995,[4,11,7])]:
        for i,k in enumerate(stack):
            _,width,height,_ = editions[k]
            book(m,next(labels),k,x+height/2+.011*sin(k),base,.226+.013*cos(k),pi/2)
            base += width
    assert next(labels,None) is None


def cabinet(m):
    b = m.block
    b((0,.086,0),(3.06,.172,.56),ebony)
    b((0,.465,0),(3.19,.67,.614),walnut)
    b((0,.821,0),(3.246,.068,.694),oak)
    b((0,1.56,-.264),(3.18,1.404,.075),ebony)
    b((0,2.267,0),(3.25,.086,.70),walnut,.036)
    for i in range(4):
        b(((i-1.5)*1.038,1.54,0),(.077,1.38,.615),walnut)
    for y in (1.29,1.775):
        b((0,y,.013),(3.161,.049,.551),oak)
    library(m)
    if m.far: return
    for i in range(6):
        x = (i-2.5)*.527
        b((x,.464,.32),(.513,.609,.043),oak,phase=.16*i)
        b((x,.452,.342),(.422,.485,.014),walnut,phase=.13*i)
        b((x+(.17 if i%2==0 else -.17),.651,.348),(.108,.025,.025),brass)


def desk(m):
    b = m.block
    b((0,.745,0),(2.5,.088,.94),oak,.077,.014)
    b((0,.471,-.337),(2.231,.485,.053),walnut)
    for x in (-.88,.88):
        b((x,.055,0),(.491,.11,.706),ebony)
        b((x,.392,0),(.577,.631,.802),walnut)
        if not m.far:
            for i in range(3):
                y = .2+.20*i
                b((x,y,.408),(.54,.185,.032),oak,phase=x/2)
                b((x,y+.035,.436),(.19,.023,.034),brass)
    b((0,.842,-.113),(.416,.108,.294),iron,.042)
    b((0,1.16,-.145),(.674,.54,.466),cream,.043,.018)
    b((0,1.174,.092),(.583,.419,.038),iron,.014)
    b((0,1.176,.113),(.55,.383,.017),(METAL,(.011,.047,.061)))
    b((0,.819,.302),(.663,.058,.204),cream,.02,.008)
    if not m.far:
        for i in range(4):
            b((0,.852,.246+.038*i),(.581,.015,.029),steel)
        b((.259,.93,.098),(.031,.017,.024),enamel)
        b((.466,.818,.287),(.106,.06,.153),iron,.037,.014)


def hydrant(m):
    if m.far:
        m.lathe([(0,.172),(.70,.151),(.78,.18),(.91,0)],red,8)
        m.lathe([(-.27,0),(-.27,.1),(.27,.1),(.27,0)],red,6,(0,.559,0),'x')
        m.lathe([(.09,.109),(.2,.109),(.2,0)],brass,6,(0,.396,0),'z')
        return
    n = 12
    t = m.lathe
    t([(0,.197),(.07,.197),(.07,.146),(.113,.14),(.694,.14),(.728,.18),
       (.779,.18),(.856,.106),(.865,0)],red,n)
    t([(.856,.05),(.92,.05),(.92,0)],iron,6)
    for side in (-1,1):
        t([(.09,.11),(.214,.11),(.235,.085),(.269,.085),(.269,0)] if side==1 else
          [(-.269,0),(-.269,.085),(-.235,.085),(-.214,.11),(-.09,.11)],red,n,(0,.559,0),'x')
    t([(.09,.115),(.177,.115),(.20,.086),(.20,0)],brass,n,(0,.396,0),'z')
    t([(.15,.139),(.17,.151),(.204,.151),(.218,.139)],iron,n)
    t([(.694,.141),(.711,.165),(.715,.159)],brass,n)
    t([(.195,.037),(.223,.037),(.223,0)],iron,6,(0,.396,0),'z')
    for side in (-1,1):
        t([(.268,.032),(.29,.032),(.29,0)] if side==1 else
          [(-.29,0),(-.29,.032),(-.268,.032)],iron,6,(0,.559,0),'x')
    for i in range(6):
        a = pi*i/3
        t([(.069,.019),(.092,.019),(.092,0)],steel,6,(.163*cos(a),0,.163*sin(a)))


def phone(m):
    b = m.block
    b((0,.052,0),(.388,.104,.34),iron,.05)
    b((0,.514,-.081),(.217,.91,.20),steel,.026)
    b((0,1.33,-.184),(.573,.927,.112),blue,.041)
    for side in (-1,1):
        b((side*.277,1.363,-.019),(.046,.829,.439),blue,.019)
    b((0,1.774,0),(.60,.132,.48),blue,.058,.019)
    b((0,1.773,.24),(.478,.077,.013),cream)
    b((0,.948,0),(.593,.065,.479),steel,.036)
    b((0,1.321,-.048),(.412,.661,.182),iron,.025)
    b((.066,1.37,.047),(.243,.408,.028),steel)
    b((-.123,1.37,.102),(.071,.369,.064),black,.024)
    for y in (1.208,1.536):
        b((-.123,y,.096),(.122,.102,.127),black,.035,.017)
    if m.far: return
    # Raised handset pictogram on the hood, legible from across the pavement.
    b((0,1.79,.248),(.129,.017,.007),blue)
    for side in (-1,1):
        b((side*.065,1.777,.248),(.033,.035,.008),blue)
        b((side*.156,1.776,.248),(.087,.007,.008),blue)
    b((.066,1.512,.062),(.199,.069,.018),black)
    b((.063,1.273,.064),(.137,.165,.015),iron)
    for i in range(3):
        for j in range(4):
            b((.019+i*.043,1.215+j*.038,.076),(.033,.028,.021),cream)
    b((0,1.083,.054),(.164,.069,.027),steel)
    b((0,1.091,.069),(.129,.031,.011),black)
    for x in (-.125,-.038):
        b((x,1.139,.112),(.014,.092,.019),black)
    b((-.081,1.092,.112),(.102,.017,.019),black)


def crate(m):
    b = m.block
    for side in (-1,1):
        for end in (-1,1):
            b((side*.364,.173,end*.155),(.053,.346,.046),walnut)
        for i in range(3):
            y = .057+.116*i
            b((0,y,side*.19),(.824,.106,.027),oak,phase=.32*i)
            b((side*.399,y,0),(.026,.106,.349),oak,phase=-.27*i)
    b((0,.026,0),(.78,.034,.35),walnut)
    if m.far: return
    for side in (-1,1):
        for end in (-1,1):
            for y in (.057,.173,.289):
                z = end*.203
                m.lathe([(-.002,.008),(.002,.008),(.002,0)],iron,5,(side*.364,y,z),'z')


def utility(m):
    b = m.block
    coating = METAL,(.106,.189,.218)
    b((0,.054,0),(.50,.108,.41),iron,.028)
    b((0,.576,-.018),(.475,.981,.378),coating,.027,.009)
    b((0,.566,.174),(.431,.90,.039),coating,.016)
    b((0,1.085,0),(.52,.07,.43),steel,.026,.008)
    b((.157,.565,.199),(.038,.133,.032),iron,.009)
    if m.far: return
    for y in (.243,.868):
        b((-.217,y,.186),(.026,.087,.031),steel)
    for i in range(6):
        b((0,.189+.033*i,.195),(.336,.018,.018),iron,tilt=.32)
    b((0,.804,.196),(.183,.146,.011),cream)
    b((0,.804,.204),(.106,.106,.009),brass)
    b((0,.818,.209),(.014,.047,.008),black)
    b((0,.777,.209),(.014,.014,.008),black)


def street_metal(m,kind):
    distant = m.far
    vertices,indices = m.vertices,m.faces
    post_finish = METAL,(.062,.061,.06)
    teal = METAL,(.008,.105,.13)
    ivory = SATIN,(.5,.46,.4)
    dark = METAL,(.022,.028,.03)
    silver = SATIN,(.25,.23,.20)
    gold = METAL,(.36,.18,.036)

    def box(x,y,z,w,h,d,color):
        m.block((x,y,z),(w,h,d),color)

    def turned(profile,color,segments=8,z=0,stretch=1):
        m.lathe(profile,color,min(segments,6) if distant else segments,(0,0,z),stretch=stretch)

    if kind == 'lamp':
        post = [(0,.17),(.10,.17),(.16,.12),(.63,.105),(.76,.071),(3.43,.048)]
        if not distant:
            post[3:3] = [(.52,.105),(.55,.126),(.60,.126)]
            turned([(3.26,.051),(3.28,.074),(3.35,.074),(3.38,.05)],silver)
            box(0,.326,.119,.10,.20,.02,dark)
        turned(post,post_finish)
        # Sweep a round tube from upright into the overhanging arm.
        elbow = m.chart()
        for j in range(6):
            base = len(vertices)
            for k in range(5):
                angle = min(k,3)*pi/6
                for edge in (j,j+1):
                    a = edge*pi/3
                    nx,ny,nz = cos(a),-sin(a)*sin(angle),sin(a)*cos(angle)
                    y = 3.43+.4*sin(angle)
                    z = .4*(1-cos(angle)) if k < 4 else 1.03
                    vertices.append((.048*nx,y+.048*ny,z+.048*nz,nx,ny,nz,0,0,*post_finish[1],METAL,
                                     elbow,edge*.048,.4*angle+max(0,z-.4)))
                if k:
                    i = base+k*2
                    indices.extend((i-2,i,i+1,i-2,i+1,i-1))
        turned([(3.68,0),(3.68,.145),(3.76,.165),(3.86,.125),(3.89,0)],post_finish,10,1.085,1.92)
        return
    if kind == 'meter':
        turned([(0,.076),(.08,.07),(.13,.036),(1.04,.03)],post_finish)
        turned([(1,.03),(1.065,.104),(1.21,.117),(1.28,.096),(1.32,.052),(1.32,0)],silver,10,0,.68)
        box(0,1.204,.073,.15,.097,.022,dark)
        if not distant:
            box(0,1.218,.086,.117,.045,.009,ivory)
            box(0,1.217,.092,.012,.046,.006,red)
            box(0,1.109,.079,.075,.018,.018,dark)
            box(0,1.065,.071,.032,.048,.045,post_finish)
        return
    if kind == 'news':
        box(0,.046,0,.49,.092,.39,dark)
        box(0,.30,0,.32,.5,.28,post_finish)
        box(0,.789,0,.548,.585,.427,gold)
        box(0,1.089,0,.57,.047,.47,gold)
        box(0,.748,.218,.476,.392,.032,dark)
        box(0,.756,.237,.385,.31,.006,ivory)
        if not distant:
            box(0,.872,.241,.338,.036,.002,(SATIN,dark[1]))
            box(-.081,.781,.241,.155,.094,.002,(SATIN,post_finish[1]))
            for x in (-.122,-.04,.04,.122):
                for i in range(3 if x < 0 else 8):
                    box(x,.629+i*.028,.241,.067,.009,.002,(SATIN,post_finish[1]))
            box(.171,1.008,.218,.107,.079,.031,post_finish)
            box(.171,1.02,.235,.066,.015,.006,dark)
            box(-.076,1,.231,.22,.036,.038,silver)
        return
    assert kind == 'stop'
    box(0,.02,0,.19,.04,.19,post_finish)
    box(0,.11,0,.103,.15,.103,post_finish)
    box(0,1.00,0,.061,1.97,.061,post_finish)
    box(0,2.24,0,.46,.54,.046,post_finish)
    box(0,2.24,0,.433,.513,.05,teal)
    box(0,2.26,0,.279,.283,.054,ivory)
    box(0,2.306,0,.231,.107,.058,teal)
    for x in [-.09,.09]:
        box(x,2.104,0,.043,.05,.058,ivory)
        box(x,2.176,0,.038,.033,.058,teal)
    box(0,2.376,0,.124,.015,.058,teal)



FITTINGS = {'sofa':sofa, 'bench':bench, 'table':table, 'bin':litter_bin, 'counter':counter,
            'booth':booth, 'cabinet':cabinet, 'desk':desk, 'phone':phone, 'hydrant':hydrant,
            'utility':utility, 'crate':crate}
