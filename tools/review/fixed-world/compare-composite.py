#!/usr/bin/env python3
import struct,sys,math,pathlib
root=pathlib.Path(sys.argv[1]);
a=(root/'composite-native.raw').read_bytes(); b=(root/'composite-fixed.raw').read_bytes()
assert len(a)==len(b)==800*450*8
ad=struct.iter_unpack('<4e',a);bd=struct.iter_unpack('<4e',b)
count=0;mean=0.;square=0.;near=0;mx=0.
for p,q in zip(ad,bd):
    assert all(map(math.isfinite,p+q));e=[abs(x-y)for x,y in zip(p[:3],q[:3])];count+=3;mean+=sum(e);square+=sum(x*x for x in e);near+=sum(x>.01 for x in e);mx=max(mx,*e)
print(f'Full composed native RGB channels={count} MAE={mean/count:.8f} RMSE={(square/count)**.5:.8f} above.01={near/count:.8f} max={mx:.8f}')
assert mean/count<.003 and near/count<.01
