"""Regression for the head-only budget and native bind-space fitting."""
from pathlib import Path
import sys
import numpy as np

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"tools/characters"))
from atlas import packed, SIZE
from heads import BUDGET, NECK_CUT, edges, fitted, source_obj, template
from head_paint import HEIGHT, WIDTH, PAD, ORDER, paint_head

for sex, expected in (("male",776),("female",760)):
    source, triangles=source_obj(sex)
    p,f=template(sex)
    assert len(triangles)==expected
    assert len(f)<=BUDGET==300
    assert np.min(p[:,1])>=NECK_CUT-1e-8
    assert np.isfinite(p).all()
    e,count=np.unique(edges(f),axis=0,return_counts=True)
    assert count.max()<=2, "Collapsed across a face feature"
    a,b,c=p[f].transpose(1,0,2)
    assert (np.linalg.norm(np.cross(b-a,c-a),axis=1)>1e-9).all()
    assert p[:,2].max()>=source[:,2].max()-.002, "Nose profile lost"
    assert np.ptp(p[:,0])>=.20, "Ear silhouette lost"
    print(f"{sex}: {expected} original bust triangles → {len(f)} head triangles")
# Check the finished island in atlas pixels, independently of the source
# crop and the mapping used to reserve extra detail for the face.
for look in ORDER:
    pivot=np.array([0.,1.60,0.])
    raw, points, faces, uv, weights = fitted(look,pivot,1.)
    if look in ("player","woman"):
        # Use the lowest forward jaw point, excluding the cut rim at the nape.
        chin=points[points[:,2]>.094,1].min()
        assert .063 <= pivot[1]-chin <= .078, f"{look}: jaw no longer meets the open collar"
    assert weights.min()==0. and weights.max()==1.
    assert uv.min()>=0 and uv.max()<=1
    front=faces[(raw[faces,2].min(axis=1)>.105)&(raw[faces,1].min(axis=1)>1.59)]
    pixels=PAD+uv*(np.array((WIDTH,HEIGHT))-2*PAD)
    tri=pixels[front]
    assert np.all(np.linalg.det(tri[:,1:]-tri[:,:1])<0), f"{look}: folded facial UVs"
    nose=(raw[:,1]>1.65)&(raw[:,1]<1.71)
    tip=np.argmax(np.where(nose,points[:,2],-np.inf))
    assert 103<pixels[tip,1]<111, f"{look}: nose tip misses the paint"
    lips=np.flatnonzero((abs(raw[:,0])<1e-6)&(raw[:,2]>.14)&(abs(pixels[:,1]-141)<2))
    assert len(lips)==1, f"{look}: missing lip seam"
    # Measure the silhouette below the lip crease in the neutral bind pose.
    lower_lip=points[(raw[:,1]>1.633)&(raw[:,1]<1.640),2].max()
    chin_tip=points[raw[:,1]<1.615,2].max()
    assert .008<lower_lip-chin_tip<.014, f"{look}: chin projection relative to lower lip"
    eyes=1.717 if look=="woman" else 1.723
    for sign in (-1,1):
        lids=(abs(raw[:,1]-eyes)<.012)&(raw[:,2]>.12)&(sign*raw[:,0]>.012)&(sign*raw[:,0]<.045)
        assert np.ptp(pixels[lids,0])>20, f"{look}: compressed eye"
    if look=="player":
        # The hair projects beyond the nose. Check the actual half-portrait
        # paint coordinates, even though the source wrap is bilateral.
        hair=points[raw[:,1]>1.79]
        assert hair[:,2].max()>points[tip,2], "Flat forelock"
        atlas=np.array([packed("face",u,v,look) for u,v in uv])*SIZE
        atlas[:,1]=SIZE-atlas[:,1]
        assert abs(atlas[tip,0]-509)<1 and abs(atlas[tip,1]-141)<3
        assert abs(atlas[lips[0],1]-187)<3, "Lip seam misses the new paint"
        for sign in (-1,1):
            eye=(abs(raw[:,1]-eyes)<.012)&(raw[:,2]>.12)&(sign*raw[:,0]>.012)&(sign*raw[:,0]<.045)
            lo,hi=atlas[eye].min(0),atlas[eye].max(0)
            assert lo[0]<442<hi[0] and lo[1]<99<hi[1], "Misaligned painted pupil"
        continue
    texture, _ = paint_head(look)
    rgb = np.asarray(texture)
    assert rgb.shape == (192,256,3)
    np.testing.assert_array_equal(rgb[:,PAD],rgb[:,-PAD])
print("PASS: 300-triangle head budget, jaw fit, silhouette, UV alignment and matching rear seam.")
