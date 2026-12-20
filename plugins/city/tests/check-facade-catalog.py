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
parser.add_argument("--assets-only", action="store_true", help="Check art without generated city plans")
args = parser.parse_args()
plugin = Path(__file__).resolve().parents[1]
root = plugin.parents[1]/"games/harbor-district/data"
regions = [] if args.assets_only else [root/"maps"/name for name in ("smena",)]
for region in regions:
    plans = (region/"buildings.plan").read_bytes()
    magic, x, z, *sizes = struct.unpack_from('<4sii100I',plans)
    assert magic == b'VBP6' and (x,z) == (-500,-500)
    assert len(plans) == 412+sum(sizes) and sum(s>0 for s in sizes)>50
architecture = root.parents[2]/'plugins/buildings/textures'
assert not list(architecture.rglob('finishes.json'))
# Loose photos stay in the texture cache. The project owns the calibrated sheets.
assert not any((root.parent/'art/facades').rglob('*.png')), "Loose façade sources belong in the texture cache"
tools = plugin/'tools/textures'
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
            assert entry['source']==name+'.png' and entry['size']==[w,h]
            if 'family' in entry:
                tile = packer['pack_courses'](tile,round(128*entry['head']),measurements[entry['name']])
            with Image.open(architecture/(entry['name']+'.jpg')) as packed:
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

for family in ('poor','mid','rich','industrial','photo'):
    group = [f for f in facades if f['family']==family]
    check_sheet(family,4,2,group)
    if family in choices:
        assert choices[family]==[f['name'] for f in group]
for row,fit in zip(fits,facades):
    assert fit['name']==row['name']+'-facade' and fit['family']==row['family']
    cols,rows = fit['columns'],fit['rows']
    assert (cols,rows)==(2,4)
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
        assert not row['sign'] and 'sign' not in entry, entry['name']
        marquees = [mark for mark in entry.get('features', []) if mark['kind']=='marquee']
        # A fascia photograph carries one crop of its own board. A window photograph does not.
        expect = 1 if name in ('street','narrow','wide','fronts') and entry['kind']=='shop' else 0
        assert len(marquees)==expect, entry['name']
    bays.extend(records)
assert {'pharmacy','books','video','fast food','diner'}<=trades
assert len(catalog['bays']) == len(bays)
measured = json.loads((sheets/'photo-records.json').read_text())['textures']
photos = {entry['file']:entry for entry in catalog['textures']}
for entry in catalog['bays'] + catalog['panels']:
    file = entry['name']+'.jpg'
    assert file not in photos
    photos[file] = dict(entry, file=file, role=entry.get('role', entry['kind']))
for record in measured:
    assert all(photos[record['file']][k] == v for k,v in record.items()), record['file']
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
with Image.open(architecture/'doors.jpg') as image:
    w,h = image.width//4,image.height//4
    assert image.size==(4*w,4*h)
    for y in range(4):
        for x in range(4):
            tile = image.crop((x*w,y*h,(x+1)*w,(y+1)*h))
            assert max(ImageStat.Stat(tile).stddev)>1, (x,y)
print("PASS: building sheets, facade fits, street bays and doors.")
if regions:
    print("PASS: runtime facade plans.")
