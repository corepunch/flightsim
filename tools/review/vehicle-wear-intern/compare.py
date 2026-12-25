#!/usr/bin/env python3
"""Actual native A/B gallery: exact trim data/colour and rendered frame gate."""
import math,pathlib,re,struct,sys
root=pathlib.Path(sys.argv[1])
logs={name:(root/f'{name}.log').read_text() for name in ('baseline','candidate')}
def bindings(log):
    line=re.search(r"ACTUAL BINDINGS mounts=(\d+) fullReferences=(\d+) uniqueGeometry=(\d+) uniqueMaterial=(\d+) trimReferences=(\d+) trimGeometry=(\d+) trimMaterial=(\d+) trimTriangles=(\d+) trimDigest=([0-9a-f]+)",log)
    assert line,line
    return tuple(map(int,line.groups()[:-1]))+(line.group(9),)
a,b=(bindings(logs[n]) for n in ('baseline','candidate'))
assert a[0]==b[0]==36 and a[1]==b[1] and a[4]==b[4] and a[7:]==b[7:]
assert b[5]<a[5] and b[6]<a[6] and b[2]<a[2] and b[3]<a[3],(a,b)
print(f"ACTUAL identical mounted trim references={a[4]} triangles={a[7]} digest={a[8]}; geometry owners {a[5]}->{b[5]}, material owners {a[6]}->{b[6]}; all car geometry {a[2]}->{b[2]} materials {a[3]}->{b[3]}")
for site in range(3):
    dims=960*540*8
    raw=[(root/f'{mode}-{site}.raw').read_bytes() for mode in ('baseline','candidate')]
    assert all(len(d)==dims for d in raw)
    count=0;mean=0.;peak=0.;near=0;union=common=0
    for p,q in zip(*(struct.iter_unpack('<4e',d) for d in raw)):
        assert all(map(math.isfinite,p+q))
        av,bv=sum(p[:3]),sum(q[:3]);union+=av>1e-4 or bv>1e-4;common+=av>1e-4 and bv>1e-4
        err=[abs(x-y)for x,y in zip(p[:3],q[:3])]
        mean+=sum(err);near+=sum(x>.005 for x in err);peak=max(peak,*err);count+=3
    print(f"Actual site {site} RGB samples={count} coverage={common}/{union} MAE={mean/count:.9f} above.005={near/count:.9f} max={peak:.9f}")
    assert common>960*540*.015 and common/max(union,1)>.999 and mean/count<.0002 and near/count<.001
    def srgb(v):
        v=max(0,min(1,v))
        return round(255*(12.92*v if v<=.0031308 else 1.055*v**(1/2.4)-.055))
    for mode,d in zip(('baseline','candidate'),raw):
        (root/f"{mode}-{site}.ppm").write_bytes(b"P6\n960 540\n255\n"+bytes(srgb(c) for pixel in struct.iter_unpack('<4e',d) for c in pixel[:3]))
for stage in ('mounted','first','near-steady','far-steady','close-steady','scene-released','renderer-released'):
    def mem(log):
        m=re.search(rf"MEM {stage} physical=(\d+) resident=(\d+) liveHeap=(\d+) liveBlocks=(\d+) gpuAllocated=(\d+)",log)
        assert m,m
        return tuple(map(int,m.groups()))
    x,y=map(mem,(logs['baseline'],logs['candidate']))
    print(f"ACTUAL {stage} physicalMB {x[0]/1e6:.3f}->{y[0]/1e6:.3f} liveHeapMB {x[2]/1e6:.3f}->{y[2]/1e6:.3f} GPU MB {x[4]/1e6:.3f}->{y[4]/1e6:.3f}")
