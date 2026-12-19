#!/usr/bin/env python3
"""Check shipping photos before running the standalone Mac Metal review."""
from hashlib import md5
from pathlib import Path
import json
import re
from PIL import Image, ImageChops, ImageStat

game = Path(__file__).resolve().parents[1]
kit = game.parents[1]/'Plugins/Buildings'
folder = kit/'Textures/Architecture'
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

# Packed grids of complete window bays and storeys.
fragments = {
    'gallery-facade': 'e886bce9df3dcda24daab9b93ec66513',
    'concrete-facade': 'e2a658d7810602cc0686c50a8c4c3283',
    'ochre-facade': 'e739b38d6206d93365c356bdfbdfd39d',
    'loggia-facade': 'fb905c9011f26ae872a7bcfcae3481bc',
    'pebble-facade': '3d7b2dd950f2cc81dec589c4011bf946',
    'slate-facade': 'ba8830c2bcca41bd701d2db6b740db59',
    'whitewash-facade': '387e5a95706fe086ec5e77d4a92e7284',
    'oxide-facade': '201eaff05412f56b8399c71ea8c4245e',
    'terrace-facade': 'dac1bf29deaf99fd9956b3ebab6ce982',
    'buff-facade': 'b0ebce3a266263b07bc5057a137c9008',
    'claret-facade': 'b97a33d0a87b1a9e1c4e3bf621fc5fd2',
    'cream-facade': 'c0424e3104d6078874d48d7ad8cc7385',
    'blinds-facade': 'b0f0027bf1e85d9e8b8a0263f87b6589',
    'balcony-facade': 'ad848bc6c99d078da07415799ce48f51',
    'court-facade': '92e46bd689a690ffaad623873dcc30cd',
    'inlay-facade': '60064d0d7f428bbb90840a626a904a39',
    'ivory-facade': '76df1c2168993c5233a226fa15b6969b',
    'azure-facade': '218ca616bf42031eb833d0c767216e74',
    'jade-facade': 'c695155e83e9f64271c583c69f890c79',
    'dock-facade': '921312e32dc0b3dd50985d464ec2141b',
    'ribbon-facade': '04d71040a7c2e99452dd6dc4813f6589',
    'alabaster-facade': '09805db710ff994b0d7ad720cb8a7468',
    'granite-facade': '099153cc52c2c3e64cf789177c519b58',
    'limestone-facade': 'ccd8bbff7f7f112e2c96480af2e93da8',
    'mill-facade': 'd2a01903eda36ede5ef4c878acfc21a0',
    'works-facade': '176c0fd72c2aed64d04d0117b87b74d7',
    'quay-facade': '202af6e3a6c8d1e4dc11b8b97341b8f8',
    'steel-facade': '51c6e49ded30f95f8d7e89ae2dd8da7d',
    'curtain-facade': 'ecba102c632d29e83882374d740fcd4b',
    'graphite-facade': 'aaac2c2efc7f4271a02650dc0c6c9049',
    'foundry-facade': '068dd9d2ce05bca0e72b1a758ef0a5af',
    'casting-facade': '3f59882811e1ae553e69272b9ff0b93b',
    'stained-facade': '967dd7479b3d8ca1c0e9db0f3e4f875f',
    'cracked-facade': 'ed6b80f620767bf9b55442b78a4fec95',
    'punched-facade': 'f6798249c1193cf0a5f101e8caeb5a4d',
    'ledger-facade': '6b9f9ad933ee487cc3ad7a84eeeca8f6',
    'clerestory-facade': 'cb7ffcdf15c9a61752b349ec6861d830',
    'course-facade': 'b3fa5d4cf60b26d518d9f9baa6e79580',
    'pier-facade': '6d8ca468a4edee15e625c620919ae4da',
    'shaft-facade': '02f6d3eee41220181ab07894dbf42505',
}
catalog = json.loads((folder/'catalog.json').read_text())
assert {f['name'] for f in catalog['facades'] if 'family' in f} == set(fragments)


def check_grid(path):
    with Image.open(path) as im:
        # The two sides of each mortar joint should agree to within JPEG noise.
        for axis in (im, im.transpose(Image.Transpose.TRANSPOSE)):
            left = axis.crop((0,0,1,axis.height))
            right = axis.crop((axis.width-1,0,axis.width,axis.height))
            assert max(ImageStat.Stat(ImageChops.difference(left,right)).mean) < 4, path

for fit in catalog['facades']:
    path = folder/(fit['name']+'.jpg')
    if 'family' in fit:
        assert md5(path.read_bytes()).hexdigest() == fragments[fit['name']], path
        assert fit['columns'] >= 2 and fit['rows'] >= 4, path
    check_grid(path)

assets = set(originals) | {'panes','shop-signs','doors','rooms'}
packed = [entry['name'] for group in ('facades','panels','bays') for entry in catalog[group]]
assert len(set(packed))==len(packed) and set(packed).isdisjoint(assets)
assert {item['name'] for item in catalog['shared']} == assets
for item in catalog['shared']:
    with Image.open(folder/(item['name']+'.jpg')) as image:
        assert list(image.size)==item['size'], item
expected = {name+'.jpg' for name in assets.union(packed)} | {'catalog.json','street-art.png'}
assert {p.name for p in folder.iterdir() if not p.name.startswith('.')} == expected, "Unexpected or missing architecture photos"
with Image.open(folder/'street-art.png') as im:
    assert im.size == (1024,1024) and im.mode == 'RGBA'
    pieces = set()
    for x in (0,512):
        for y in range(0,1024,256):
            alpha = im.crop((x,y,x+512,y+256)).getchannel("A")
            l,t,r,b = alpha.getbbox()
            assert 4<=l<40 and 4<=t<40 and 472<r<=508 and 216<b<=252
            pieces.add(alpha.tobytes())
    assert len(pieces)==8

with Image.open(folder/'doors.jpg') as im:
    assert im.size == (256,512)
    im.verify()

with Image.open(folder/'shop-signs.jpg') as im:
    assert im.size == (2048,1024)
    prints = set()
    for col in range(7):
        for row in range(16):
            x,y = col*320,row*64
            width = 64 if col==6 else 320
            tile = im.crop((x+4,y+4,x+width-4,y+60))
            assert max(ImageStat.Stat(tile).stddev)>15, (col,row)
            prints.add(md5(tile.tobytes()).digest())
    assert len(prints)==112

with Image.open(folder/'panes.jpg') as im, Image.open(kit/'Art/BuildingSheets/windows.png') as sheet:
    assert sheet.size==(1024,1024)
    assert im.size == (512,512)
    windows = set()
    for i in range(64):
        x,y = 64*(i%8),64*(i//8)
        source = sheet.crop((2*x,2*y,2*x+128,2*y+128))
        packed = im.crop((x,y,x+64,y+64))
        diff = ImageChops.difference(packed,source.resize((64,64),Image.Resampling.LANCZOS))
        assert max(ImageStat.Stat(diff).mean)<4, i
        cell = packed.crop((3,3,61,61))
        assert max(ImageStat.Stat(cell).stddev)>1, i
        windows.add(cell.tobytes())
    assert len(windows)==64

source = '\n'.join((game/'Swift'/name).read_text() for name in ('CityRenderer.swift','CityScenery.swift'))
assert 'photo(image.fit.name,tilePixels:nil)' in source
assert 'photo(panel.name,tilePixels:nil)' in source
assert 'photo($0.name,tilePixels:nil)' in source
assert 'ArchitectureCatalog.file(file)' in source
for asset in set(originals) | {'panes','shop-signs'}:
    assert f'"{asset}"' in source, asset
assert 'ArchitecturePhotos.building("doors.jpg")' in (game/'Swift/CityMaterials.swift').read_text()
# Sky and contact shadows are effects, not architecture.
assert not re.search(r'diffuse\.contents\s*=\s*(?:CityRenderer\.|CityScenery\.)?image\(',source)
assert 'let swatches:' not in source and 'static func facade(_ i:' not in source
print(f"PASS: {len(originals)} scaled CC0 surface maps, {len(catalog['facades'])} façade grids, shop displays, sign prints and 64 window variants.")

projection = (game/'Swift/RoomProjection.swift').read_text()
assert 'ArchitecturePhotos.building("rooms.jpg")' in projection
assert 'LCBuildingResources.textures)/Environment/' in projection
with Image.open(folder/'rooms.jpg') as image:
    assert image.size == (512,512)
    for cell in range(32):
        x,y = cell%4*128, cell//4*64
        assert min(ImageStat.Stat(image.crop((x,y,x+128,y+64))).stddev) > 1, cell
for side in ('px','nx','py','ny','pz','nz'):
    with Image.open(kit/'Textures/Environment'/(side+'.png')) as face:
        assert face.size == (256,256)
        face.verify()
print("PASS: 32 room cells and 6 reflection faces.")
