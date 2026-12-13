"""A continuous low-poly palm with three silhouettes for the chase camera."""
import numpy as np


def fit_hand(prefix,joints,scale,width):
    """Build the left hand in wrist-local millimetres and reflect for the right."""
    name=prefix+"Hand"
    wrist=joints[name]
    mirror=np.array((1 if prefix=="Left" else -1,1,1))
    points,skins,uv,faces=[],[],[],[]
    def joint(digit,i):
        return (joints[name+digit+str(i)]-wrist)*mirror*1000/scale

    def row(centres,thickness,u,v,skin):
        # The dorsal and palmar strips meet along their side walls.
        # Leave the wrist fitted to the cuff. Reduce bulk through the
        # palm and fingers without shortening their reach along the rig.
        taper=min(1.,(v-.02)/.32)
        strip=[]
        for sign in (1,-1):
            ids=[]
            for (x,y,z),h,s in zip(centres,thickness,u,strict=True):
                ids.append(len(points))
                local=(x,(y+sign*h*(1-.10*taper))*width,z*width*(1-.055*taper))
                points.append(wrist+np.array(local)*mirror*scale*.001)
                uv.append((s,v))
                skins.append(skin)
            strip.append(ids)
        return strip

    def quad(a,b,c,d):
        faces.extend(((a,b,c),(a,c,d)))

    def bridge(prev,curr,thumb_open=False):
        a,b=prev
        c,d=curr
        for i in range(len(a)-1):
            quad(a[i],c[i],c[i+1],a[i+1])
            quad(b[i],b[i+1],d[i+1],d[i])
        if not thumb_open:
            quad(b[0],d[0],c[0],a[0])
        quad(a[-1],c[-1],d[-1],b[-1])

    def close_tip(strip):
        a,b=strip
        for i in range(len(a)-1):
            quad(a[i],b[i],b[i+1],a[i+1])

    # The underside of the cuff covers the only open edge. Broaden the palm
    # towards the knuckles, reserving one side opening for the thumb.
    columns=(.015,.25,.5,.75,.985)
    palm=[]
    for x,y,z0,z1,h,v,skin in [
        (-18,-4,27,-29,18,.02,{prefix+"ForeArm":1.}),
        (22,-5,35,-39,21,.15,{name:.84,prefix+"ForeArm":.16}),
        (63,-4,45,-49,20,.34,{name:1.}),
        (93,-3,44,-54,16,.50,{name:1.})]:
        centres=[(x-(9 if x==93 and i==4 else 0),y,z) for i,z in enumerate(np.linspace(z0,z1,5))]
        palm.append(row(centres,[.68*h,h,h,h,.68*h],columns,v,skin))
    bridge(palm[0],palm[1])
    bridge(palm[1],palm[2],thumb_open=True)
    bridge(palm[2],palm[3])

    # Fan the index away from the single broad fingertip. A shared web at
    # the knuckles keeps the two branches joined when their poses diverge.
    index=[side[:2] for side in palm[-1]]
    group=[side[1:] for side in palm[-1]]
    thumb=[[palm[1][side][0],palm[2][side][0]] for side in (0,1)]
    digits=("Middle","Ring","Pinky")
    def together(bone):
        return {name+d+str(bone):w for d,w in zip(digits,(.25,.5,.25))}

    for side in range(2):
        skins[thumb[side][1]]={name:.55,name+"Thumb1":.45}
        skins[index[side][0]]={name:.5,name+"Index1":.5}
        skins[index[side][1]]={name:.5,name+"Index1":.25,name+"Middle1":.25}
        for k in group[side][1:]:
            skins[k]={name:.5,**{j:w*.5 for j,w in together(1).items()}}
    for i,v,r in [(2,.69,1.),(3,.855,.94),(4,.99,.76)]:
        bone=min(i,3)
        x,y,z=joint("Index",i)
        z+=11+2*(i-1)
        tip=row([(x,y,z+15*r),(x,y,z-15*r)],[14*r]*2,
                (.018,.235),v,{name+"Index"+str(bone):1.})
        bridge(index,tip)
        index=tip

        # Each cross section uses one blended motion, so no digit can
        # pull away. The sloped outer edge retains the shorter pinky.
        skin=together(bone)
        mid,ring,little=[joint(d,i) for d in digits]
        ends=[mid,mid*.6+ring*.4,ring,little]
        centres=[(p[0],p[1],z) for p,z in zip(ends,(10, -12, -34, -55))]
        tip=row(centres,[11*r,14*r,14*r,10*r],(.265,.5,.75,.985),v,skin)
        bridge(group,tip)
        group=tip

        # The thumb emerges from the radial side of the palm. Its broad
        # surfaces share the index artwork on the two halves of the atlas.
        x,y,z=joint("Thumb",i)
        z+=4
        tip=row([(x-14*r,y,z+10*r),(x+14*r,y,z-10*r)],[15*r]*2,
                (.018,.235),v,{name+"Thumb"+str(bone):1.})
        bridge(thumb,tip)
        thumb=tip
    for strip in (index,group,thumb):
        close_tip(strip)
    faces=np.asarray(faces)
    return np.asarray(points),faces if prefix=="Left" else faces[:,::-1],np.asarray(uv),skins


def hands(appearance,joints,scale,emit):
    width={"player":1.03,"street":1.,"woman":.94,"local":1.08}[appearance]
    for prefix in ("Left","Right"):
        points,faces,uv,skin=fit_hand(prefix,joints,scale,width)
        a,b,c=points[faces].transpose(1,0,2)
        normals=np.cross(b-a,c-a)
        # Back and palm occupy the two halves of one square hand pattern.
        # Separate just the UVs along the silhouette, keeping identical weights.
        count=len(points)
        split=faces+count*(normals[:,1:2]<0)
        keys,idx=np.unique(split,return_inverse=True)
        ids=keys%count
        st=uv[ids].copy()
        st[:,0]=(.012+.976*st[:,0]+keys//count)*.5
        lookup={key:i for i,key in enumerate(keys)}
        seams=[(i,lookup[key+count]) for key,i in lookup.items() if key+count in lookup]
        emit(points[ids],idx.reshape(-1,3),st,[skin[k] for k in ids],seams)
