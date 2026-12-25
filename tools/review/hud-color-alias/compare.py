#!/usr/bin/env python3
"""Gate only against actually visible snapshots, fail closed for absent HUD."""
from pathlib import Path
import struct
p=Path('/tmp/hud-alias-out')
ok=True
for scale in (1,2,3):
    prefix=lambda m:p/f'{m}-{scale}'
    raw=lambda m:prefix(m).with_suffix('.bgra').read_bytes()
    def bmp(m):
        data=prefix(m).with_suffix('.bmp').read_bytes()
        off=struct.unpack_from('<I',data,10)[0]
        _,w,h,planes,bits,compression=struct.unpack_from('<IiiHHI',data,14)
        assert w==400*scale and abs(h)==224*scale and bits==32 and planes==1
        pixels=data[off:off+w*abs(h)*4]
        if h>0:pixels=b''.join(pixels[i*w*4:(i+1)*w*4] for i in reversed(range(h)))
        return pixels
    world,legacyBare,legacy,alias,bad=(raw('world'),bmp('snapshot-world'),bmp('snapshot'),raw('alias'),raw('srgb'))
    count=[0,0,0,0];total=[0,0];outside=[0,0];visible_legacy=visible_alias=0
    background_error=0
    for a,l,b,c,d in zip(*(struct.iter_unpack('<4B',x) for x in (world,legacyBare,legacy,alias,bad))):
        x=max(abs(l[i]-b[i]) for i in range(3))>4
        y=max(abs(a[i]-c[i]) for i in range(3))>4
        visible_legacy+=x;visible_alias+=y
        count[0]+=x and y;count[1]+=x or y
        if x or y:total[0]+=sum(abs(c[i]-b[i]) for i in range(3));total[1]+=sum(abs(d[i]-b[i]) for i in range(3))
        else:
            outside[0]+=1
            outside[1]+=max(abs(b[i]-c[i]) for i in range(3))>3
            background_error+=max(abs(a[i]-l[i]) for i in range(3))>3
    iou=count[0]/max(1,count[1]);mae=total[0]/max(1,3*count[1]);wrong=total[1]/max(1,3*count[1])
    ds=all(prefix('world').with_suffix(x).read_bytes()==prefix('alias').with_suffix(x).read_bytes() for x in ('.depth','.stencil'))
    print(scale,'UI',visible_legacy,visible_alias,'IoU',iou,'alias MAE',mae,'negative sRGB MAE',wrong,'outside changes',outside[1],'world control mismatches',background_error,'depth+stencil exact',ds,flush=True)
    ok &= visible_legacy>100 and visible_alias>100 and iou>=.97 and mae<=4 and wrong>mae+5 and outside[1]<=2 and background_error<=2 and ds
raise SystemExit(0 if ok else 1)
