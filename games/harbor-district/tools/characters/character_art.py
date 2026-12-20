"""Build the Harbor cast in the canonical Mixamo bind pose."""
from math import sin, cos, pi

import numpy as np

from hands import hands
from heads import NECK_CUT, fitted
from atlas import packed
from outfits import paint
from shoes import shoes


def mix(a, b, t):
    return {a:1-t, b:t}


def jacket_u(across,closure):
    """Align the zip or button line while keeping both side seams in the panel."""
    return closure+across*(closure if across<0 else 1-closure)


def lerp(a, b, t):
    return a*(1-t)+b*t


class Mesh:
    def __init__(self, appearance):
        self.appearance = appearance
        self.points, self.faces, self.uv = [], [], []
        self.names, self.weights, self.seams = [], [], []

    def vertex(self, point, panel, u, v, skin):
        if isinstance(skin,str):
            skin={skin:1.}
        ids=list(skin)
        self.names.append(ids+[ids[0]]*(4-len(ids)))
        self.weights.append(list(skin.values())+[0.]*(4-len(ids)))
        self.points.append(point)
        self.uv.append(packed(panel,u,v,self.appearance))
        return len(self.points)-1

    def emit(self, panel, points, triangles, uv, skins, seams=()):
        first=len(self.points)
        for point,(u,v),skin in zip(points,uv,skins,strict=True):
            self.vertex(point,panel,u,v,skin)
        self.faces.extend(np.asarray(triangles)+first)
        self.seams.extend((first+a,first+b) for a,b in seams)

    def join_paths(self,strips,direction,caps):
        """Stitch adjacent garment paths of different lengths and close the ends."""
        def triangle(a,b,c):
            self.faces.append((a,b,c) if direction>0 else (a,c,b))

        for left,right in zip(strips,strips[1:]):
            i=j=0
            while i+1<len(left) or j+1<len(right):
                # Prefer the short diagonal. A single vertex can end
                # several folds without carrying them around the limb.
                a,b=left[i][1],right[j][1]
                if j+1==len(right) or (i+1<len(left) and
                        abs(left[i+1][0]-right[j][0])<abs(right[j+1][0]-left[i][0])):
                    i+=1
                    triangle(a,left[i][1],b)
                else:
                    j+=1
                    triangle(a,right[j][1],b)

        for end,cap in zip((0,-1),caps,strict=True):
            for left,right in zip(strips,strips[1:]):
                a,b=left[end][1],right[end][1]
                if end==0:
                    triangle(cap,a,b)
                else:
                    triangle(cap,b,a)

    def head(self, appearance, head, neck, scale):
        raw,positions,triangles,face_uv,head_mix=fitted(appearance,head,scale)
        copies,original={},{}
        for tri in triangles:
            us=face_uv[tri,0]
            if appearance!="player" and np.ptp(us)>.55:
                # Duplicate the rear sagittal seam without splitting the lighting.
                right=raw[tri,0].sum()>0
                edge=(abs(raw[tri,0])<1e-5)&(raw[tri,2]<.043)
                us=np.where(edge,1. if right else 0.,us)
                if np.ptp(us)>.55:
                    raise ValueError(f"{appearance}: head triangle crosses the atlas seam")
            indices=[]
            for src,u in zip(tri,us):
                key=(int(src),round(float(u),6))
                if key not in copies:
                    idx=self.vertex(positions[src],"face",u,face_uv[src,1],mix("Neck","Head",head_mix[src]))
                    copies[key]=idx
                    if src in original:
                        self.seams.append((original[src],idx))
                    else:
                        original[src]=idx
                indices.append(copies[key])
            self.faces.append(indices)

        # Extend the actual cut rim to the neckline. Each coincident vertex
        # on the two pattern boundaries follows the same joint at the jaw.
        rim=np.flatnonzero(raw[:,1]==NECK_CUT)
        angle=np.arctan2(raw[rim,0],raw[rim,2]+.005)
        rim=rim[np.argsort(angle)]
        bands=[]
        for src in rim:
            delta=positions[src]-head
            # Narrow below the jaw, then spread toward the clavicles.
            # The last ring is tucked inside the neckline all around.
            base=neck+np.array((delta[0]*1.32,-.030*scale,delta[2]+.009*scale))
            middle=lerp(positions[src],base,.48)
            middle[0]=head[0]+delta[0]*.97
            u=abs(raw[src,0])/.09 if appearance=="player" else raw[src,0]/.18+.5
            top=self.vertex(positions[src],"skin",u,0,"Neck")
            mid=self.vertex(middle,"skin",u,.48,mix("Spine2","Neck",.82))
            low=self.vertex(base,"skin",u,1,mix("Spine2","Neck",.30))
            self.seams.append((original[src],top))
            bands.append((top,mid,low))
        for left,right in zip(bands,bands[1:]+bands[:1]):
            for a,b,c,d in zip(left,left[1:],right,right[1:]):
                self.faces.extend(((b,d,c),(b,c,a)))

    def finish(self):
        points=np.asarray(self.points)
        idx=np.asarray(self.faces)
        a,b,c=points[idx].transpose(1,0,2)
        normal=np.cross(b-a,c-a)
        normals=np.zeros_like(points)
        for i in range(3):
            np.add.at(normals,idx[:,i],normal)
        for a,b in self.seams:
            normals[a]=normals[b]=normals[a]+normals[b]
        lengths=np.linalg.norm(normals,axis=1)
        if not np.all(lengths>0):
            raise ValueError("Unreferenced or degenerate mesh vertices")
        return (points,normals/lengths[:,None],idx.ravel(),np.asarray(self.uv),
                np.asarray(self.names),np.asarray(self.weights))


class Jacket:
    """Draft the positive X half once. Share the centre and reverse reflected faces."""

    def __init__(self,mesh,closure):
        self.mesh=mesh
        self.closure=closure
        self.opposite={}
        self.first_face=len(mesh.faces)
        self.first_seam=len(mesh.seams)

    def vertex(self,point,panel,across,v,skin):
        # Both player torso panels run from the centre to the side seam.
        if self.mesh.appearance=="player":
            u=other=across
        elif panel=="coatFront":
            u=jacket_u(across,self.closure)
            other=jacket_u(-across,self.closure)
        elif panel=="coatBack":
            u,other=.5-.5*across,.5+.5*across
        else:
            u=other=across
        idx=self.mesh.vertex(point,panel,u,v,skin)
        if point[0]==0:
            self.opposite[idx]=idx
        else:
            if isinstance(skin,str):
                skin=skin.replace("Left","Right")
            else:
                skin={k.replace("Left","Right"):w for k,w in skin.items()}
            self.opposite[idx]=self.mesh.vertex(point*(-1,1,1),panel,other,v,skin)
        return idx

    def mirror(self):
        other=self.opposite
        self.mesh.faces.extend((other[a],other[c],other[b])
                               for a,b,c in self.mesh.faces[self.first_face:])
        self.mesh.seams.extend((other[a],other[b]) for a,b in self.mesh.seams[self.first_seam:])

    def flip(self,a,b):
        """Exchange the diagonal of two adjacent triangles, keeping their winding."""
        faces=self.mesh.faces
        adjacent={}
        for i in range(self.first_face,len(faces)):
            tri=faces[i]
            if a in tri and b in tri:
                j=tri.index(a)
                following,previous=tri[(j+1)%3],tri[(j+2)%3]
                if following==b:
                    adjacent[a,b]=(i,previous)
                else:
                    adjacent[b,a]=(i,following)
        first,c=adjacent[a,b]
        second,d=adjacent[b,a]
        faces[first]=(a,d,c)
        faces[second]=(b,c,d)

    def bridge(self,lower,upper,back=False,dart=None):
        """Repeated indices end a dart where the two paths have different lengths."""
        if dart is not None:
            def repeat(row):
                return row[:dart+1]+row[dart:]
            if len(lower)<len(upper):
                lower=repeat(lower)
            else:
                upper=repeat(upper)
        assert len(lower)==len(upper)
        if back:
            lower,upper=upper,lower
        for a,b,c,d in zip(lower,lower[1:],upper[1:],upper):
            if a!=b:
                self.mesh.faces.append((a,b,c))
            if c!=d:
                self.mesh.faces.append((a,c,d))

    def cap(self,front,back,point,v,skin,top=False):
        for panel,row in (("coatFront",front),("coatBack",back)):
            center=self.vertex(point,panel,0,v,skin)
            if top==(panel=="coatBack"):
                row=row[::-1]
            for a,b in zip(row,row[1:]):
                self.mesh.faces.append((center,a,b))


# Half-widths on the cropped front artwork, measured from the fastener to
# the side seam. Follow the opening upwards, then the two edges of the fold.
# The red zip stays closed and the lower edge of its ribbing curves upwards.
#             zip at v=.36/.29/.19   notch (u,v)    tip (u,v)    neck   outer
COLLARS={
    "player": ((.058,.080,.125), (.239,.126), (.538,.169), .256,.477),
    "woman":  ((.025,.042,.148), (.267,.120), (.559,.157), .253,.490),
    "local":  ((.025,.032,.122), (.241,.139), (.545,.168), .259,.483),
    "street": ((.026,.026,.026), (.034,.135), (.320,.111), .038,.414),
}


def jacket_yoke(coat,rim,hips,scale,chest,neck,appearance):
    """Run edges up the shirt opening, around the collar points and over the rim."""
    opening,(notch,nv),(tip,tv),inside,outside=COLLARS[appearance]
    band=appearance=="street"
    # The bomber has a slim zip facing and a short, flat lapel.
    relief=3 if appearance=="player" else 12 if band else 22
    lapel_depth=111 if appearance=="player" else 137
    # Each front landmark is (x,y,z) in bind millimetres and (across,v)
    # on the half pattern. The second row folds forward of the chest.
    # The last row turns back inside the neck, leaving the throat open.
    rows=[
        (chest,0,.19,1,None,
         [(0,357,102,0,.185),(opening[2]*211,359,99+relief,opening[2],.19),
          (59,359,98,.276,.206),(113,350,84,.54,.23),(144,368,62,.68,.193),
          (177,391,54,.85,.155),(210,376,-30,1,.19)],
         [(0,394,-139),(77,397,-133),(141,398,-115),(184,399,-84)]),
        (lerp(chest,neck,.44),.06,.12,1,1,
         [(0,395,100 if band else 76,0,.112),(notch*215,398,96+relief,notch,nv),
          (68,410,113,tip,tv) if band else (115,373,lapel_depth,tip,tv),
          (136,415,62,.64,.105),(153,433,32,.74,.092),(166,441,-36,.81,.106)],
         [(0,429,-148),(84,432,-132),(142,441,-94)]),
        (neck,.18,.074,3,None,
         [(0,426,85 if band else 51,0,.046),(inside*207,435,78+relief,inside,.056),
          (99,441,87,outside,.055),(112,448,27,.544,.066),
          (123,458,-40,.63,.064)],
         [(0,461,-144),(67,462,-128),(110,460,-88)]),
        (neck,.40,.032,None,None,
         [(0,442,70 if band else 41,0,.02),(inside*197,461,76,inside,.019),
          (79,482,54,outside-.035,.018),(89,497,5,outside,.019),
          (93,504,-40,outside+.045,.02)],
         [(0,512,-130),(48,511,-118),(82,509,-84)]),
        (neck,.44,.006,None,None,
         [(0,451,25,0,.002),(inside*174,460,31,inside,0),(60,474,13,outside-.035,0),
          (72,491,-11,outside,0),(76,500,-40,outside+.045,0)],
         [(0,508,-106),(38,507,-98),(65,504,-75)])]
    front,back=rim
    lapel=[]
    for width,blend,bv,front_dart,back_dart,pattern,rear in rows:
        skin=mix("Spine2","Neck",blend)
        def position(x,y,z):
            return hips+np.array((min(x*width,250 if appearance=="player" else 236),y,z*width))*scale*.001

        f=[coat.vertex(position(x,y,z),"coatFront",u,v,skin) for x,y,z,u,v in pattern]
        b=[coat.vertex(position(x,y,z),"coatBack",j/len(rear)*min(1,width*pattern[-1][0]/185),bv,skin)
           for j,(x,y,z) in enumerate([*rear,pattern[-1][:3]])]
        coat.mesh.seams.append((f[-1],b[-1]))
        coat.bridge(front,f,dart=front_dart)
        coat.bridge(back,b,back=True,dart=back_dart)
        lapel.append(f)
        front,back=f,b
    # Carry the notch directly to the raised rim across the intermediate row.
    coat.flip(lapel[2][1],lapel[2][2])
    coat.cap(front,back,hips+np.array((0,.445,-.044))*scale,.04,skin,top=True)


def jacket(mesh,appearance,joints,scale,chest,waist,hem,sleeve,trim):
    """Build the jacket torso, its trim and full sleeves as a single outfit."""
    hips=joints["Hips"]
    closure={"player":.515,"street":.497,"woman":.486,"local":.49}[appearance]
    torso_start=len(mesh.points)
    coat=Jacket(mesh,closure)
    opening=COLLARS[appearance][0]
    rim=None
    for y,w,d,z,v,skin in [
        (hem,.177,.135,.002,1,"Hips"), (hem+.011,.179,.137,.002,.98,"Hips"),
        (hem+.038,.176,.134,.002,.91,"Hips"), (hem+.056,.186,.142,.004,.88,"Hips"),
        (.080,.177,.123,.004,.73,mix("Hips","Spine",.78)),
        (.149,.179,.121,.006,.60,mix("Spine","Spine1",.58)),
        (.213,.183,.124,.005,.48,mix("Spine1","Spine2",.22)),
        (.275,.193,.133,.000,.36,"Spine2"), (.315,.194,.132,-.010,.29,"Spine2")]:
        size=lerp(waist,chest,min(1,abs(y-.145)/.145))
        center=hips+scale*np.array((0,y,z))
        if appearance=="player":
            # Broad upper chest tapering to a fitted waistband.
            size=np.interp(y,[hem,hem+.056,.080,.149,.275,.315],
                           [1.13,1.10,waist,1.14,1.30,chest])
        width,depth=w*size*scale,d*size*scale
        front_depth=depth
        zip_depth=depth*1.052
        if appearance=="player":
            # Fit width and profile separately. A narrow waist seen from the
            # front still needs a straight zip and a full back in profile.
            levels=[hem,hem+.056,.080,.149,.213,.275,.315]
            front_depth=scale*(np.interp(y,levels,[.181,.178,.174,.171,.165,.152,.142])-z)
            depth=scale*(np.interp(y,levels,[.147,.151,.153,.153,.154,.155,.152])+z)
            zip_depth=front_depth+.003*scale
        lip=np.interp(v,[.29,.36,.48],[opening[1],opening[0],.025])
        front=[coat.vertex(center+(0,0,front_depth),"coatFront",0,v,skin),
               coat.vertex(center+(width*lip,0,zip_depth),"coatFront",lip,v,skin)]
        back=[coat.vertex(center+(0,0,-depth),"coatBack",0,v,skin)]
        for step in range(1,5):
            angle=step*pi/8
            x=width*sin(angle)
            dz=depth*cos(angle) if step<4 else 0
            front_z=front_depth*cos(angle) if step<4 else 0
            front.append(coat.vertex(center+(x,0,front_z),"coatFront",sin(angle),v,skin))
            back.append(coat.vertex(center+(x,0,-dz),"coatBack",.72*sin(angle)+.07*step,v,skin))
        mesh.seams.append((front[-1],back[-1]))
        if rim:
            coat.bridge(rim[0],front)
            coat.bridge(rim[1],back,back=True)
        else:
            coat.cap(front,back,center,1,"Hips")
        rim=front,back
    jacket_yoke(coat,rim,hips,scale,chest,trim,appearance)
    if appearance=="player":
        # Roll the shoulder line into the collar. The sleeve cap overlaps
        # the outer yoke and the raised back hem clears the pocket flaps.
        for point in mesh.points[torso_start:]:
            x,y,z=(point-hips)/scale
            outer=np.clip((abs(x)-.105)/.115,0,1)
            upper=np.clip((y-.21)/.15,0,1)
            point[2]-=.021*scale*outer*upper
            point[1]-=.012*scale*outer*upper
            # Ease the armhole inside the cap, especially behind the sleeve.
            point[0]-=np.sign(x)*scale*.022*outer*upper*np.clip((y-.315)/.055,0,1)
            if y>.315:
                if z<0:
                    # Ease the back into the upright collar at the nape.
                    point[2]+=scale*(-z)*np.interp(y,[.315,.394,.43,.46,.51],
                                                   [0,.20,.25,.23,.13])
                    point[1]+=scale*.018*np.clip((y-.43)/.08,0,1)
                else:
                    point[2]-=scale*z*np.interp(y,[.315,.36,.41,.47],[0,.06,.12,.08])
            drop=np.clip((hem+.105-y)/.105,0,1)
            point[1]-=scale*drop*(.002+.16*z)
    jacket_sleeve(coat,joints,scale,sleeve,trim)
    coat.mirror()


# Longitudinal paths in eighths of a turn from the underarm, through the
# front of the elbow to the outer arm and back. Each pair gives thousandths
# of arm length and a radius in mm. Folds end on neighbouring paths instead
# of wrapping a full ridge around the sleeve.
SLEEVE=[
    [(292,55),(471,44),(598,55),(889,46)],
    [(334,56),(439,54),(492,42),(572,56),(874,48)],
    [(272,60),(407,60),(467,45),(537,55),(782,45),(884,51)],
    [(176,65),(392,53),(491,60),(560,46),(809,44),(898,48)],
    [(201,61),(434,51),(522,62),(798,41),(880,54)],
    [(181,65),(452,58),(562,51),(821,41),(893,51)],
    [(305,59),(489,63),(594,54),(828,45),(882,49)],
    [(342,54),(498,56),(664,51),(891,47)],
]


# Length along the arm in thousandths, then half width and depth in mm.
# Keep the fabric smooth over the bend and let the paint carry the folds.
BOMBER_SLEEVE=[
    (-71,37,52), (67,73,87), (176,65,84), (325,56,70),
    (465,50,59), (563,49,58), (753,51,58), (927,49,54), (1012,39,39)]


def jacket_sleeve(coat,joints,scale,fullness,trim):
    """Fit one sleeve between the shoulder cap and the ribbed cuff."""
    upper,lower,hand="LeftArm","LeftForeArm","LeftHand"
    a,b,c=[joints[k] for k in (upper,lower,hand)]
    strips=[]
    caps=[]
    player=coat.mesh.appearance=="player"
    # Blend the cap back onto the elbow path without widening the cuff.
    offset=-.003 if player else .030
    for column in range(len(SLEEVE)+1):
        u=column/len(SLEEVE)
        angle=2*pi*(u%1)
        strip=[]
        profile=BOMBER_SLEEVE
        if not player:
            path=SLEEVE[column%len(SLEEVE)]
            profile=[(-71,38,46),(48,68,68),*((t,r,r) for t,r in path),
                     (910,42,46),(1012,37,39)]
        for station,radius,depth in profile:
            t=station*.001
            center=lerp(a,b,t*2) if t<.5 else lerp(b,c,t*2-1)
            lift=np.interp(t,[-.071,.048,.25,.50,.90],[.002,.016,.010,.009,0])
            center=center+scale*np.array((0,lift,offset*max(0,1-t/.40)))
            if t<.12:
                skin=mix("LeftShoulder",upper,max(0,(t+.10)/.22))
            elif t<.41:
                skin=upper
            elif t<.59:
                skin=mix(upper,lower,(t-.41)/.18)
            else:
                skin=lower
            fit=lerp(fullness,trim,np.clip((t-.85)/.16,0,1))
            point=center+np.array((0,-radius*cos(angle),depth*sin(angle)))*scale*fit*.001
            v=(t+.071)/1.083
            idx=coat.vertex(point,"arm",u,v,skin)
            if column==0 and station in (-71,1012):
                caps.append(coat.vertex(center,"arm",.5,v,skin))
            strip.append((t,idx))
        strips.append(strip)
    for (_,first),(_,last) in zip(strips[0],strips[-1],strict=True):
        coat.mesh.seams.append((first,last))
    coat.mesh.join_paths(strips,1,caps)


# Follow the grain from waistband to shoe. Each path has its own turning
# points. The back can compress at the knee while the front stays taut.
# Values are thousandths of leg length, then millimetres from the body
# centre and forward from the leg bones, in the player's bind pose.
INSEAM=[(150,0,6),(216,4,0),(357,10,3),(474,15,12),(533,22,4),
        (600,12,-4),(744,10,-8),(846,21,4),(905,5,16),(970,8,2),(1000,10,2)]
OUTSEAM=[(-90,148,8),(-12,169,9),(56,186,3),(136,198,-10),(228,197,-4),
         (379,183,6),(438,184,19),(487,162,9),(525,186,-3),(594,162,-12),
         (718,170,-14),(819,156,3),(879,179,12),(921,168,0),(949,184,-5),
         (982,163,1),(1007,162,-2)]
FRONT=[
    [(-90,0,95),(-15,0,122),(60,0,118),(119,0,81)]+INSEAM,
    [(-90,56,89),(-15,56,115),(69,49,116),(151,29,100),(223,28,92),
     (371,31,76),(461,41,75),(512,37,83),(557,42,55),(609,35,62),
     (803,29,63),(858,34,81),(926,24,66),(966,31,83),(996,33,69)],
    [(-90,108,70),(-15,108,96),(76,100,115),(154,91,129),(249,98,115),
     (405,104,96),(492,98,104),(527,92,99),(552,89,80),(669,84,86),(802,91,70),
     (890,85,99),(928,92,79),(955,85,106),(987,84,92)],
    [(-90,139,43),(-15,152,62),(64,155,83),(140,162,89),(268,161,75),
     (399,153,67),(458,150,81),(509,142,58),(562,148,74),(668,141,54),
     (833,136,68),(907,153,81),(947,141,57),(975,143,77),(997,138,63)],
    OUTSEAM]
BACK=[
    [(-90,0,-91),(-15,0,-111),(66,0,-121),(117,0,-83)]+INSEAM,
    [(-90,55,-86),(-15,54,-109),(77,54,-118),(155,37,-100),(243,36,-80),
     (408,34,-66),(482,48,-49),(504,44,-71),(544,39,-60),(669,31,-80),
     (841,42,-64),(904,32,-83),(954,27,-66),(1000,34,-69)],
    [(-90,108,-68),(-15,109,-93),(84,102,-118),(168,89,-116),(276,96,-101),
     (407,96,-88),(462,87,-97),(497,98,-65),(534,99,-85),(623,92,-101),
     (675,94,-107),(729,86,-95),(825,93,-78),(879,101,-91),(944,83,-80),(982,89,-98),(1010,84,-92)],
    [(-90,137,-39),(-15,150,-57),(85,151,-86),(172,155,-89),(279,151,-77),
     (412,138,-76),(476,143,-54),(517,151,-72),(582,137,-67),(702,149,-75),
     (839,133,-61),(897,151,-75),(941,146,-58),(986,139,-76),(1005,137,-65)],
    OUTSEAM]


# Straight work trousers. Long uninterrupted planes over the shin, a
# shallow bend at the knee and a single break over the trainer.
WORK_INNER=[(150,0,6),(226,5,0),(473,12,4),(545,13,-4),(830,5,0),(1000,5,2)]
WORK_OUTER=[(-90,148,8),(-12,171,9),(62,188,3),(158,198,-8),(354,191,0),
            (467,184,8),(531,187,-2),(674,195,-7),(875,198,5),(957,199,0),(1000,193,-3)]
WORK_FRONT=[
    FRONT[0][:4]+WORK_INNER,
    FRONT[1][:5]+[(430,35,78),(505,36,82),(612,34,72),(900,28,82),(1000,30,89)],
    FRONT[2][:5]+[(433,97,99),(494,95,104),(586,94,90),(865,94,97),
                  (925,94,112),(1000,94,105)],
    FRONT[3][:5]+[(460,153,76),(558,151,69),(890,161,78),(1000,159,85)],
    WORK_OUTER]
WORK_BACK=[
    BACK[0][:4]+WORK_INNER,
    BACK[1][:5]+[(454,35,-73),(515,37,-64),(645,33,-81),(920,29,-79),(1000,31,-78)],
    BACK[2][:5]+[(430,96,-96),(494,96,-83),(564,97,-96),(726,94,-102),
                 (895,94,-92),(1000,94,-95)],
    BACK[3][:5]+[(469,150,-68),(523,152,-61),(727,161,-75),(1000,157,-74)],
    WORK_OUTER]


def trousers(mesh,joints,scale,chest,cut):
    """Triangulate neighbouring paths across the front and back patterns."""
    front,back=(WORK_FRONT,WORK_BACK) if mesh.appearance=="player" else (FRONT,BACK)
    joins={}
    pelvis=joints["LeftUpLeg"]
    for side,prefix in [(-1,"Right"),(1,"Left")]:
        thigh,shin=prefix+"UpLeg",prefix+"Leg"
        hip,knee,ankle=[joints[k] for k in (thigh,shin,prefix+"Foot")]
        # Set the cuff centre below the ankle so its front overlaps the
        # tongue while the heel still clears the rubber outsole.
        drop=.030*scale if mesh.appearance=="player" else 0.
        cuff_center=ankle-np.array((0,drop,0))
        for panel,paths,facing in [("legFront",front,1),("legBack",back,-1)]:
            # From the fly to the outer seam on each half of the atlas.
            direction=side*facing
            strips=[]
            for column,path in enumerate(paths):
                strip=[]
                for height,x,z in path:
                    t=height*.001
                    # Let one cuff settle a little lower. Shift the knee
                    # pinch on the opposite leg without moving the joint.
                    if side<0 and .35<t<.90:
                        t+=.013*(column-2)*(.6 if t<.61 else -.5)
                    center=lerp(hip,knee,t*2) if t<.5 else lerp(knee,ankle,t*2-1)
                    if column==0 and height<=150:
                        center=lerp(pelvis,joints["LeftLeg"],t*2)
                        skin="Hips"
                    elif t<.19:
                        skin=mix("Hips",thigh,max(0,(t-.015)/.175))
                    elif t<.41:
                        skin=thigh
                    elif t<.59:
                        skin=mix(thigh,shin,(t-.41)/.18)
                    else:
                        skin=shin

                    seat=np.clip((.22-t)/.17,0,1)
                    size=lerp(cut/1.26,chest/1.19,seat)
                    # Keep both cuffs centred on their ankles as the fit changes.
                    pivot=(1-seat)*abs(hip[0])
                    width=max(0,pivot+(x*.001*scale-pivot)*size) if x else 0.
                    point=np.array((side*width,center[1],center[2]+z*.001*scale*size))
                    if mesh.appearance=="player":
                        # Narrow the knee gradually along each path. The
                        # lower leg opens back out over the shoe.
                        taper=np.interp(t,[.25,.44,.53,.73],[0,.16,.18,0])
                        point[0]+=taper*(side*.100*scale-point[0])
                        point[2]+=taper*.45*(center[2]-point[2])
                        # Ease the last part of the shin into the sloped hem.
                        point[1]+=np.clip((t-.80)/.20,0,1)*(.18*(point[2]-ankle[2])-drop)
                    if mesh.appearance=="player":
                        # Both legs use the same inseam-to-outseam strip.
                        # Register the belt, flap, pocket bottom, knee and cuff.
                        u=lerp((.012,.21,.50,.79,.992)[column],
                               (0,.26,.50,.76,.992)[column],seat)
                        v=np.interp(t,[-.09,-.015,.022,.164,.50,1],
                                      [0,.045,.085,.244,.545,.994])
                    else:
                        across=lerp((.008,.104,.25,.397,.492)[column],
                                    (.003,.155,.296,.414,.492)[column],seat)
                        u=.5+direction*across
                        v=np.interp(t,[-.09,.052,.22,.50,1.01],[0,.103,.33,.54,1])
                    idx=mesh.vertex(point,panel,u,v,skin)
                    if column in (0,4):
                        key=tuple(point)
                        if key in joins:
                            mesh.seams.append((joins[key],idx))
                        else:
                            joins[key]=idx
                    strip.append((t,idx))
                strips.append(strip)

            waist=np.array((0,pelvis[1]+.18*(pelvis[1]-joints["LeftLeg"][1]),pelvis[2]))
            middle=.5 if mesh.appearance=="player" else .5+direction*.25
            caps=[mesh.vertex(waist,panel,middle,0,"Hips"),
                  mesh.vertex(cuff_center,panel,middle,1,shin)]
            mesh.join_paths(strips,direction,caps)


def make(appearance, joints, out, *, with_texture=True):
    """Return world-space bind vertices, normals, indices, UVs and four skin slots."""
    if with_texture:
        paint(appearance,out)
    mesh=Mesh(appearance)
    hips,neck,head=[joints[k] for k in ("Hips","Neck","Head")]
    scale=(head[1]-hips[1])/.5565

    chest,waist,hem,sleeve,trim,cut={
        "player":(1.32,1.05,-.042,1.,1.,1.26),
        "street":(1.14,1.10,-.054,1.28,.99,1.30),
        "woman":(1.00,.92,-.030,1.04,.88,1.06),
        "local":(1.23,1.28,-.105,1.32,1.10,1.25),
    }[appearance]
    jacket(mesh,appearance,joints,scale,chest,waist,hem,sleeve,trim)
    mesh.head(appearance,head,neck,scale)

    trousers(mesh,joints,scale,1.19 if appearance=="player" else chest,cut)
    hands(appearance,joints,scale,lambda *args:mesh.emit("hand",*args))
    shoes(appearance,joints,scale,mesh.emit)
    return mesh.finish()
