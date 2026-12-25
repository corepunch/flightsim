#!/usr/bin/env python3
"""Strict high precision native comparison, per light, per repeated launch."""
import collections, json, math, pathlib, re, statistics, struct, sys
root = pathlib.Path(sys.argv[1])
width=height=512
labels=('baseline1','uniform1','uniform2','baseline2','baseline3','uniform3')
mem=collections.defaultdict(list)
for label in labels:
    text=(root/f'{label}.log').read_text()
    for phase in ('scene','first-day','steady','scene-released','renderer-released'):
        m=re.search(r'^MEM '+phase+r' physical=(\d+) resident=(\d+) liveHeap=(\d+) liveBlocks=(\d+) gpuAllocated=(\d+)$',text,re.M)
        assert m,(label,phase)
        row=tuple(map(int,m.groups()))
        empty=tuple(map(int,re.search(r'^MEM empty physical=(\d+) resident=(\d+) liveHeap=(\d+) liveBlocks=(\d+) gpuAllocated=(\d+)$',text,re.M).groups()))
        mem[(label.rstrip('123'),phase)].append(tuple(v-e for v,e in zip(row,empty)))
for phase in ('scene','first-day','steady','scene-released','renderer-released'):
    for key in ('baseline','uniform'):
        rows=mem[key,phase]
        print('MEM delta',phase,key,'median',tuple(round(statistics.median(col)) for col in zip(*rows)),'all',rows)
print('MEM columns: physical,resident,liveHeap,liveBlocks,Metal.currentAllocatedSize, bytes except liveBlocks')

def srgb(x):
    x=max(0,min(1,x))
    return round(255*(12.92*x if x<=.0031308 else 1.055*x**(1/2.4)-.055))

def pixels(label,i):
    raw=(root/f'{label}-{i}.raw').read_bytes()
    assert len(raw)==width*height*8
    p=list(struct.iter_unpack('<4e',raw));assert all(math.isfinite(c) for x in p for c in x)
    return p
ok=True
for i in range(3):
    master=pixels('baseline1',i)
    coverage=sum(sum(x[:3])>1e-4 for x in master)
    assert coverage>width*height*.3,(i,coverage)
    # Verify every visible panel across original/copy, every authored finish
    # and paint is alive, not black failed shader compilation.
    for row in range(6):
        for col in range(5):
            x=round(width*(.5+(col-2)*.4/2.2));y=round(height*(.5+(row-2.5)*.333/2.2))
            region=[master[(y+dy)*width+x+dx] for dy in range(-4,5) for dx in range(-4,5)]
            assert sum(sum(p[:3])>1e-4 for p in region)>75,(i,row,col)
    for label in labels:
        p=pixels(label,i)
        common=union=changed=0;total=maximum=0.0
        for a,b in zip(master,p):
            u=sum(a[:3])>1e-4;v=sum(b[:3])>1e-4;common+=u and v;union+=u or v
            dif=tuple(abs(x-y) for x,y in zip(a,b));maximum=max(maximum,max(dif));total+=sum(dif);changed+=sum(x!=0 for x in dif)
        print(f'PIXEL light={i} baseline1 vs {label} common={common} union={union} changedRGBA={changed} MAE={total/(width*height*4):.10f} max={maximum:.10f}')
        ok &= common==union==coverage and changed==0
        if label in ('baseline1','uniform1'):
            (root/f'{label}-{i}.ppm').write_bytes(f'P6\n{width} {height}\n255\n'.encode()+bytes(srgb(c) for pixel in p for c in pixel[:3]))
print('Strict all-component native parity:',ok)
assert ok, 'Native parity not established; no migration or memory claim'
