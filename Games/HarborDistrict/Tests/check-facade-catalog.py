#!/usr/bin/env python3
"""Check urban photographs, runtime facade finishes and shared atlases."""
import argparse
import json
import math
from pathlib import Path
from runpy import run_path
import struct
from PIL import Image, ImageChops, ImageStat

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--assets-only", action="store_true", help="Check art without generated city plans or windows")
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]/"Data"
regions = [] if args.assets_only else [root/"Maps"/name for name in ("Smena",)]
for region in regions:
    plans = (region/"buildings.plan").read_bytes()
    magic, x, z, *sizes = struct.unpack_from('<4sii100I',plans)
    assert magic == b'VBP6' and (x,z) == (-500,-500)
    assert len(plans) == 412+sum(sizes) and sum(s>0 for s in sizes)>50
architecture = root.parents[2]/'Plugins/Buildings/Textures/Architecture'
assert not list(architecture.rglob('finishes.json'))
# Loose photos stay in the texture cache. The project owns the calibrated sheets.
assert not any((root.parent/'Art/Facades').rglob('*.png')), "Loose façade sources belong in the texture cache"
tools = root.parent/'Tools/Textures'
packer = run_path(str(tools/'pack-building-facades.py'))
sheets = packer['sheets']
catalog = json.loads((architecture/'catalog.json').read_text())
street = packer['records'](tools/'urban-street.csv')
for row in street:
    l,t,r,b = map(int,row['outer'].split(':'))
    assert 0<=l<r<=128 and 0<=t<b<=128, row

facades = catalog['facades']
fits = packer['records'](sheets/'fits.csv')
courses = packer['records'](sheets/'courses.csv')
assert [row['name'] for row in courses]==[row['name'] for row in fits]
measurements = {row['name']+'-facade':row['rows'] for row in courses}
assert len(facades)==len(fits)==len(measurements)
assert catalog['choices'] == packer['selections'](facades)
choices = {item['use']:item['names'] for item in catalog['choices']}
assert len(choices)==len(catalog['choices'])
assert set(choices)=={'poor','mid','rich','industrial','stucco','office','modern','historic',
                     'tower','apartments','brick','hotel'}
assert all(names and len(set(names))==len(names) for names in choices.values())
assert set().union(*choices.values()) == {f['name'] for f in facades}
assert {f['family'] for f in facades if 'family' in f} == {'poor','mid','rich','industrial','photo'}

for entry in facades+catalog['bays']+catalog['panels']:
    path = architecture/(entry['name']+'.jpg')
    assert path.parent == architecture and entry['quality']==packer['quality'], path
    with Image.open(path) as image:
        assert list(image.size)==entry['size'], path
        assert max(image.size) in (256,512) and min(image.size) in (128,256,512), path
        if entry.get('kind'):
            assert max(ImageStat.Stat(image).stddev)>1, path

def check_sheet(name, columns, rows, entries, size=(1024,1024)):
    with Image.open(sheets/(name+'.png')) as image:
        assert image.size==size and len(entries)==columns*rows
        w,h = image.width//columns,image.height//rows
        for i,entry in enumerate(entries):
            x,y = i%columns*w,i//columns*h
            tile = image.crop((x,y,x+w,y+h))
            assert entry['source']==name+'.png'
            if 'family' in entry:
                tile = packer['pack_courses'](tile,round(128*entry['head']),measurements[entry['name']])
                assert entry['size']==[w*2,h]
            else:
                assert entry['size']==[w,h]
            with Image.open(architecture/(entry['name']+'.jpg')) as packed:
                if 'family' in entry:
                    # Check all sixteen windows independently of the packing code.
                    margin = round(entry['left']*128)
                    head = round(entry['head']*128)
                    for n in range(8):
                        x,y = n%2*128,n//2*128
                        box = (x+margin,y+head,x+128-margin,y+128-head)
                        first = packed.crop(box)
                        second = packed.crop((box[0]+w,box[1],box[2]+w,box[3]))
                        ref = windows[pane_start[name]+n].crop((5,5,123,123)).resize(second.size,Image.Resampling.LANCZOS)
                        for a,b in [(tile.crop(box),first),(ref,second)]:
                            diff = ImageChops.difference(a.resize((32,32)),b.resize((32,32)))
                            assert max(ImageStat.Stat(diff).mean)<3,entry
                    packed = packed.crop((0,0,w,h))
                    if entry['ornament']:
                        tile = tile.crop((0,h-128,w,h))
                        packed = packed.crop((0,h-128,w,h))
                diff = ImageChops.difference(tile.resize((32,32)),packed.resize((32,32)))
                assert max(ImageStat.Stat(diff).mean)<3, entry


# An opening retains its frame. A projecting band and its dark contact
# stripe must disappear across the full width, including outside the jambs.
for sample in ('106:120:0:120:256:128', '106:120:120:106:136:120'):
    source = Image.new('L',(256,128),80)
    for x in (0,128):
        source.paste(40,(x+20,22,x+108,106))
        source.paste(230,(x+12,106,x+116,114))
        source.paste(5,(x+12,114,x+116,120))
    packed = packer['pack_courses'](source,22,sample)
    assert packed.crop((0,106,256,128)).getextrema()==(80,80)
    assert packed.crop((0,0,256,106))==source.crop((0,0,256,106))

windows = dict(packer['split_sheet']('windows',8,8,range(64)))
pane_start = dict(poor=0,mid=16,photo=16,rich=32,industrial=48)
for family in ('poor','mid','rich','industrial','photo'):
    group = [f for f in facades if f['family']==family]
    check_sheet(family,4,2,group)
    if family in choices:
        assert choices[family]==[f['name'] for f in group]
for row,fit,course in zip(fits,facades,courses):
    assert fit['name']==row['name']+'-facade' and fit['family']==row['family']
    cols,rows = fit['columns'],fit['rows']
    assert (cols,rows)==(4,4)
    assert fit['ornament']==bool(course['plain'])
    left,head,sill = fit['left'],fit['head'],fit['sill']
    assert left==int(row['left'])/128 and head==int(row['head'])/128 and sill==1-head
    assert min(left,head,1-sill)*128>=16, fit
    w,h = fit['size']
    glass = [math.floor(w*(1-2*left)/cols),math.floor(h*(sill-head)/rows)]
    assert glass == fit['windowPixels'] and min(glass)>=32, fit

assert [p['name'] for p in catalog['panels']] == [r['file'] for r in street]
assert [p['finish'] for p in catalog['panels']] == [r['finish'] for r in street]
assert {r['finish'] for r in street} == {'metal','mineral'}
assert all(p['size']==[256,256] for p in catalog['panels'])
bays = []
signs = set()
trades = set()
for name,cols,rows,size in [('street',2,4,(1024,1024)),('shops',4,8,(1024,1024)),
                             ('narrow',4,4,(1024,1024)),('wide',4,4,(2048,1024)),
                             ('fronts',4,2,(2048,512)),('docks',2,2,(1024,512))]:
    records = packer['records'](sheets/(name+'.csv'))
    entries = catalog['bays'][len(bays):len(bays)+cols*rows]
    check_sheet(name,cols,rows,entries,size)
    assert len(records)==len(entries)
    for row,entry in zip(records,entries):
        if entry['kind']=='shop':
            assert entry['trades']==row['trades'].split('|') and all(entry['trades'])
            trades.update(entry['trades'])
        if row['sign']:
            col,index = map(int,row['sign'].split(':'))
            assert 0<=col<6 and 0<=index<16
            assert entry['sign']==dict(collection=col,row=index)
            signs.add((col,index))
        else:
            assert 'sign' not in entry
    bays.extend(records)
assert len(signs)==32 and {'pharmacy','books','video','fast food','diner'}<=trades
assert len(catalog['bays']) == len(bays)
for row,bay in zip(bays,catalog['bays']):
    assert (row['file'],row['kind']) == (bay['name'],bay['kind'])
    width,height = bay['size']
    opening = list(map(int,row['opening'].split(':')))
    l,t,r,b = opening
    assert 0<=l<r<=width and 0<=t<b<=height, bay
    if bay['kind']=='shop':
        assert bay['frame']==list(map(int,row['outer'].split(':'))) and bay['glass']==opening, bay
        assert 3 < l < r < width-2 and 3 < t < b < height-4, bay
        x,y,u,v = bay['frame']
        assert 0<=x<l-3 and r<u<=width and 0<=y<t-1 and b+2<v<=height, bay
        assert bay['aspect']==width/height, bay
    else:
        assert bay['opening']==opening and 'glass' not in bay and 'aspect' not in bay, bay
assert {p.stem for p in architecture.rglob('*-facade.jpg')} == {f['name'] for f in facades}
for region,name,cols,rows in [(architecture,"doors",4,4)] + [(r,"street-windows",16,32) for r in regions]:
    with Image.open(region/(name+'.jpg')) as image:
        w,h = image.width//cols,image.height//rows
        assert image.size==(cols*w,rows*h)
        used = set()
        for y in range(rows):
            for x in range(cols):
                tile = image.crop((x*w,y*h,(x+1)*w,(y+1)*h))
                if max(ImageStat.Stat(tile).stddev)>1:
                    used.add((x,y))
        if name=='doors':
            assert len(used)==16
        else:
            # All home rooms are required. Commercial layouts depend on survey usage.
            base = {(x,y) for x,y in used if x<8 and y<16}
            assert {(x,y) for x in range(8) for y in range(4)} <= base
            assert used == {(x+dx,y+dy) for x,y in base for dx in (0,8) for dy in (0,16)}
print("PASS: building sheets, facade fits, street bays and doors.")
if regions:
    print("PASS: runtime facade plans and window cells.")
