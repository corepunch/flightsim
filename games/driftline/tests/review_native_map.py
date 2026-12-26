"""Compare actual native PNGs of an intentionally changed or retained BSP area.

Unrelated source brush joins still recook the whole map. An exact unchanged
region is a visual retention test, not a requirement for arbitrary PNG changes.
This uses the fixed native 1280x720, 8-bit RGBA SceneKit snapshot format with
standard PNG filters; compare pixels, not compressed bytes or metadata.
"""
from pathlib import Path
import argparse,json,struct,zlib
from collections import Counter


def pixels(path):
    data=Path(path).read_bytes()
    assert data[:8]==b'\x89PNG\r\n\x1a\n',path
    assert struct.unpack('>IIBBBBB',data[16:29])==(1280,720,8,6,0,0,0),path
    pos=8; chunks=[]
    while pos<len(data):
        n=struct.unpack_from('>I',data,pos)[0];kind=data[pos+4:pos+8]
        if kind==b'IDAT':chunks.append(data[pos+8:pos+8+n])
        pos+=12+n
    payload=zlib.decompress(b''.join(chunks));stride=1280*4
    assert len(payload)==(stride+1)*720
    previous=bytearray(stride);out=bytearray()
    for i in range(0,len(payload),stride+1):
        kind=payload[i];row=bytearray(payload[i+1:i+stride+1]);assert 0<=kind<=4
        if kind==1:
            for k in range(4,stride):row[k]=(row[k]+row[k-4])&255
        elif kind==2:
            for k in range(stride):row[k]=(row[k]+previous[k])&255
        elif kind==3:
            for k in range(stride):row[k]=(row[k]+((row[k-4] if k>=4 else 0)+previous[k])//2)&255
        elif kind==4:
            for k in range(stride):
                a=row[k-4] if k>=4 else 0;b=previous[k];c=previous[k-4] if k>=4 else 0
                p=a+b-c;pa,pb,pc=abs(p-a),abs(p-b),abs(p-c)
                pred=a if pa<=pb and pa<=pc else b if pb<=pc else c
                row[k]=(row[k]+pred)&255
        out.extend(row);previous=row
    return out


def pixel_difference(a,b):
    assert len(a)==len(b) and len(a)%4==0
    n=len(a)//4;total=changed=over5=maximum=alpha=0
    for i in range(0,len(a),4):
        d0,d1,d2=(abs(a[i+k]-b[i+k])for k in range(3));m=max(d0,d1,d2)
        total+=d0+d1+d2;changed+=m>0;over5+=m>5;maximum=max(maximum,m)
        alpha+=a[i+3]!=b[i+3]
    return dict(pixels=n,meanAbsoluteRGB=total/(3*n),changedPixels=changed,
                pixelsOver5=over5,maxChannelDelta=maximum,changedAlphaPixels=alpha)


def retained(stats):
    # Strict local-art retention, allowing sub-byte average solver/driver
    # rounding but not altered materials, broad relighting or lost fixtures.
    # Exact same rendered pixels pass, unlike the old compressed-byte test.
    return (stats['meanAbsoluteRGB']<=.25 and
            stats['pixelsOver5']<=stats['pixels']*.005 and
            stats['changedAlphaPixels']==0)


def relevant_brush(r,scope):
    # Editable world encodes station metres (x,-z,y). Region broad-phase is
    # conservative, including walls touching the chamber and its entrances.
    xyz=[p[:3]for face in r['faces']for p in face]
    xs=[p[0]for p in xyz];zs=[-p[1]for p in xyz]
    if scope=='exchange':return min(xs)<=19 and max(xs)>=-19 and max(zs)>=60
    if scope=='departure':return max(xs)>=15.8 and max(zs)>=50
    raise ValueError(scope)


def authored_scope_unchanged(before,after,scope):
    a,b=(json.loads(Path(p).read_text())for p in (before,after))
    if a.keys()!=b.keys() or any(a[k]!=b[k]for k in a if k!='solids'):
        return False
    def brush_keys(v):
        return Counter(json.dumps(r,sort_keys=True,separators=(',',':'))
                       for r in v['solids'] if relevant_brush(r,scope))
    return brush_keys(a)==brush_keys(b)


def compare(out,scope,before_world,after_world,dependency_unchanged,source_changed):
    out=Path(out)
    unchanged=dependency_unchanged and authored_scope_unchanged(before_world,after_world,scope)
    frames=5 if scope=='exchange' else 2
    report={'scope':scope,'authoredScopeUnchanged':unchanged,'bspChanged':source_changed,'frames':[]}
    for i in range(frames):
        before,after=(out/n/f'environment-{i:02}.png'for n in ('before','after'))
        stats=pixel_difference(pixels(before),pixels(after));report['frames'].append(stats)
        if unchanged:
            assert retained(stats),('Retained area visually regressed',scope,i,stats)
        elif source_changed and (scope=='departure' or i>0):
            # Keep the original art-change test, including all actual gallery
            # views. Only exact unchanged local authoring enters retention.
            assert stats['changedPixels']>0,('No actual rendered art difference',scope,i)
    (out/'native-visual-comparison.json').write_text(json.dumps(report,indent=2)+'\n')
    print(json.dumps(report),flush=True)
    return report


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('out',type=Path);p.add_argument('scope',choices=('exchange','departure'))
    p.add_argument('before_world',type=Path);p.add_argument('after_world',type=Path)
    p.add_argument('--dependencies-unchanged',action='store_true');p.add_argument('--bsp-changed',action='store_true')
    a=p.parse_args();compare(a.out,a.scope,a.before_world,a.after_world,a.dependencies_unchanged,a.bsp_changed)
