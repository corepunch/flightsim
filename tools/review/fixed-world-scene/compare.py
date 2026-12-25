#!/usr/bin/env python3
"""Fresh-process actual native A/A and single-owner full scene A/B."""
import struct,sys,math,pathlib
root=pathlib.Path(sys.argv[1])
def compare(a,b):
    a=(root/a).read_bytes(); b=(root/b).read_bytes()
    assert len(a)==len(b)==800*450*8
    count=0;mean=0.;square=0.;near=0;mx=0
    for p,q in zip(struct.iter_unpack('<4e',a),struct.iter_unpack('<4e',b)):
        assert all(map(math.isfinite,p+q))
        e=[abs(x-y)for x,y in zip(p[:3],q[:3])]
        count+=3;mean+=sum(e);square+=sum(x*x for x in e);near+=sum(x>.01 for x in e);mx=max(mx,*e)
    return mean/count,near/count,(square/count)**.5,mx
ok=True
for site in range(2):
    base=compare(f'native-a-{site}.raw',f'native-b-{site}.raw')
    new=compare(f'native-a-{site}.raw',f'fixed-{site}.raw')
    print(f'Actual site{site} A/A MAE={base[0]:.8f} above.01={base[1]:.8f}; A/B MAE={new[0]:.8f} above.01={new[1]:.8f} RMSE={new[2]:.8f} max={new[3]:.8f}')
    ok &= base[0]<.001 and base[1]<.005 and new[0]<.003 and new[1]<.01
assert ok,"Native full frame must match without weakening the earlier failed composite gate."
