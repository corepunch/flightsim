#!/usr/bin/env python3
"""Check shipping photos before running the standalone Mac Metal review."""
from hashlib import md5, sha256
from pathlib import Path
import json
import re
from PIL import Image, ImageChops, ImageStat

plugin = Path(__file__).resolve().parents[1]
kit = plugin.parents[1]/'plugins/buildings'
folder = kit/'textures'
# Checksums of the shipping 512 px JPEGs derived from the credited Poly Haven maps.
originals = {
    'concrete_floor_02': 'c69f4678b8152ceafb01412e8891bbeb',
    'concrete_wall_006': '77085a0f4abbc9d85c95e9632808fa0f',
    'metal_plate_02': '83385a8e0e0cc87f29d6f6be6e741063',
    'plastered_wall_02': '72c5a79b3605a949cbcfd59e0af99bc7',
    'red_brick_03': '9fb3befcbdf471ab31e48b49096c77f2',
}
for asset, digest in originals.items():
    path = folder / (asset+'.jpg')
    assert md5(path.read_bytes()).hexdigest() == digest, path
    assert Image.open(path).size == (512,512), path


def check_window_edges(photo, transposed, mark, path):
    # Catalog V starts at the bottom. Check the actual JPEG independently
    # of the renderer so a shifted cut and its matching UVs cannot pass together.
    w, h = photo.size
    left, right = (round(mark[k]*w) for k in ('u0','u1'))
    top, bottom = (round((1-mark[k])*h) for k in ('v1','v0'))

    def check_edge(image, start, end, edge):
        # Compare parallel lines two pixels apart. Allow two pixels of drift
        # along a photographed frame and exclude the corners.
        lo, hi = max(1,edge-2), min(image.height-1,edge+3)
        a = image.crop((start+2,lo-1,end-2,hi-1))
        b = image.crop((start+2,lo+1,end-2,hi+1))
        contrast = ImageChops.difference(a,b).resize((1,hi-lo),Image.Resampling.BOX)
        assert contrast.getextrema()[1] >= 10, (path,mark,edge)

    for edge in (top,bottom):
        check_edge(photo,left,right,edge)
    for edge in (left,right):
        check_edge(transposed,top,bottom,edge)


# The viewer and map share full fronts. Every measured cut must stay inside its JPEG.
catalog = json.loads((folder/'catalog.json').read_text())
records = catalog['textures']
facades = [entry for entry in catalog['facades'] if 'family' not in entry]
fronts = [entry for entry in facades if entry['role'] in ('upper','office','strip')]
assert {entry['role'] for entry in facades} == {'upper','office','strip','civic','church','pub','industrial'}
assert any(p.get('role')=='wall' for p in catalog['panels'])
for record in records:
    path = folder/record['file']
    with Image.open(path) as image:
        assert record['role']=='ad' and image.format=='JPEG' and max(image.size)==512, path
# Newly added straight photographs are deliberately smaller than legacy
# 1024px plates. Verify the approved per-photo resolution, not an upscale.
compact={r['file']:r for r in json.loads((kit/'art/elevation-sources.json').read_text())['images']}
for entry in facades:
    path = folder/(entry['name']+'.jpg')
    with Image.open(path) as image:
        assert image.format=='JPEG' and list(image.size)==entry['size'], path
        if path.name in compact:
            assert list(image.size)==compact[path.name]['loadedSize'] and max(image.size)<=512, path
        else:
            # The legacy whole-front photographed calibration is kept exactly
            # while the runtime texture has a strict 512-pixel budget.
            assert max(image.size)==512 and max(entry['calibrationSize'])==1024, path
            old=entry['calibrationSize'];actual=entry['size']
            assert [int(k*512/max(old)+.5) for k in old]==actual
            for strip in entry.get('floorStrips',[]):
                from math import ceil,floor
                x0,y0,x1,y1=strip['masonryPx'];W,H=old;w,h=actual
                expected=[ceil(x0*w/W),ceil(y0*h/H),floor(x1*w/W),floor(y1*h/H)]
                assert strip['masonryRasterPx']==expected and min(expected[2]-expected[0],expected[3]-expected[1])>=2
        if entry in fronts:
            photo = image.convert('L')
            transposed = photo.transpose(Image.Transpose.TRANSPOSE)
    assert entry['rows']==1 and any(m['kind']=='window' for m in entry['features']), path
    for m in entry['features']:
        if entry in fronts and m['kind']=='window':
            check_window_edges(photo,transposed,m,path)

for entry in facades+catalog['bays']+catalog['panels']+records:
    marks = entry.get('features', [])
    assert len({tuple(sorted(mark.items())) for mark in marks})==len(marks), entry
    for m in marks:
        assert 0<=m['u0']<m['u1']<=1 and 0<=m['v0']<m['v1']<=1 and m['depth']>0, (entry,m)

# A marquee uses a nonempty crop of its own photograph and a solid edge color.
finishes = set()
for entry in facades+catalog['bays']:
    for mark in entry.get('features', []):
        if mark['kind'] != 'marquee':
            continue
        finish, edge = mark['finish'], mark['edgeRGB']
        finishes.add(finish)
        assert type(edge) is int and 0<=edge<=0xFFFFFF, (entry,mark)
        with Image.open(folder/(entry['name']+'.jpg')) as image:
            w,h = image.size
            l,r = (round(mark[k]*w) for k in ('u0','u1'))
            t,b = (round((1-mark[k])*h) for k in ('v1','v0'))
            assert min(r-l,b-t)>1, (entry,mark)
            crop = image.crop((l,t,r,b))
            assert max(ImageStat.Stat(crop).stddev)>1, (entry,mark)
assert finishes == {'smooth','ribbed','weathered'}

# Packed grids of complete window bays and storeys.
fragments = {
    'gallery-facade': 'e88c3c1ff44f7ae61aec36674a62e409',
    'concrete-facade': '82f4175594ac1a77c0f44b7f73e24da5',
    'ochre-facade': '29764cb460138244357317ee8d68ddd6',
    'loggia-facade': '34d495e4d95945b2c37ce41ed42e3471',
    'pebble-facade': '3f131f5dc831d4e8690be1b6a6e476c1',
    'slate-facade': '8bacbfaa612f12919e060dd1f262d418',
    'whitewash-facade': '8b1e1e1978f8e1d354d2d9bd6319b9f7',
    'oxide-facade': 'fed354a21f322de5602a671f3b18e29b',
    'terrace-facade': 'e707c2b2b5188ac09fe05b32af66c7ab',
    'buff-facade': 'daa099f35c4e45470cee2d2d3ab5f8d1',
    'claret-facade': '1fd5fdf57622b1ebfbee3b454b12da1b',
    'cream-facade': '0a09f0e65dbda1ce10f9b885faa2a0bd',
    'blinds-facade': '1e59baa824a0e2e8efe26d1c40d80545',
    'balcony-facade': 'cb6f4d2f6f4db967a16ae985bfc6e223',
    'court-facade': 'b829e301ad6ba1bacf0e913cfff1dc21',
    'inlay-facade': '4dcf85f3d87470adf8c4d34f4262246d',
    'ivory-facade': 'e2e37615b40168ccf250c5797ce75675',
    'azure-facade': '20d0bfe6fbe1a179a2b3749c37f96c33',
    'jade-facade': '2ec6a8bda52ccb2648d46ea634221aad',
    'dock-facade': 'fce7a9122a9caa7dccfafbe6811e00fd',
    'ribbon-facade': 'dea3c55df49b697c04ceddda4d4b5463',
    'alabaster-facade': '6808757944a80c0ecc16d0c8cfeb8328',
    'granite-facade': 'a0a015150a2c3a367fdb7c22ced61cf1',
    'limestone-facade': 'eb52b22261ff71334c5443ae0c768100',
    'mill-facade': '2844a08694cfbc714141b5030a73447e',
    'works-facade': '1c3d0a469059888e01e908f9c17a3d62',
    'quay-facade': 'd4d2149f372ecc56ed412b409a72c492',
    'steel-facade': '0bbd057fce7acd2d42a80c44f2c43c82',
    'curtain-facade': 'f1b1fc2d4035023636e2807afd56fdf2',
    'graphite-facade': '3f6f49a79cc871c8dea25ebb5a546e0d',
    'foundry-facade': 'b709a8cebfb2aa9fe97e37859154a20b',
    'casting-facade': 'f38358b23df4ecdc5dcf973d4a2d03b1',
    'stained-facade': 'd482c8a2924ddc2bee25156c2f91f0f0',
    'cracked-facade': '635cfcea219647437bb4563ef24621be',
    'punched-facade': '2c0b370da22b61bcce9aa043ee3ccb71',
    'ledger-facade': 'deadfb148c280d1728630b27c957139b',
    'clerestory-facade': '6560b447008fffdb158b59854a047c54',
    'course-facade': 'af69b630ff43cc2f5119eb691a9f0b47',
    'pier-facade': '7560bc311ccbe94ebf45663c732cc76e',
    'shaft-facade': '8f0d262e1fbc0bea83267a221c5b579b',
}
assert {f['name'] for f in catalog['facades'] if 'family' in f} == set(fragments)


def check_grid(path):
    with Image.open(path) as im:
        # The two sides of each mortar joint should agree to within JPEG noise.
        for axis in (im, im.transpose(Image.Transpose.TRANSPOSE)):
            left = axis.crop((0,0,1,axis.height))
            right = axis.crop((axis.width-1,0,axis.width,axis.height))
            assert max(ImageStat.Stat(ImageChops.difference(left,right)).mean) < 4, path

for fit in catalog['facades']:
    if 'family' not in fit:
        continue
    path = folder/(fit['name']+'.jpg')
    assert md5(path.read_bytes()).hexdigest() == fragments[fit['name']], path
    assert fit['columns'] >= 2 and fit['rows'] >= 4, path
    check_grid(path)

assets = set(originals) | {'panes','doors','rooms'}
packed = [entry['name'] for group in ('facades','panels','bays') for entry in catalog[group]]
assert len(set(packed))==len(packed) and set(packed).isdisjoint(assets)
assert {item['name'] for item in catalog['shared']} == assets
for item in catalog['shared']:
    with Image.open(folder/(item['name']+'.jpg')) as image:
        assert list(image.size)==item['size'], item
expected = {name+'.jpg' for name in assets.union(packed)} | {'catalog.json','storefront-relief.json','district-art.json','street-art-pages.json',*(f'street-art-{i}.png' for i in range(8))}
photos = {record['file'] for record in records}
assert len(photos)==len(records) and expected.isdisjoint(photos)
expected |= photos | {'roof_gravel.jpg','canopy_metal.jpg'}
expected |= {p['normalMap'] for p in catalog['panels'] if p.get('roofKind')}
faces = ('px','nx','py','ny','pz','nz')
expected |= {side+'.png' for side in faces} | {'Entrance.png','Front.png','Roof.png','Side.png'}
# Original landmark raster recipe is tiny and additive. The calibrated upper
# limestone alias deliberately references an existing fitted image, not a
# duplicated bitmap or an ordinary random facade portfolio entry.
landmarks = json.loads((folder/'landmark-elevations.json').read_text())
assert landmarks['version']==1
assert {r['file'] for r in landmarks['materials']}=={'landmark-ashlar.jpg','landmark-stained-glass.jpg','landmark-clock.jpg'}
assert {r['file'] for r in landmarks['elevations']}=={'limestone-facade.jpg'}
for row in landmarks['materials']:
    with Image.open(folder/row['file']) as image:
        assert list(image.size)==row['size']==[256,256] and image.mode=='RGB'
    expected.add(row['file'])
expected.add('landmark-elevations.json')
for row in landmarks['elevations']:
    assert row['file'] in expected and row['rows']==1 and len(row['floorStrips'])==4 and len(row['features'])==8
    for floor,strip in enumerate(row['floorStrips']):
        assert strip['pixels']==[0,128*floor,256,128*(floor+1)] and strip['features']==[2*floor,2*floor+1]
        for col,index in enumerate(strip['features']):
            mark=row['features'][index]
            assert mark['kind']=='window' and abs(mark['u0']-(col*128+28)/256)<1e-8
            assert abs(mark['v0']-(1-(floor*128+106)/512))<1e-8
# Shared neutral sky uses precisely one horizon tile, alongside (not instead
# of) the six urban reflection cube faces. The catalog guard must verify the
# new explicit asset rather than silently permitting arbitrary extra files.
sky = json.loads((folder/'horizon.json').read_text())
assert sky['schema']==1 and sky['id']=='ts_urban_sky/horizon'
assert sky['texture']=='horizon.png' and [sky['width'],sky['height']]==[512,256]
assert sky['sides']==['forward','mirror','forward','mirror'] and sky['zenith']=='solid'
sky_path = folder/sky['texture']
assert sha256(sky_path.read_bytes()).hexdigest()==sky['sha256']
with Image.open(sky_path) as image:
    assert image.size==(512,256) and image.mode=='RGB'
expected |= {'horizon.json','horizon.png'}
actual = {p.name for p in folder.iterdir() if not p.name.startswith('.')}
assert actual == expected, ('Unexpected or missing building textures', sorted(actual ^ expected))
import runpy, io
packer=runpy.run_path(str(Path(__file__).resolve().parents[1]/'tools/textures/pack-street-art.py'))
with packer['load_pages'](folder) as im:
    assert im.size == (1024,2048) and im.mode == 'RGBA'
    pieces = set()
    for x in range(0,1024,256):
        for y in range(0,1536,256):
            alpha = im.crop((x,y,x+256,y+256)).getchannel("A")
            l,t,r,b = alpha.getbbox()
            # Preserve enough alpha gutter for mipmapping and ensure no
            # tag has accidentally become an opaque wall sticker.
            assert min(l,t)>=6 and max(r,b)<=250 and max(r-l,b-t)>=220
            assert 0<sum(alpha.histogram()[1:])<256*256*.55
            pieces.add(alpha.tobytes())
    assert len(pieces)==24
    # Four archived full-width pieces, with the original 512×256 resolution.
    for y in (1536,1792):
        for x in (0,512):
            alpha=im.crop((x,y,x+512,y+256)).getchannel("A")
            l,t,r,b=alpha.getbbox()
            assert 0<l<r<512 and 0<t<b<256 and r-l>450 and 0<sum(alpha.histogram()[1:])<512*256
            pieces.add(alpha.tobytes())
    assert len(pieces)==28

# The placement policy uses the width of ink on the wall, not blank texels.
# Verify the compiled geometry metadata even without the original source ZIP.
atlas=io.BytesIO();packer['load_pages'](folder).save(atlas,format='PNG')
assert (folder.parent/'src/LCGraffitiBounds.inc').read_text() == packer['graffiti_bounds'](atlas.getvalue())

with Image.open(folder/'doors.jpg') as im:
    assert im.size == (256,512)
    im.verify()

from contextlib import nullcontext
masters=runpy.run_path(str(plugin/'tools/textures/facade_masters.py'))
pane_records=[r for r in json.loads((folder/'catalog.json').read_bytes())['shared'] if r['name']=='panes']
sheet_path=masters['check_products']('windows.png',pane_records,folder,masters['lock']())
with Image.open(folder/'panes.jpg') as im, (Image.open(sheet_path) if sheet_path else nullcontext()) as sheet:
    if sheet is not None:
        assert sheet.size==(1024,1024)
    assert im.size == (512,512)
    windows = set()
    for i in range(64):
        x,y = 64*(i%8),64*(i//8)
        packed = im.crop((x,y,x+64,y+64))
        if sheet is not None:
            source = sheet.crop((2*x,2*y,2*x+128,2*y+128))
            diff = ImageChops.difference(packed,source.resize((64,64),Image.Resampling.LANCZOS))
            assert max(ImageStat.Stat(diff).mean)<4, i
        cell = packed.crop((3,3,61,61))
        assert max(ImageStat.Stat(cell).stddev)>1, i
        windows.add(cell.tobytes())
    assert len(windows)==64

source = (plugin/'render/CityMaterials.m').read_text()
for tile in ('fit[@"name"]', 'bay[@"name"]', 'name'):
    assert f'[library photoNamed:{tile}]' in source, tile
# Resolve the compressed chain before assigning any fallback URL to SceneKit.
recipe=source.split('- (SCNMaterial *)photoNamed:(NSString *)name {',1)[1].split('\n}',1)[0]
assert recipe.index('[_photos textureNamed:') < recipe.index('ArchitecturePhoto(name,NO,blocks)')
assert 'diffuse.contents' not in recipe
factory=source.split('static SCNMaterial *ArchitecturePhoto(',1)[1].split('\n}',1)[0]
assert re.search(r'if \(blocks\) \{\s*material.diffuse.contents\s*=\s*blocks;\s*\} else if \(tiled\)',factory)
assert 'LCBuildingTextureFile(file)' in source
for retired in ('shop-signs','hotel-fascias','cinema-fascias','corner-fascias','storefronts.jpg'):
    assert retired not in source, retired
for asset in set(originals) | {'panes'}:
    assert f'@"{asset}"' in source or f'@"{asset}.jpg"' in source, asset
# The Metal exporter and the SceneKit loader must use the same door atlas.
assert re.search(r'door\.name\s*=\s*@"doors\.jpg";\s*'
                 r'door\.diffuse\.contents\s*=\s*ArchitectureImage\(door\.name,0,NO\);', source)
# Only these two existing CC0 street-prop photos are deliberately shared
# with city architecture: timber and the flush coastal sporting textile.
# Other surface images must continue to resolve through the building catalog.
city_images = re.findall(r'\b(\w+)\.diffuse\.contents\s*=\s*(LCCityImage|LCCityTileSource)\(([^;]+)\);', source)
assert city_images == [
    ('timber', 'LCCityTileSource', 'city.roots,@"street-props/wood2.jpg"'),
    ('courtTape', 'LCCityTileSource', 'city.roots,@"street-props/fabric.jpg"'),
], city_images
cloth = plugin.parents[1]/'games/harbor-district/data/street-props/fabric.jpg'
assert md5(cloth.read_bytes()).hexdigest() == '4ef81a3b67d9b7b14c0635c3f0c62c08'
with Image.open(cloth) as photo: assert photo.size == (256,256)
print(f"PASS: {len(originals)} scaled CC0 surface maps, {len(facades)} complete fronts, {len(fragments)} façade grids, shop displays, photographed marquees and 64 window variants.")

assert 'ArchitectureImage(@"rooms.jpg",0,NO)' in source
reflection = source.partition('static SCNMaterial *WindowGlass(')[2].partition('SCNMaterial *LCRoomMaterial(')[0]
assert 'stringByAppendingPathExtension:@"png"' in reflection or '@"%@.png"' in reflection
assert 'ArchitectureImage(' in reflection or 'LCBuildingTextureFile(' in reflection
with Image.open(folder/'rooms.jpg') as image:
    assert image.size == (512,512)
    for cell in range(32):
        x,y = cell%4*128, cell//4*64
        assert min(ImageStat.Stat(image.crop((x,y,x+128,y+64))).stddev) > 1, cell
for side in faces:
    with Image.open(folder/(side+'.png')) as face:
        assert face.size == (256,256)
        face.verify()
print("PASS: 32 room cells and 6 reflection faces.")
