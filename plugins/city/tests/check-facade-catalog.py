#!/usr/bin/env python3
"""Check urban photographs, runtime facade finishes and shared atlases."""
import argparse
import hashlib
import json
import math
from pathlib import Path
from runpy import run_path
import struct
from PIL import Image, ImageChops, ImageStat

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--assets-only", action="store_true", help="Check art without generated city plans")
parser.add_argument("--require-master-sheets", action="store_true", help="Also require exact private source inputs and run the original pixel comparisons")
args = parser.parse_args()
plugin = Path(__file__).resolve().parents[1]
root = plugin.parents[1]/"games/harbor-district/data"
regions = [] if args.assets_only else [root/"maps"/name for name in ("smena",)]
for region in regions:
    plans = (region/"buildings.plan").read_bytes()
    authored = json.loads((root.parent/"maps"/(region.name.capitalize()+".json")).read_text())
    extent = authored.get("sizeMeters",1000)
    count = (extent//100)**2
    magic, x, z, *sizes = struct.unpack_from(f'<4sii{count}I',plans)
    assert magic == b'VBP6' and (x,z) == (-extent//2,-extent//2)
    assert len(plans) == 12+4*count+sum(sizes) and sum(s>0 for s in sizes)>50
architecture = root.parents[2]/'plugins/buildings/textures'
# All district portfolios consume already calibrated source materials.
import sys
sys.path.insert(0,str(plugin/'tools'))
from city.buildings.art_direction import profiles,district_styles,validate_ground_sections
profile_ids=profiles(architecture)
art_plan=json.loads((root.parent/'maps/Smena.json').read_text())
assigned=district_styles(art_plan)
assert len(assigned)==25 and len(set(assigned.values()))==25 and set(assigned.values())==set(profile_ids.values())
assert not list(architecture.rglob('finishes.json'))
# Loose photos stay in the texture cache. The project owns the calibrated sheets.
assert not any((root.parent/'art/facades').rglob('*.png')), "Loose façade sources belong in the texture cache"
tools = plugin/'tools/textures'
sys.path.insert(0,str(tools))
packer = run_path(str(tools/'pack-building-facades.py'))
sheets = packer['sheets']
masters = run_path(str(tools/'facade_masters.py'))
master_receipts = masters['lock']()
if args.require_master_sheets:
    masters['verify_all'](sheets, master_receipts)
source_checks = set()
catalog = json.loads((architecture/'catalog.json').read_text())
# Physical cladding requires both a valid section and an opaque, calibrated
# material on a fitted grid. Absence of the optional layer is a flush facade.
sections=json.loads((architecture/'district-art.json').read_text())['groundSectionsMetres']
validate_ground_sections([],catalog['facades'])
for bad in ([dict(sections[0],face=.21)], [dict(sections[0],cap=.11)], [dict(sections[0],bandHeight=0)],
            [dict(sections[0],masonryPx={'limestone':[0,0,10000,10000]})],
            [dict(sections[0],masonryPx={'limestone':[0,0,256,256]})],
            [dict(sections[0],masonryPx={'missing-stone':[0,0,10,10]})],
            [*sections,sections[0]]):
    try: validate_ground_sections(bad,catalog['facades'])
    except ValueError: pass
    else: raise AssertionError(f'Invalid physical ground section accepted: {bad}')
# No inference of floor UVs at runtime; round-trip the explicit numbered config.
upper = [dict(entry) for entry in catalog['facades']]
for entry in upper:
    entry.pop('floorStrips',None)
    if 'calibrationSize' in entry:
        entry['size']=entry.pop('calibrationSize')
packer['apply_floor_strips'](upper)
assert [packer['runtime_photo_record'](entry) for entry in upper] == catalog['facades'], 'Runtime floor rectangles differ from authoring configuration'

street = packer['records'](tools/'urban-street.csv')
for row in street:
    l,t,r,b = map(int,row['outer'].split(':'))
    assert 0<=l<r<=128 and 0<=t<b<=128, row

authoring = json.loads((sheets/'photo-records.json').read_text())
individual = {row['name']:row for row in authoring['storefronts'] if row.get('sourcePhoto')}
assert len(individual)==sum(bool(row.get('sourcePhoto')) for row in authoring['storefronts'])
fits = [row for row in authoring['facades'] if 'family' in row]
facades = [entry for entry in catalog['facades'] if 'family' in entry]
measurements = {row['name']+'-facade':row['courses'] for row in fits}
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
        if entry['name'] in individual:
            assert all(128<=n<=512 and n%16==0 for n in image.size), path
        else:
            assert max(image.size) in (256,512) and min(image.size) in (128,256,512), path
        if entry.get('kind'):
            assert max(ImageStat.Stat(image).stddev)>1, path

def check_sheet(name, columns, rows, entries, size=(1024,1024), source_records=None):
    filename = name + '.png'
    src = masters['check_products'](filename, entries, architecture, master_receipts, args.require_master_sheets)
    if src is None:
        # The exact JPEG bytes AND full calibrated records above match the approved source-checked run.
        w,h = master_receipts[filename]['pixels']
        assert (w,h) == size and len(entries) == columns*rows
        assert all(e['source']==filename and e['size']==[w//columns,h//rows] for e in entries)
        return
    if filename in master_receipts:
        source_checks.add(filename)
    with Image.open(src) as image:
        assert image.size==size and len(entries)==columns*rows
        w,h = image.width//columns,image.height//rows
        for i,entry in enumerate(entries):
            x,y = i%columns*w,i//columns*h
            tile = image.crop((x,y,x+w,y+h))
            assert entry['source']==name+'.png' and entry['size']==[w,h]
            if 'family' in entry:
                tile = packer['pack_courses'](tile,round(128*entry['head']),measurements[entry['name']])
            with Image.open(architecture/(entry['name']+'.jpg')) as packed:
                if source_records is not None:
                    features = packer['mapped_features'](tile,source_records[i])
                    assert features==entry['features'], entry['name']
                    original = tile.copy()
                    marks=features+source_records[i].get('prints',[])
                    tile = packer['letter_marquees'](tile,marks)
                    for mark in marks:
                        if mark.get('lettering'):
                            crop = packer['marquee_bounds'](tile,mark)
                            blank, expected, actual = (im.crop(crop) for im in (original,tile,packed))
                            difference = ImageStat.Stat(ImageChops.difference(actual,expected)).mean
                            unlettered = ImageStat.Stat(ImageChops.difference(actual,blank)).mean
                            assert max(difference)<4 and sum(difference)<sum(unlettered), entry['name']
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

# Bright lettering and dark trim must not determine a colored panel's paint.
for rgb in ((48,56,66),(206,56,48)):
    sign = Image.new('RGB',(140,80),'white')
    sign.paste('black',(10,10,130,70))
    sign.paste(rgb,(13,13,127,67))
    sign.paste('white',(26,23,114,57))
    mark = dict(u0=10/140,v0=10/80,u1=130/140,v1=70/80)
    assert packer['marquee_paint'](sign,mark)==int.from_bytes(bytes(rgb),'big')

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
    assert left==row['left']/128 and head==row['head']/128 and sill==1-head
    assert min(left,head,1-sill)*128>=16, fit
    w,h = fit['size']
    glass = [math.floor(w*(1-2*left)/cols),math.floor(h*(sill-head)/rows)]
    assert glass == fit['windowPixels'] and min(glass)>=32, fit

assert [p['name'] for p in catalog['panels']] == [r['file'] for r in street]
assert [p['finish'] for p in catalog['panels']] == [r['finish'] for r in street]
assert {r['finish'] for r in street} == {'metal','mineral','residential'}
# Physical scans opt into the house palette only; they are not random civic/industrial panels.
assert {p['name']:p['tileMeters'] for p in catalog['panels'] if p['finish']=='residential'} == {
    'villa-roof':2.5, 'bungalow-siding':1.57,
    'painted-weatherboard':1.8, 'weathered-blue-siding':1.0, 'slate-roof':3.0,
    'roof-weathered-tile':3.0,'roof-modern-tile':8.0,'roof-zinc-seam':1.8}
assert all(p['size']==([512,512] if p['name']=='roof-modern-tile' else [256,256]) for p in catalog['panels'])
# Runtime roofing maps: exact CC0 provenance, physically measured size,
# paired color and GL normal, and measured repeat boundaries. Reject the old
# Roof Slates 03 scan whose top/bottom mean discontinuity was ~82 levels.
roof_receipt=json.loads((architecture.parent/'art/roof-sources.json').read_text())
roof_panels={p['name']:p for p in catalog['panels'] if p.get('roofKind')}
assert len(roof_panels)==5 and set(roof_panels)==set(roof_receipt['roofs'])
for name,panel in roof_panels.items():
    record=roof_receipt['roofs'][name]
    for key in ('tileMeters','roofKind','normalMap','normalIntensity'):
        assert record[key]==panel[key],(name,key)
    assert record['source']['license']=='CC0-1.0' and record['source']['url'].startswith('https://polyhaven.com/a/')
    assert 0<panel['normalIntensity']<=.6
    for channel,f in record['source']['files'].items():
        path=architecture/f['file'];assert hashlib.sha256(path.read_bytes()).hexdigest()==f['sha256']
        with Image.open(path) as im:
            assert im.mode=='RGB' and list(im.size)==[f['size']]*2
            # A tileable scan may have actual edge detail, but a seam must not
            # jump dramatically above local adjacent-texel gradients.
            for axis in (im,im.transpose(Image.Transpose.TRANSPOSE)):
                w,h=axis.size
                edge=sum(ImageStat.Stat(ImageChops.difference(axis.crop((0,0,w,1)),axis.crop((0,h-1,w,h)))).mean)/3
                adjacent=sum(ImageStat.Stat(ImageChops.difference(axis.crop((0,0,w,h-1)),axis.crop((0,1,w,h)))).mean)/3
                assert edge<=max(4.,2.6*adjacent),(name,channel,edge,adjacent)
print('PASS: five CC0 calibrated roof coverings and corresponding normal maps have continuous measured repeats.')
bays = []
trades = set()
for name,cols,rows,size in [('street',2,4,(1024,1024)),('shops',4,8,(1024,1024)),
                             ('narrow',4,4,(1024,1024)),('wide',4,4,(2048,1024)),
                             ('fronts',4,2,(2048,512)),('docks',2,2,(1024,512))]:
    records = [row for row in authoring['storefronts'] if row['source']==name]
    entries = catalog['bays'][len(bays):len(bays)+cols*rows]
    check_sheet(name,cols,rows,entries,size,records)
    assert len(records)==len(entries)
    for row,entry in zip(records,entries):
        if entry['kind']=='shop':
            assert entry['trades']==row['trades'] and all(entry['trades'])
            trades.update(entry['trades'])
        assert 'sign' not in row and 'sign' not in entry, entry['name']
        marquees = [mark for mark in entry.get('features', []) if mark['kind']=='marquee']
        assert len(marquees)==int(entry['kind']=='shop'), entry['name']
        if name=='shops':
            assert marquees[0]['lettering'].strip(), entry['name']
    bays.extend(records)
# Individual CC0 photos may be a window-only display or painted sign without
# a physical marquee; original grid/sheet checks above remain unchanged.
for row in individual.values():
    entry=catalog['bays'][len(bays)]
    assert row['license']=='CC0-1.0' and row['sourceURL'].startswith('https://'),row['name']
    assert len(row['sourceSHA256'])==64 and all(c in '0123456789abcdef' for c in row['sourceSHA256']),row['name']
    assert len(row['sourceQuadPixels'])==4 and all(len(q)==2 for q in row['sourceQuadPixels']),row['name']
    assert entry['trades']==row['trades'] and entry['kind']=='shop',row['name']
    assert bool(entry.get('tradeOnly'))==bool(row.get('tradeOnly',True)),row['name']
    if row.get('variantOf'):
        parent=individual[row['variantOf']]
        assert row['source']==parent['source'] and not parent.get('variantOf') and entry['tradeOnly'],row['name']
        for field in ('sourceURL','sourceSHA256','sourceQuadPixels','photoAuthor','license','bounds','outer','opening'):
            assert row[field]==parent[field],row['name']
    if survey:=row.get('packedSurvey'):
        path=architecture/(row['name']+'.jpg')
        assert entry['source']==path.name and hashlib.sha256(path.read_bytes()).hexdigest()==survey['sha256']
        assert {'door','window'}<={m['kind'] for m in entry['features']} and row['bounds']==[0,0,*entry['size']]
        l,t,r,b=survey['crop'];w,h=survey['originalSize']
        assert 0<=l<r<=w and 0<=t<b<=h and row['sourceQuadPixels']==[[l,t],[r,t],[r,b],[l,b]]
    else:
        check_sheet(row['source'],1,1,[entry],tuple(entry['size']),[row])
    assert len([m for m in entry['features'] if m['kind']=='marquee'])<=1,row['name']
    trades.update(entry['trades']);bays.append(row)
assert {'pharmacy','books','video','fast food','diner'}<=trades
assert len(catalog['bays']) == len(bays)
# All six authored pavilion categories must resolve by their exact shop label;
# this makes unknown or missing required photo groups a test failure.
for trade in ('sports','gifts','ice cream','coffee','bicycle','market'):
    assert any(trade in entry.get('trades',[]) for entry in catalog['bays']),trade
assert [b['name'] for b in catalog['bays'] if b['kind']=='shop' and not b.get('tradeOnly')]==[b['name'] for b in catalog['bays'] if b['kind']=='shop' and b['name'] not in individual]
measured = authoring['textures']
assert all(entry['role']=='ad' for entry in catalog['textures'])
photos = {entry['file']:entry for entry in catalog['textures']}
assert len(photos)==len(catalog['textures'])
assert len({record['file'] for record in measured})==len(measured)
for entry in catalog['bays'] + catalog['panels']:
    file = entry['name']+'.jpg'
    assert file not in photos
    photos[file] = dict(entry, file=file, role=entry.get('role', entry['kind']))
assert set(photos) == {entry['file'] for entry in measured} | {
    entry['name']+'.jpg' for entry in catalog['bays']+catalog['panels']}
for record in measured:
    assert all(photos[record['file']][k] == v for k,v in record.items()), record['file']
full = [row for row in authoring['facades'] if 'family' not in row]
fronts = [entry for entry in catalog['facades'] if 'family' not in entry]
assert len({entry['name'] for entry in catalog['facades']})==len(catalog['facades'])
# These nine CC0 originals are reconstructed from surveyed window openings;
# don't conflate different horizontal crops of a single original with donors.
survey=run_path(str(tools/'photo_elevations.py'))
recipe=json.loads(survey['MANIFEST'].read_text())
new_fronts=list(survey['elevation_records']())
warp=run_path(str(tools/'rectify_floor_photos.py'))
strips=json.loads((sheets.parent/'floor-strips.json').read_text())
stamps=json.loads((sheets.parent/'floor-photo-calibration.json').read_text())
assert len(stamps)==len(strips)==len([f for f in fronts if f.get("floorStrips")]) and set(stamps)==set(strips)
assert sorted(s['id'] for rs in strips.values() for s in rs)==list(range(1,145))
assert len(set(e['sourceSHA256'] for e in recipe['images']))==len(recipe['images'])
assert recipe['license']=='CC0-1.0' and len(recipe['archiveSHA256'])==64
for art,front in zip(recipe['images'],new_fronts):
    path=architecture/art['file']
    assert stamps[front['name']]['source']==art['sha256']
    with Image.open(path) as image:
        assert list(image.size)==front['size'] and max(image.size)<=512
        assert min(ImageStat.Stat(image.convert('RGB')).stddev)>10
    assert len(front['features'])>=8
    for mark in front['features']:
        assert 0<=mark['u0']<mark['u1']<=1 and 0<=mark['v0']<mark['v1']<=1
        assert mark['kind']=='window' and 0<mark['depth']<=.5
# Retain the old rectified-photo goldens as source measurements. Clean
# consumers verify actual shipping JPEGs; the authoring archive can replay them.
lock=json.loads((sheets.parent/'runtime-photo-lock.json').read_text())
assert set(lock)=={r['file'] for r in full}
originals=list(packer['surveyed_photo_records']())
assert len(originals)+len(new_fronts)==len(fronts)
for before,runtime in zip(originals+new_fronts,fronts):
    name=before['name']; file=name+'.jpg'; path=architecture/file
    measured=lock.get(file)
    actual=hashlib.sha256(path.read_bytes()).hexdigest()
    if measured:
        assert actual==measured['runtimeSHA256'] and len(measured['sha256'])==64,name
        assert before['size']==measured['size']==runtime['calibrationSize'],name
    with Image.open(path) as image:
        assert list(image.size)==runtime['size'] and max(image.size)<=512,name
    if name in strips:
        assert len(stamps[name]['source'])==64
        assert (measured['sha256'] if measured else actual)==stamps[name]['rectified'],name
        before=warp['apply_one'](before,strips[name])
    assert packer['runtime_photo_record'](before)==runtime,name
assert {p.stem for p in architecture.rglob('*-facade.jpg')} == {f['name'] for f in facades}
with Image.open(architecture/'doors.jpg') as image:
    w,h = image.width//4,image.height//4
    assert image.size==(4*w,4*h)
    for y in range(4):
        for x in range(4):
            tile = image.crop((x*w,y*h,(x+1)*w,(y+1)*h))
            assert max(ImageStat.Stat(tile).stddev)>1, (x,y)
print(f"PASS: building fits, street bays and doors. All archived facade product hashes matched; "
      f"{len(source_checks)} large source sheets available for additional full pixel comparisons.")
if regions:
    print("PASS: runtime facade plans.")
