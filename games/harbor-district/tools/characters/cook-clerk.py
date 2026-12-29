"""Cook the night clerk from centimetre sections and a hand-pixeled 64² atlas."""
from pathlib import Path
import numpy as np

from pixel_glb import write_glb
from wardrobe_rig import Rig
import usd_format

GAME = Path(__file__).resolve().parents[2]
ART = GAME / 'art/characters/clerk'


def sample(x, y):
    """Centre of a single texel for small solid facets."""
    return x + .5, y + .5


def swatch(row, shade):
    return sample(52 + shade, 38 + row)


def mix(a, b, t):
    return (a, b, t)


def box(u, v, r, b):
    return [(u, v), (u, b), (r, b), (r, v)]


class Body:
    def __init__(self):
        self.vertices = {}
        self.normals = []
        self.faces = []

    def face(self, points, uv, skin, *, flip=False, group=None):
        # Split normals across planes, but share them down the length of a limb.
        points = np.asarray(points, dtype=float)
        if isinstance(uv, tuple):
            uv = [uv] * len(points)
        if not isinstance(skin, list):
            skin = [skin] * len(points)
        normal = np.cross(points[2] - points[0], points[-1] - points[1])
        if flip:
            normal *= -1
        ids = []
        if group is None:
            group = len(self.faces)
        for p, st, joint in zip(points, uv, skin, strict=True):
            key = tuple(p), st, joint, group
            if key not in self.vertices:
                self.vertices[key] = len(self.vertices)
                self.normals.append(np.zeros(3))
            i = self.vertices[key]
            self.normals[i] += normal
            ids.append(i)
        if flip:
            ids.reverse()
        for i in range(1, len(ids)-1):
            self.faces.append((ids[0], ids[i], ids[i+1]))

    def strip(self, top, bottom, spans, v, end, a, b, *, flip=False, group=None):
        """Join clockwise sections with UV edges on whole pixel boundaries."""
        for i, (u, r) in enumerate(spans):
            j = (i+1) % len(top)
            pts = [top[i], bottom[i], bottom[j], top[j]]
            self.face(pts, box(u, v, r, end), [a, b, b, a], flip=flip,
                      group=None if group is None else (group, i))

    def mesh(self):
        points, uv, skin, _ = zip(*self.vertices)
        bones, weights = [], []
        for joint in skin:
            a, b, t = (joint, None, 0) if isinstance(joint, str) else joint
            bones.append([a, b, None, None])
            weights.append([1-t, t, 0, 0])
        n = np.asarray(self.normals)
        n /= np.linalg.norm(n, axis=1, keepdims=True)
        return (np.asarray(points) * .01, n, np.asarray(self.faces),
                np.asarray(uv) / [64, -64] + [0, 1], bones, np.asarray(weights))


def spans(*columns):
    return list(zip(columns, columns[1:]))


def octagon(y, w, front, back, flat=.69):
    """Clockwise in plan, starting on the left of the front plane."""
    f = w * flat
    a, b = .72*front+.28*back, .28*front+.72*back
    return [(-f,y,front), (f,y,front), (w,y,a), (w,y,b),
            (f,y,back), (-f,y,back), (-w,y,b), (-w,y,a)]


def head(m):
    # The two inner columns carry the bridge and tip. The nose and cheeks
    # occupy the same surface, including the return beneath the nostrils.
    profile = [
        # row, height, half-width, front, back, bridge, jaw lift
        (26,184,   8.5,  8.5, -8.5, 0,   0),
        (32,175.2, 9.5, 10.1, -9.1, 0,   0),
        (36,168.5, 8.7, 10.3, -7.5, 2.9, 0),
        (37,166.8, 8.4, 10.2, -6.5, 3.2, 0),
        (38,165.4, 8.0, 10.5, -5.3, 0,   0),
        (42,159,   5.2, 10.0,  1.5, 0,   3.5)]
    for v,y,w,z,back,nose,lift in profile:
        ring = octagon(y,w,z,back,.73)
        ring = [(x, h + lift*(z-d)/(z-back), d) for x,h,d in ring]
        f = w*.73
        row = [ring[0], (-f*.4,y,z), (-f*.2,y,z+nose),
               (f*.2,y,z+nose), (f*.4,y,z)] + ring[1:]
        if v != 26:
            m.strip(last, row, spans(2,5,6,8,9,12,14,18,20,26,28,32)+[(0,2)],
                    prev,v,'Head','Head',group=('face' if not nose else 'nose'))
        prev, last = v, row
    m.face(ring, swatch(1,2), 'Head', flip=True)
    # Thick, angled ears with a painted inner rim.
    for s in (-1,1):
        outline = [(8.1,174,2.4),(11,174.8,2.1),(12.3,172,1.8),
                   (11.8,168.8,2.2),(9.7,167.3,2.5),(8,168.1,2.6)]
        ear = [(s*x,y,z) for x,y,z in outline]
        m.face(ear, [(32,34),(35,34),(36,36),(36,38),(34,39),(32,38)],
               'Head',flip=s>0)
        back = (s*9.2,171,-1.7)
        for i,p in enumerate(ear):
            m.face([p,ear[i-1],back],swatch(1,[4,6,5,4,3,3][i]),'Head',flip=s>0)

    # The cap sits low over the nape, high on the parting side.
    low = [(-7.3,181,9.7),(6.1,183,9.1),(9.65,173.7,4.7),(9.5,170,-4.5),
           (6.6,167,-8.6),(-6.9,167,-8.6),(-9.45,170,-4.3),(-9.7,174.5,4.7)]
    ridge = [(-8.8,186.5,9.8),(6.5,186.8,9.5),(10.2,185,4.8),(10.1,182,-4.5),
             (6.9,181,-9.6),(-7,181,-9.6),(-10,183,-5),(-10.2,185.5,4)]
    crown = [(-6,190.5,5.6),(5,189.5,5.6),(7,188.5,3),(7,187,-3),
             (4,186,-6.2),(-5.4,186.4,-6.2),(-7,188,-3.3),(-7,190,3.8)]
    lanes = [(32,44),(44,48),(36,42),(42,46)]*2
    m.strip(ridge,low,lanes,30,34,'Head','Head')
    m.strip(crown,ridge,lanes,27,30,'Head','Head')
    for i,point in enumerate(low):
        m.face([point,low[i-1],(0,177,0)],swatch(2,1),'Head')
    m.face(crown,swatch(2,3),'Head')
    # A swept wedge and a single loose, sharply pointed lock.
    for ends in (
        [(-14,182.6,11.8,182.95,10.8),(-9,181.6,12.5,186.7,9.4),
         (-4,181.8,12.3,188.1,8.2),(3.8,182.6,10.3,187.3,7.9),(5,184,9.3,186,7.4)],
        [(-5.4,181.6,11.4,184,11.2),(-4.2,176.8,11.2,184.5,11.4),
         (-2.9,177.6,11.15,184.5,11.3),(-1.3,181.9,11.1,184,11.2)]):
        for i,(x,y,z,h,d) in enumerate(ends):
            row = [(x,h,d),(x,y,z),(x,y+.6,z-3.1)]
            if i:
                m.face([last[0],last[1],row[1],row[0]],box(32+3*i,28,35+3*i,33),'Head')
                m.face([last[1],last[2],row[2],row[1]],swatch(2,1),'Head')
                m.face([last[2],last[0],row[0],row[2]],swatch(2,3),'Head')
            if i in (0,len(ends)-1):
                m.face(row,swatch(2,2),'Head',flip=i==0)
            last = row

def shirt(m):
    chest, waist, hip = 'Spine_2', 'Spine_1', 'Pelvis'
    # Shared vertical landmarks for the shirt, chest opening and loose tie.
    sections = [
        # v, height, radius, front, back, skin
        (0, 157.7,  7.5, 6,  -6.5, chest),
        (2, 153.5, 19.8, 8.8,-9.6, chest),
        (5, 147,   20.1,10.8,-10.7,chest),
        (9, 138.5, 18.7,11.8,-10.2,chest),
        (14,128,   16.4,10.3,-9.5, mix(chest,waist,.5)),
        (19,117.5, 15.3,9.3, -9.1, waist),
        (23,109.5, 16.4,10.3,-10,  mix(waist,hip,.65)),
        (25,105,   16.8,10.5,-10.3,hip),
        (26,103.6, 15.8,10,  -9.9, hip)]
    for v,y,w,z,b,joint in sections:
        ring = octagon(y,w,z,b,.7)
        if v:
            m.strip(last,ring,spans(7,19,23,29,33,45,49)+[(29,23),(3,7)],
                    prev,v,bone,joint,group='shirt' if 2<v<26 else None)
        else:
            m.face(ring,swatch(0,5),joint)
        prev,last,bone = v,ring,joint
    m.face(last,swatch(0,2),hip,flip=True)

    # Neck, underside of the open collar and exposed chest.
    top = octagon(166,5.6,6.6,-4.8)
    base = octagon(155,6.8,7.5,-5.7)
    m.strip(top,base,[(36,43),(43,46),(44,48),(36,39)]*2,34,41,
            mix('Neck','Head',.55),mix('Neck',chest,.75))
    m.face(top,swatch(1,3),mix('Neck','Head',.55))
    levels = [(157.7,5.8,7.7),(153.5,6.6,9.1),(147,3.8,11.1),(142,1.1,11.9)]
    for i,(y,w,z) in enumerate(levels):
        row = [(-w,y,z),(w,y,z)]
        if i:
            m.face([last[0],row[0],row[1],last[1]],box(36,35+2*i,48,37+2*i),chest)
        last = row

    for s in (-1,1):
        # Raised collar stands, folded points, and the two ends of the neckband.
        a,b,c,d,e = [(s*x,y,z) for x,y,z in
                     [(5.9,160,4.2),(7.7,155.2,5.5),(10.7,146.8,11.4),
                      (5.8,151.8,10.9),(3.8,146.6,11.8)]]
        for pts,shade in (([a,d,b],8),([b,d,c],7),([d,e,c],5)):
            m.face(pts,swatch(0,shade),chest,flip=s<0)
        m.face([a,(s*4.6,159.1,-5.6),(s*6.2,155,-6.5),b],swatch(0,6),chest,flip=s>0)
        band = [(s*6.3,152.6,10.4),(s*1.3,143.5,12.2),
                (s*2.7,140.8,12.4),(s*7.2,151.1,10.8)]
        m.face(band,box(48,31,52,36),chest,flip=s<0)
    m.face([(-4.6,159.1,-5.6),(4.6,159.1,-5.6),(6.2,155,-6.5),(-6.2,155,-6.5)],
           box(34,1,44,3),chest)
    # A ridged, tapered tie. The final point hangs clear of the waistband.
    knots = [(26,144,2.95,12.45,0,chest),(28,141.9,2.55,13.3,0,chest),
             (30,138.5,1.68,12.5,0,chest),(33,128,2.1,11,-.35,sections[4][-1]),
             (36,117.5,2.8,10,-.65,waist),(39,109.5,3.45,11,-1,sections[6][-1]),
             (41,104,3.8,11.35,-1,hip)]
    for v,y,w,z,x,bone in knots:
        row = [(x-w,y,z),(x,y,z+.7),(x+w,y,z)]
        if v != 26:
            for i in (0,1):
                m.face([last[i],row[i],row[i+1],last[i+1]],box(48+i*2,prev,50+i*2,v),
                       [joint,bone,bone,joint], group=('tie',i) if v>30 else None)
        prev,last,joint = v,row,bone
    for i in (0,1):
        m.face([last[i],(-.6,99.4,11.4),last[i+1]],swatch(3,2+i),hip)

def arm(m,rig,s):
    side = 'L_' if s>0 else 'R_'
    upper, fore, hand, finger, tip = [side+b for b in
                                    ('UpperArm','ForeArm','Hand','Finger','Finger01')]
    shoulder, elbow, wrist, knuckle, curl = [rig.points[j]*100 for j in
                                            (upper,fore,hand,finger,tip)]
    end = rig.points[side+'Finger0Nub']*100
    # Rings are perpendicular to the arm in elevation. At the hand the
    # flattened pad rolls in towards the palm around the two finger pivots.
    def ring(p,width,depth,tilt):
        return [(p[0]+s*x,p[1]+tilt*x,p[2]+z)
                for x,_,z in octagon(0,width,depth,-depth,.58)]

    shoulder_blend = mix('Bip01_'+side+'Clavicle',upper,.65)
    sleeve = [
        (0, shoulder+(shoulder-elbow)*.14, 4.7,5.8,shoulder_blend),
        (2, shoulder+(elbow-shoulder)*.08, 6.6,7.7,shoulder_blend),
        (10,shoulder+(elbow-shoulder)*.8,  5.6,6.0,upper),
        (12,elbow,                         6.6,6.5,mix(upper,fore,.5)),
        (14,elbow+(wrist-elbow)*.14,       5.9,6.1,mix(upper,fore,.85)),
        (15,elbow+(wrist-elbow)*.19,       6.5,6.7,fore),
        (17,elbow+(wrist-elbow)*.31,       5.3,5.6,fore)]
    uv = [(55,61),(61,63),(63,64),(64,61),(61,55),(55,53),(53,52),(52,55)]
    for v,p,w,d,bone in sleeve:
        row = ring(p,w,d,.38)
        if v:
            m.strip(last,row,uv,prev,v,joint,bone,flip=s<0,
                    group=(side,'cloth') if 2<v<=10 else None)
        else:
            m.face(row,swatch(0,7),bone,flip=s<0)
        prev,last,joint = v,row,bone
    # Turn the rolled cuff inward to the bare arm without a coplanar cap.
    row = ring(p,4.35,4.65,.38)
    m.strip(last,row,uv,16,17,fore,fore,flip=s<0)
    last = row
    for v,p,w,d,t,bone in [
            (28,wrist,2.55,3,.32,mix(fore,hand,.55)),
            (30,wrist+(knuckle-wrist)*.48,3.35,4.35,.28,hand),
            (33,knuckle,3.35,4.2,.1,mix(hand,finger,.38)),
            (35,curl,2.6,3.9,-.26,mix(finger,tip,.45)),
            (38,end+[-s*1.45,.1,0],1.7,3.15,-.6,tip)]:
        row = ring(p,w,d,t)
        m.strip(last,row,uv,prev,v,joint,bone,flip=s<0,group=(side,'skin') if v<=33 else None)
        prev,last,joint = v,row,bone
    m.face(last,swatch(1,3),tip,flip=s>0)
    # Opposed thumb. Its base intersects the palm and remains on the hand.
    for i,(dx,dy,dz,r) in enumerate([(-1.5,-2.5,2.2,1.9),(-2.2,-6.6,4.4,1.65),
                                      (-3.4,-10.7,4.6,1.15)]):
        row = [wrist+[s*(dx+x),dy,dz+z] for x,z in [(-r,r),(r,r),(r,-r),(-r,-r)]]
        if i:
            m.strip(last,row,[(56,58),(58,60),(60,62),(54,56)],28+3*i,31+3*i,
                    hand,hand,flip=s<0,group=(side,'thumb'))
        last = row
    m.face(last,swatch(1,4),hand,flip=s>0)

def trousers(m,rig,s):
    side = 'L_' if s>0 else 'R_'
    hip, thigh, calf, foot = 'Pelvis',side+'Thigh',side+'Calf',side+'Foot'
    knee, ankle = [rig.points[j]*100 for j in (calf,foot)]
    # The halves share the centre front, centre back and three crotch edges.
    top = [
        (42,107,13.7, 8.6,-9.6,hip),
        (47,97, 15.5, 9.1,-10.9,mix(hip,thigh,.2)),
        (49,92, 16.2, 8.6,-10.6,mix(hip,thigh,.52))]
    lanes = spans(0,6,9,12,15,21,22,23,24)
    for v,y,w,z,b,bone in top:
        row = [(s*x,y,d) for x,d in [(0,z),(.74*w,z),(w,.6*z),(w,.53*b),
                                      (.77*w,b),(0,b),(0,-3.3),(0,2.4)]]
        joints = [hip,bone,bone,bone,bone,hip,hip,hip]
        if v != 42:
            for i,(l,r) in enumerate(lanes[:5]):
                m.face([last[i],row[i],row[i+1],last[i+1]],box(l,prev,r,v),
                       [bones[i],joints[i],joints[i+1],bones[i+1]],flip=s<0,
                       group=(side,'hip',i))
        prev,last,bones = v,row,joints

    # Let the inner thigh leave the shared crotch gradually. The seat sits
    # higher than the inseam and rotates less than the outer trouser leg.
    last[6:8] = [(0,89,-3.3),(0,89,2.4)]
    for v,y,x,z,w,d,bone,inner in [
            (51,86,8.8,-.4,7.85,9.25,mix(hip,thigh,.7),mix(hip,thigh,.46)),
            (53,81,9.5,-.05,7.5,8.4,mix(hip,thigh,.9),mix(hip,thigh,.77)),
            (56,74,10.5,0,6.95,7.85,thigh,thigh),
            (64,57,abs(knee[0])-.3,1.3,5.75,6.1,thigh,thigh),
            (44,53,abs(knee[0]),1.45,5.8,6.35,mix(thigh,calf,.5),mix(thigh,calf,.5)),
            (46,49,abs(knee[0])+.25,.85,5.6,6.15,calf,calf),
            (51,39,13.1,-.3,5.95,6.7,calf,calf),
            (63,13,15,-.7,5.9,6.3,calf,calf),
            (64,11.7,15,-.75,5.7,6,calf,calf)]:
        row = [(s*(x+a),y,z+b) for a,_,b in octagon(y,w,d,-d)]
        joints = [inner,bone,bone,bone,bone,inner,inner,inner]
        if v == 44:
            lanes,prev = spans(24,30,33,36,39,45,46,47,48),42
        for i,(l,r) in enumerate(lanes):
            j = (i+1)%8
            m.face([last[i],row[i],row[j],last[j]],box(l,prev,r,v),
                   [bones[i],joints[i],joints[j],bones[j]],flip=s<0,group=(side,'leg',i))
        prev,last,bones = v,row,joints

    # Dark sock inside the cuff. A continuous turn-in closes the ankle.
    for y,w,d,bone in [(11.7,4.35,4.8,calf),(8.2,4.1,4.5,mix(calf,foot,.65)),
                       (5.2,4.1,4.45,foot)]:
        row = [(ankle[0]+s*a,y,ankle[2]+b) for a,_,b in octagon(y,w,d,-d)]
        m.strip(last,row,[(48,53),(53,55),(55,59),(59,62)]*2,60,64,bones[0],bone,flip=s<0)
        last,bones = row,[bone]*8


def shoes(m,rig,s):
    side = 'L_' if s>0 else 'R_'
    foot,toe = side+'Foot',side+'Toe0'
    ankle = rig.points[foot]*100
    # Sections from the heel to the square toe. The ball flexes with ToeBase.
    for v,z,w,h,sole,bone in [
            (42,-8,3.8,8.1,0,foot),(44,-5.7,4.95,9.3,0,foot),
            (47,.5,4.85,9.9,.2,foot),(50,6.7,5.1,8,.55,foot),
            (53,12.1,5.55,5.9,0,mix(foot,toe,.55)),
            (56,18,5,4.9,0,toe),(57,20,3.8,4.25,.25,toe)]:
        row = [(ankle[0]+s*(x+.045*(z+1)),y,z) for x,y in
               [(-w,sole),(w,sole),(w,1.65),(w*.95,h*.66),(w*.68,h),
                (-w*.68,h),(-w*.95,h*.66),(-w,1.65)]]
        if v != 42:
            for i,(u,r) in enumerate([(48,56),(48,56),(56,60),(56,59),
                                       (56,48),(59,56),(60,56),(56,48)]):
                j = (i+1)%8
                st = box(u,prev,r,v)
                if i in (0,1,7):
                    st = sample(48,59 if i==0 else 57)
                m.face([last[i],row[i],row[j],last[j]],st,
                       [joint,bone,bone,joint],flip=s>0,group=(side,'shoe',i))
        if v in (42,57):
            m.face(row[:3]+[row[7]],sample(48,59),bone,flip=(v==42)==(s>0))
            m.face(row[2:],sample(57,54),bone,flip=(v==42)==(s>0))
        prev,last,joint = v,row,bone


def make(rig):
    m = Body()
    head(m)
    shirt(m)
    for s in (-1,1):
        arm(m,rig,s)
        trousers(m,rig,s)
        shoes(m,rig,s)
    return m.mesh()


if __name__ == '__main__':
    rig = Rig.from_clip(GAME / 'data/people/idle.usdz')
    mesh = make(rig)
    atlas = ART / 'clerk.png'
    usd_format.cook(rig.usd(mesh=mesh,texture='Body.png'),'clerk.usdz',ART,atlas)
    write_glb(ART/'clerk.glb',mesh,rig,atlas)
