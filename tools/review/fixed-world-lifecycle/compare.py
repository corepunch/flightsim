#!/usr/bin/env python3
"""Compare actual linear half-float Metal frames; coverage, exact RGB, energy."""
import math,pathlib,struct,sys
root=pathlib.Path(sys.argv[1])
edge=320
data={}
for name in ('stock','legacy','fixed'):
    raw=(root/f'{name}.raw').read_bytes()
    assert len(raw)==edge*edge*8
    data[name]=tuple(struct.iter_unpack('<4e',raw))
    assert all(math.isfinite(c) for pixel in data[name] for c in pixel)
def compare(a,b):
    common=near=union=0; abs_total=0;energy_a=energy_b=0
    for p,q in zip(data[a],data[b]):
        v=sum(p[:3]);w=sum(q[:3]);energy_a+=v;energy_b+=w
        union+=v>1e-4 or w>1e-4
        if v>1e-4 and w>1e-4:
            common+=1;e=sum(abs(x-y) for x,y in zip(p[:3],q[:3]))/3
            abs_total+=e;near+=e<.01
    print(f'{a} vs {b}: common={common} union={union} MAE={abs_total/max(common,1):.8f} near={near/max(common,1):.6f} energyRatio={energy_b/max(energy_a,1e-10):.6f}')
    return common>edge*edge*.5 and common==union and abs_total/common<.003 and near/common>.99 and abs(energy_a-energy_b)/energy_a<.01
def srgb(x):
    x=max(0,min(1,x))
    return round(255*(12.92*x if x<=.0031308 else 1.055*x**(1/2.4)-.055))
for name,pixels in data.items():
    # Compact inspection images are derived from actual native frame bytes.
    (root/f"{name}.ppm").write_bytes(f"P6\n{edge} {edge}\n255\n".encode()+bytes(srgb(c) for pixel in pixels for c in pixel[:3]))
ok=compare('legacy','stock')&compare('legacy','fixed')
assert ok, "Native pixel parity not established; source/owner counters cannot justify migration"
