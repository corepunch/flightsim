"""Original Freeport dining solids survive as real Q3 SOLID clips.

Validate actual exported visual surfaces inside their component collision
volumes, real underlying deck, actual table support and optional exact old/new
compiled actor/camera/point movement witnesses.
"""
from pathlib import Path
import argparse,json,struct
import numpy as np
from check_compiled_stations import Bsp
from test_station_prop_support import mesh_triangles,point_supported_by_host
G=Path(__file__).resolve().parents[1]
def shapes():
    # The reviewed original BSP furniture dimensions are independent of the
    # new .blk geometry, and must not silently expand the original aisles.
    d={}
    for x,z in ((-5.65,29),(-5.65,32.8),(-1.5,29),(-1.5,32.8)):
        d[('MessTable',x,z)]=[((x-.12,0,z-.53),(x+.12,.73,z+.53)),
                              ((x-.78,.73,z-.9),(x+.78,.82,z+.9))]
        for side in (-1,1):
            sx=x+side*1.14
            d[('MessBench',sx,z)]=[((sx-.21,.19,z-.75),(sx+.21,.47,z+.75)),
                                    ((sx-.18,.43,z-.74),(sx+.18,.53,z+.74)),
                                    ((sx-.1,0,z-.13),(sx+.1,.21,z+.13))]
    return d
def cut(poly,height,lower=True):
    points=[]
    for a,b in zip(poly,np.roll(poly,-1,axis=0)):
        ia=a[1]<=height if lower else a[1]>=height
        ib=b[1]<=height if lower else b[1]>=height
        if ia:points.append(a)
        if ia!=ib:points.append(a+(b-a)*((height-a[1])/(b[1]-a[1])))
    return np.asarray(points)
def clipped_by_bands(tri,boxes):
    heights=sorted({y for lo,hi in boxes for y in (lo[1],hi[1])})
    assert tri[:,1].min()>=heights[0]-.0008 and tri[:,1].max()<=heights[-1]+.0008
    for a,c in zip(heights,heights[1:]):
        p=cut(tri,c+.0008)
        if len(p)<3:continue
        p=cut(p,a-.0008,False)
        if len(p)<3:continue
        # Exact within one convex box for that vertical band. Touching
        # boxes at shared heights preserve the original collision union.
        assert any(np.all(p>=np.asarray(lo)-.0015) and np.all(p<=np.asarray(hi)+.0015)
                   for lo,hi in boxes),(tri,boxes,a,c,p)
def check(path=None,baseline=None):
    path=Path(path or G/'maps/freeport.bsp');b=Bsp(path)
    floors=Bsp(path,include_playerclip=False,include_solidclip=False)
    d=json.loads((G/'maps/freeport.json').read_text());w=json.loads((G/'maps/freeport.world.json').read_text())
    actual=[r for r in d['props'] if r['mesh'] in ('MessTable','MessBench')]
    assert len(actual)==12
    expected=shapes();brushes=[]
    for q in w['clip_boxes']:
        if q['kind']!='solidclip':continue
        lo,hi=q['min'],q['max']
        brushes.append((np.array([lo[0],lo[2],-hi[1]]),np.array([hi[0],hi[2],-lo[1]])))
    # Q3 shader flags: invisible solidclip must be solid, not only
    # playerclip, so the camera and other physical traces retain behavior.
    def arr(l,fmt):
        start,length=struct.unpack_from('<ii',b.b,8+l*8)
        return list(struct.iter_unpack(fmt,b.b[start:start+length]))
    textures=arr(1,'<64sii')
    matches=[(surface,contents) for raw,surface,contents in textures if raw.rstrip(b'\0')==b'textures/depot/_solidclip']
    assert matches and all(c&1 and not c&0x10000 for _,c in matches),matches
    assert all(s&0x80 for s,_ in matches),'collision proxy unexpectedly renders' # Q3 SURF_NODRAW
    triangles=0
    for row in actual:
        x,y,z=row['pos'];name=row['mesh'];key=(name,x,z);assert y==0 and row['yaw']==0 and key in expected
        boxes=expected.pop(key)
        for lo,hi in boxes:
            assert any(np.allclose(lo,a,atol=.00001) and np.allclose(hi,c,atol=.00001)for a,c in brushes),key
            p=(np.asarray(lo)+np.asarray(hi))*.5
            assert b.sweep(p,p,(.001,.001,.001))==0,(key,'physical original proxy missing')
        t=mesh_triangles(row)
        for tri in t:clipped_by_bands(tri,boxes);triangles+=1
        p=np.array(row['pos'])
        f=floors.sweep(p+[0,.30,0],p-[0,.25,0],(.001,.001,.001))
        assert f<1 and abs(.30-.55*f)<.031,(name,'real deck missing',f)
        if name=='MessTable':
            # Real top texture geometry is present, not simply a collision
            # box beneath floating existing meal props.
            assert point_supported_by_host(t,(x,z),.82),(name,x,z)
    assert not expected
    print(f'PASS exact 32 true-solid original furniture clip volumes; 12 supported independent visible furnishings, {triangles} actual triangles within the original volumes')
    if baseline:
        old=Bsp(Path(baseline));rng=np.random.default_rng(51578)
        results=[]
        for half,mode,count in (((.32,.80,.32),'standing hull',700),((.08,.08,.08),'camera hull',700),((.001,.001,.001),'point trace',700)):
            maxdiff=0.;hits=0
            for _ in range(count):
                p=rng.uniform([-8.82,.40,24.1],[8.82,2.50,35.9]);q=rng.uniform([-8.82,.40,24.1],[8.82,2.50,35.9])
                if mode=='standing hull':p[1]=q[1]=.85
                a=old.sweep(p,q,half);c=b.sweep(p,q,half);hits+=a<1
                delta=abs(a-c)*np.linalg.norm(q-p);maxdiff=max(maxdiff,delta)
                assert delta<.0015,(mode,p,q,a,c,delta)
            results.append((mode,count,hits,maxdiff))
        print('PASS exact old/new compiled movement/camera:',results)
if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--baseline-bsp',type=Path);args=parser.parse_args();check(baseline=args.baseline_bsp)
