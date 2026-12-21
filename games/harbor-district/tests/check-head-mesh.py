"""Regression for the head-only budget and native bind-space fitting."""
from pathlib import Path
import sys
import numpy as np

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"tools/characters"))
from atlas import panels
from heads import BUDGET, NECK_CUT, edges, fitted, source_obj, template
from head_paint import HEIGHT, WIDTH, PAD, ORDER, paint_head

assert BUDGET==300
budgets=(BUDGET,222,146)


def check_template(sex,expected,budget):
    source, triangles=source_obj(sex)
    p,f=template(sex,budget)
    assert len(triangles)==expected
    assert len(f)==budget, (sex,budget,len(f))
    base,_=template(sex)
    assert np.isclose(np.ptp(p[:,0]),np.ptp(base[:,0])), "Ear tips lost"
    assert np.isclose(p[:,1].max(),base[:,1].max()), "Crown height changed"
    assert len(np.unique(np.sort(f,axis=1),axis=0))==len(f), "Duplicate face"
    assert np.min(p[:,1])>=NECK_CUT-1e-8
    assert np.isfinite(p).all()
    e,count=np.unique(edges(f),axis=0,return_counts=True)
    assert count.max()<=2, "Collapsed across a face feature"
    a,b,c=p[f].transpose(1,0,2)
    assert (np.linalg.norm(np.cross(b-a,c-a),axis=1)>1e-9).all()
    assert p[:,2].max()>=source[:,2].max()-.002, "Nose profile lost"
    assert np.ptp(p[:,0])>=.20, "Ear silhouette lost"


# Check the finished island in atlas pixels, independently of the source
# crop and the mapping used to reserve extra detail for the face.
def check_fit(look,budget):
    pivot=np.array([0.,1.60,0.])
    raw, points, faces, uv, weights = fitted(look,pivot,1.,budget=budget)
    if budget!=BUDGET:
        base,xyz,_,tex,skin=fitted(look,pivot,1.)
        index={tuple(v):i for i,v in enumerate(base)}
        ids=[index[tuple(v)] for v in raw]
        np.testing.assert_array_equal(points,xyz[ids])
        np.testing.assert_array_equal(uv,tex[ids])
        np.testing.assert_array_equal(weights,skin[ids])
    if look in ("player","woman"):
        # Use the lowest forward jaw point, excluding the cut rim at the nape.
        chin=points[points[:,2]>.094,1].min()
        assert .063 <= pivot[1]-chin <= .078, f"{look}: jaw no longer meets the open collar"
    assert weights.min()==0. and weights.max()==1.
    assert uv.min()>=0 and uv.max()<=1
    front=faces[(raw[faces,2].min(axis=1)>.105)&(raw[faces,1].min(axis=1)>1.59)]
    x0,y0,x1,y1=panels(look)["face"]
    width,height=x1-x0,y1-y0
    pixels=PAD+uv*(np.array((width,height))-2*PAD)
    tri=pixels[front]
    winding=np.linalg.det(tri[:,1:]-tri[:,:1])
    if look=="player":
        # Reflection reverses UV winding on the positive-X profile.
        winding*=np.where(raw[front,0].mean(axis=1)>0,-1,1)
        assert (width,height)==(160,224)
        assert np.all(uv[front][abs(raw[front,0])<1e-6,0]>.98), "Split facial centre"
    else:
        assert (width,height)==(WIDTH,HEIGHT)
    assert np.all(winding<0), f"{look}: folded facial UVs"
    nose=(raw[:,1]>1.65)&(raw[:,1]<1.71)
    tip=np.argmax(np.where(nose,points[:,2],-np.inf))
    rows=pixels[:,1]*HEIGHT/height
    assert 103<rows[tip]<111, f"{look}: nose tip misses the paint"
    lips=np.flatnonzero((abs(raw[:,0])<1e-6)&(raw[:,2]>.14)&(abs(rows-141)<2))
    assert len(lips)==1, f"{look}: missing lip seam"
    # Measure the silhouette below the lip crease in the neutral bind pose.
    lower_lip=points[(raw[:,1]>1.633)&(raw[:,1]<1.640),2].max()
    chin_tip=points[raw[:,1]<1.615,2].max()
    assert .008<lower_lip-chin_tip<.014, f"{look}: chin projection relative to lower lip"
    eyes=1.717 if look=="woman" else 1.723
    for sign in (-1,1):
        lids=(abs(raw[:,1]-eyes)<.012)&(raw[:,2]>.12)&(sign*raw[:,0]>.012)&(sign*raw[:,0]<.045)
        assert np.ptp(pixels[lids,0])>20, f"{look}: compressed eye"
    assert np.argmax(points[:,2])==tip, "Hair projects beyond the nose"
    texture, _ = paint_head(look)
    rgb = np.asarray(texture)
    assert rgb.shape == (height,width,3)
    if look=="player":
        np.testing.assert_array_equal(rgb[:,-PAD-1],rgb[:,-1])
    else:
        np.testing.assert_array_equal(rgb[:,PAD],rgb[:,-PAD])

for budget in budgets:
    for sex,expected in (("male",776),("female",760)):
        check_template(sex,expected,budget)
    for look in ORDER:
        check_fit(look,budget)
    print(f"PASS: {budget}-triangle head budget, jaw fit, silhouette, UV alignment and matching rear seam.")
