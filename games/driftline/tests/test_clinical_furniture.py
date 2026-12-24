"""Actual clinical Scener model parts in the original Helix collision union.

All geometry is independent of the patient/crew movement. Check the original
two exam lenses, actual top support and identical optional reference traces.
"""
from pathlib import Path
import argparse,json,struct
import numpy as np
from check_compiled_stations import Bsp
from test_station_prop_support import mesh_triangles,footprint_sample,point_supported_by_host
from test_mess_furniture import clipped_by_bands
G=Path(__file__).resolve().parents[1]

def shapes():
    result={}
    for z in (15.25,22.0):
        result[('ClinicalBed',-24.275,0,z)]=[
            ((-25.5,0,z-.53),(-24.55,.60,z+.53)),
            ((-25.65,.60,z-.69),(-22.9,.78,z+.69)),
            ((-25.55,.78,z-.52),(-23.1,.94,z+.52)),
            ((-25.6,.94,z-.49),(-25.03,1.08,z+.49)),
            ((-25.525,.78,z-.7),(-25.375,1.12,z+.7)),
            ((-23.105,.78,z-.7),(-22.955,1.12,z+.7))]
        result[('ClinicalHeadwall',-25.61,.95,z)]=[
            ((-25.76,.95,z-.52),(-25.46,2.1,z+.52))]
    result[('ClinicalPrepCabinet',-19.84,0,13.84)]=[
        ((-20.9,0,13.5),(-18.78,.82,14.18)),
        ((-21,.82,13.43),(-18.68,.98,14.25)),
        ((-20.75,.1,14.17),(-20.55,.70,14.23)),
        ((-19.15,.1,14.17),(-18.95,.70,14.23))]
    return result

def check(path=None,baseline=None):
    path=Path(path or G/'maps/helix.bsp');b=Bsp(path)
    floors=Bsp(path,include_playerclip=False,include_solidclip=False)
    d=json.loads((G/'maps/helix.json').read_text());w=json.loads((G/'maps/helix.world.json').read_text())
    expected=shapes();brushes=[]
    for q in w['clip_boxes']:
        if q['kind']!='solidclip':continue
        lo,hi=q['min'],q['max']
        brushes.append((np.array([lo[0],lo[2],-hi[1]]),np.array([hi[0],hi[2],-lo[1]])))
    def arr(l,fmt):
        start,length=struct.unpack_from('<ii',b.b,8+l*8)
        return list(struct.iter_unpack(fmt,b.b[start:start+length]))
    matches=[(surf,contents)for raw,surf,contents in arr(1,'<64sii')if raw.rstrip(b'\0')==b'textures/depot/_solidclip']
    assert matches and all(c&1 and not c&0x10000 and s&0x80 for s,c in matches)
    count=0;host=None
    for row in d['props']:
        key=(row['mesh'],*row['pos'])
        if key not in expected:continue
        assert row['yaw']==0
        boxes=expected.pop(key)
        for lo,hi in boxes:
            assert any(np.allclose(lo,a,atol=.00001) and np.allclose(hi,c,atol=.00001)for a,c in brushes),key
            p=(np.asarray(lo)+np.asarray(hi))*.5
            assert b.sweep(p,p,(.001,.001,.001))==0,(key,'missing true physical solid')
        t=mesh_triangles(row)
        for tri in t:clipped_by_bands(tri,boxes);count+=1
        if key[0]=='ClinicalHeadwall':
            # Real BSP diffuse light surface sits just beyond cabinet +X.
            # No opaque model face enters its lens interior (the small
            # tolerance is only for 32-unit/metre compiler precision).
            z=row['pos'][2]
            for tri in t:
                lo=tri.min(0);hi=tri.max(0)
                assert not (hi[0]>-25.459 and hi[1]>1.241 and lo[1]<1.939 and hi[2]>z-.439 and lo[2]<z+.439),(row,tri)
        else:
            p=np.array(row['pos'])
            if key[0]=='ClinicalBed':p[0]=-25.025
            f=floors.sweep(p+[0,.30,0],p-[0,.25,0],(.001,.001,.001))
            assert f<1 and abs(.30-.55*f)<.031,(row,'actual load-bearing deck',f)
            if key[0]=='ClinicalPrepCabinet':host=t
    assert not expected and host is not None
    worktop=[r for r in d['props']if r.get('mount')=='infirmary-worktop']
    assert sorted(r['mesh']for r in worktop)==['ClinicalAnalyzer','SampleCase']
    for row in worktop:
        t=mesh_triangles(row)
        for q in footprint_sample(t):
            assert point_supported_by_host(host,q,.98),(row,q,'actual visual top not present')
    print(f'PASS 18 original true-solid clinical component volumes and {count} actual visible fitted triangles; original lens clear and two worktop models on the real surface')
    if baseline:
        old=Bsp(Path(baseline));rng=np.random.default_rng(51579);results=[]
        for half,mode,n in (((.32,.8,.32),'standing hull',700),((.08,.08,.08),'camera hull',700),((.001,.001,.001),'point trace',700)):
            maxdiff=0.;hits=0
            for _ in range(n):
                p=rng.uniform([-25.72,.38,13.11],[-18.12,2.65,23.89]);q=rng.uniform([-25.72,.38,13.11],[-18.12,2.65,23.89])
                if mode=='standing hull':p[1]=q[1]=.85
                a=old.sweep(p,q,half);c=b.sweep(p,q,half);hits+=a<1
                delta=abs(a-c)*np.linalg.norm(q-p);maxdiff=max(maxdiff,delta)
                assert delta<.0015,(mode,p,q,a,c,delta)
            results.append((mode,n,int(hits),maxdiff))
        print('PASS exact old/new clinical compiled movement/camera:',results)
if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--baseline-bsp',type=Path);args=parser.parse_args();check(baseline=args.baseline_bsp)
