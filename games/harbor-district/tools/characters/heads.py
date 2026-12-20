"""Cook Pistachio's CC0 OBJ busts into head-only Harbor meshes, without Blender."""
from pathlib import Path
from functools import lru_cache

import numpy as np

from head_paint import COLUMNS, ROWS, face_coords

SOURCE = Path(__file__).resolve().parents[2] / "art" / "character-heads"
BUDGET = 300
NECK_CUT = 1.569


def source_obj(sex):
    points, faces = [], []
    path = SOURCE / f"human_head_basemesh_{sex}.obj"
    for line in path.read_text().splitlines():
        bits = line.split()
        if not bits:
            continue
        if bits[0] == "v":
            points.append(tuple(map(float,bits[1:4])))
        if bits[0] == "f":
            ring = [int(x.split('/')[0])-1 for x in bits[1:]]
            assert min(ring)>=0 and max(ring)<len(points)
            faces.extend((ring[0],ring[i],ring[i+1]) for i in range(1,len(ring)-1))
    return np.array(points), np.array(faces)


def trim(points, faces):
    """Clip triangles to a shared neck plane, welding its intersection vertices."""
    p = list(points)
    clipped, intersections = [], {}
    for f in faces:
        ring=[]
        for a,b in zip(np.roll(f,1),f):
            ab,bb = points[a,1]>=NECK_CUT,points[b,1]>=NECK_CUT
            if ab != bb:
                key=tuple(sorted((a,b)))
                if key not in intersections:
                    t=(NECK_CUT-points[a,1])/(points[b,1]-points[a,1])
                    q=points[a]+t*(points[b]-points[a])
                    q[1]=NECK_CUT
                    intersections[key]=len(p)
                    p.append(q)
                ring.append(intersections[key])
            if bb:
                ring.append(b)
        clipped.extend((ring[0],ring[i],ring[i+1]) for i in range(1,len(ring)-1))
    idx,t=np.unique(np.array(clipped),return_inverse=True)
    return np.array(p)[idx],t.reshape(-1,3)


def edges(faces):
    return np.sort(faces[:,((0,1),(1,2),(2,0))].reshape(-1,2),axis=1)


def simplify(p, f, target, landmarks):
    """Endpoint quadric collapses. Lock the neck rim and the sagittal UV seam."""
    p=p.copy()
    face_points=p[f]
    n=np.cross(face_points[:,1]-face_points[:,0],face_points[:,2]-face_points[:,0])
    length=np.linalg.norm(n,axis=1)
    f=f[length>1e-10]
    n=n[length>1e-10]/length[length>1e-10,None]
    d=-np.einsum('ij,ij->i',n,p[f[:,0]])
    plane=np.column_stack((n,d))
    q=np.zeros((len(p),4,4))
    # Weight the face more heavily so the ear/skull and face topology
    # are not treated as an equally observable set of features.
    center=p[f].mean(axis=1)
    feature=(center[:,2]>.105) & (center[:,1]<1.757)
    err=plane[:,:,None]*plane[:,None,:]*np.where(feature,3.,1.)[:,None,None]
    for i in range(3):
        np.add.at(q,f[:,i],err)
    edge,count=np.unique(edges(f),axis=0,return_counts=True)
    boundary=set(edge[count==1].ravel())
    # Tiny open edge loops inside the lips/eyes do not need immortal vertices.
    # Preserve the cut rim and the rear x=0 seam needed by the body atlas.
    locked=np.array([(i in boundary and abs(y-NECK_CUT)<1e-6) or
                     (abs(x)<1e-5 and z<.045) for i,(x,y,z) in enumerate(p)])
    locked |= np.array([(abs(x),y,z) in landmarks for x,y,z in p])
    hp=np.column_stack((p,np.ones(len(p))))
    while len(f)>target:
        e,count=np.unique(edges(f),axis=0,return_counts=True)
        allowed=(count==2)&((p[e[:,0],0]*p[e[:,1],0])>=-1e-8)
        e=e[allowed]
        candidates=np.vstack((e,e[:,::-1]))
        to,drop=candidates.T
        v=hp[to]
        costs=np.einsum('ni,nij,nj->n',v,q[to]+q[drop],v)
        costs+=.001*np.sum((p[to]-p[drop])**2,axis=1)
        costs[locked[drop]]=np.inf
        for k in np.argsort(costs,kind="stable"):
            if not np.isfinite(costs[k]):
                break
            a,b=candidates[k]
            contains_a=np.any(f==a,axis=1)
            contains_b=np.any(f==b,axis=1)
            edge_faces=contains_a & contains_b
            opposite=set(f[edge_faces].ravel())-{a,b}
            # Link condition: don't create nonmanifold edges when collapsing.
            neighbours_a=set(f[contains_a].ravel())-{a,b}
            neighbours_b=set(f[contains_b].ravel())-{a,b}
            if neighbours_a & neighbours_b != opposite:
                continue
            affected=f[contains_b & ~contains_a]
            new=np.where(affected==b,a,affected)
            before,after=p[affected],p[new]
            bn=np.cross(before[:,1]-before[:,0],before[:,2]-before[:,0])
            an=np.cross(after[:,1]-after[:,0],after[:,2]-after[:,0])
            if np.any(np.einsum('ij,ij->i',bn,an)<.23*np.linalg.norm(bn,axis=1)*np.linalg.norm(an,axis=1)):
                continue
            if np.any(np.linalg.norm(an,axis=1)<1e-8):
                continue
            f=np.where(f[~edge_faces]==b,a,f[~edge_faces])
            q[a]+=q[b]
            break
        else:
            raise ValueError("No topology-preserving reduction found")
        if not np.isfinite(costs[k]):
            raise ValueError("Head simplification stalled")
    use,idx=np.unique(f,return_inverse=True)
    return p[use],idx.reshape(-1,3)


@lru_cache(maxsize=2)
def template(sex):
    p,f = source_obj(sex)
    # Zero-based indices in the two source OBJs. Keep the brow and lids,
    # nose tip and wings, then both lips, their centre line and corners.
    anchors={
        "male": (38,39,90,30,55,84,12,57,346,345,342,45,354,340,353,25,100),
        "female": (34,35,85,26,51,79,8,53,335,334,331,41,342,329,341,21,95)
    }[sex]
    landmarks={(abs(x),y,z) for x,y,z in p[list(anchors)]}
    p,f = simplify(*trim(p,f),BUDGET,landmarks)
    return p,f


def fitted(appearance, head, scale):
    female=appearance=="woman"
    sex="female" if female else "male"
    p,f = template(sex)
    crown = p[:,1].max()
    # Seat the jaw closer to the open collars while retaining the shared
    # joint pivot and the same weight blend at the lower edge.
    drop={"player":.012,"street":0.,"woman":.016,"local":0.}[appearance]
    head=head-np.array((0,drop*scale,0))
    width,depth={
        "player":(.88,.86),"street":(.91,.89),"woman":(.84,.84),"local":(.94,.88)
    }[appearance]
    y = (p[:,1]-NECK_CUT)/(crown-NECK_CUT)
    hair = {"player":.011,"street":.002,"woman":.019,"local":.013}[appearance]
    crown_weight = np.clip((y-.58)/.32,0,1)
    rear = np.clip((.09-p[:,2])/.10,0,1)
    volume = hair*np.maximum(crown_weight,rear*np.clip((y-.26)/.30,0,1))
    position=head+scale*np.column_stack((p[:,0]*(width+volume*8),
        -.070+.271*y+hair*crown_weight, (p[:,2]-.043)*depth+.022-volume*rear))
    # Round the nose into the wings and bring the recessed eye sockets
    # forward. The diffuse paint already carries the shadows below the brow.
    x,height,z=p.T
    nose={"player":.010,"street":.016,"woman":.014,"local":.008}[appearance]
    eye_line=1.717 if female else 1.723
    ridge=np.clip((z-.164)/(.023 if female else .028),0,1)
    position[:,2]-=scale*nose*ridge
    # Carry the underside out towards the tip to soften the profile.
    base=np.clip(1-abs(height-(1.665 if female else 1.673))/.012,0,1)
    position[:,2]+=scale*.005*base*np.clip(1-abs(x)/.018,0,1)*np.clip((z-.13)/.02,0,1)
    # Lower the brow ridge towards the painted eye line.
    brow=np.clip(1-abs(height-eye_line-.029)/.024,0,1)*np.clip((z-.10)/.028,0,1)
    position[:,1]-=scale*brow*(.011 if female else .009)
    position[:,2]-=scale*brow*.004
    socket=np.clip(1-abs(height-eye_line)/.032,0,1)*np.clip((z-.105)/.024,0,1)
    position[:,2]+=scale*socket*np.clip(.154-z,0,.017)*.52
    # Tuck the helix into the temple and round its pointed upper corner.
    ear=np.clip((abs(x)-.086)/.014,0,1)
    position[:,0]-=scale*np.sign(x)*ear*.010
    position[:,1]-=scale*ear*np.clip((height-eye_line)/.034,0,1)*.008
    # The earlobe sits close to the jaw, below the wider outer ear.
    lobe=np.clip((abs(x)-.081)/.010,0,1)*np.clip((eye_line-height-.02)/.03,0,1)
    position[:,0]-=scale*np.sign(x)*lobe*.005
    position[:,1]+=scale*lobe*.010
    # Set the chin behind the lower lip. Fade through the crease and
    # under the jaw so the mouth and neck rim keep their bind positions.
    chin=np.interp(height,[NECK_CUT,1.584,1.603,1.606,1.626,1.633],[0,.75,1,1,.45,0])
    position[:,2]-=scale*.010*chin*np.clip((z-.105)/.050,0,1)
    if appearance=="player":
        # Widen the mandibular corners and carry the chin forward below
        # the lower lip. The temple and collar keep their original fit.
        jaw_height=np.interp(height,[1.567,1.603,1.624,1.671],[0,1,1,0])
        jaw_side=np.clip((abs(x)-.019)/.037,0,1)*np.clip((z-.020)/.066,0,1)
        position[:,0]+=scale*.018*np.sign(x)*jaw_height*jaw_side
        position[:,1]-=scale*.005*jaw_height*jaw_side
        position[:,2]+=scale*.002*chin*np.clip((z-.105)/.037,0,1)
        brow_end=np.clip(1-abs(abs(x)-.043)/.035,0,1)
        position[:,2]+=scale*brow*(.007+.012*brow_end)
        position[:,1]+=scale*.005*brow*brow_end
        # Use the existing crown ridges to make a swept forelock. The
        # strongest lift follows a diagonal across the front of the scalp.
        front=np.clip((z-.061)/.063,0,1)
        upper=np.clip((height-1.785)/.055,0,1)
        sweep=np.clip(1-abs(x-.022-(height-1.82)*.8)/.082,0,1)
        forelock=front*upper*sweep
        position[:,0]+=scale*.025*forelock
        position[:,1]+=scale*(.031*forelock+.003*crown_weight)
        position[:,2]+=scale*.076*forelock
    # Fit the cut edge to a neck ellipse.
    seat = np.clip(1-y/.185,0,1)*np.clip((.118-p[:,2])/.052,0,1)
    x,z = p[:,0],p[:,2]+.005
    r = np.maximum(np.hypot(x,z),1e-6)
    radius = {"player":.061,"street":.059,"woman":.051,"local":.066}[appearance]
    # The nape reaches higher than the throat and tucks into the hairline.
    nape=np.clip(-z/r,0,1)
    target = head+scale*np.column_stack((radius*x/r,-.061+.27*y+.018*nape,
                                         radius*z/r-.005-.006*nape))
    position += seat[:,None]*(target-position)
    # The partner neck and jaw are driven together at the collar overlap.
    head_weight=np.clip((y-.015)/.125,0,1)
    return p,position,f,face_uv(appearance,p),head_weight


# Measured on each 724 x 543 tile before it is packed. Horizontal offsets
# are relative to the painted centre. Rows follow chin, lip seam, nostrils,
# nose tip, pupils, brows and hairline from bottom to top.
FACE_MARKS={
    "player": (362,51,(443,376,331,310,249,223,135)),
    "street": (364,52,(445,376,331,310,249,220,118)),
    "woman":  (367,62,(443,374,323,301,234,189, 89)),
    "local":  (365,58,(455,374,322,301,231,203, 87)),
}


def face_uv(appearance,p):
    """Fit the painted features across the face and return to the wrap at the temples."""
    female=appearance=="woman"
    center,spacing,rows=FACE_MARKS[appearance]
    x,height,z=p.T
    levels=([1.606,1.644,1.664,1.676,1.717,1.747,1.792] if female else
            [1.603,1.650,1.669,1.687,1.723,1.752,1.795])
    # The cylindrical wrap pinches the nose and spreads the eyes apart.
    # Measure the frontal landmarks across the sculpt, blending to the
    # original polar seam behind the ears and at the neck and crown.
    angle=np.arctan2(x,z-.043)
    frontal=np.clip((1.24-abs(angle))/.62,0,1)*np.clip((z-.068)/.048,0,1)
    frontal*=np.interp(height,[NECK_CUT,1.599,1.787,1.84],[0,1,1,0])
    width=np.interp(height,levels,[54,55,50,50,spacing,spacing,58])
    u=(.5+angle/(2*np.pi))*COLUMNS[0][-1]
    # Let the wrap turn under the nostrils and jaw. A flat projection
    # would fold these triangles back across their neighbours in UV space.
    wing=np.clip((z-.148)/.014,0,1)*np.clip(1-abs(height-levels[3])/.021,0,1)
    flat=center+x*width/.035*(1-.12*wing)
    u+=frontal*(flat-u)
    v=np.interp(height,[NECK_CUT,*levels,height.max()],[ROWS[0][-1],*rows,0])
    jaw=np.clip((.137-z)/.029,0,1)*np.clip((z-.065)/.035,0,1)
    v+=jaw*np.interp(height,[NECK_CUT,1.602,1.628],[0,16,0])
    return face_coords(u,v)
