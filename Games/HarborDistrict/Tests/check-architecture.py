#!/usr/bin/env python3
"""Check shipping photos before running the standalone Mac Metal review."""
from hashlib import md5
from pathlib import Path
import json
import re
from PIL import Image, ImageChops, ImageStat

game = Path(__file__).resolve().parents[1]
folder = game/'Data/Architecture'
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
    'gallery-facade': '32cb2152b4eedbc6790a59fcf1aa4bbc',
    'concrete-facade': '1d94329f4a424ea4bf6f00550f125401',
    'ochre-facade': '3782df54516e6c7f293a08fa349f3036',
    'loggia-facade': 'eab2617d45e2568224a95085246882cb',
    'pebble-facade': '2707083ccc936f5d56b1be11580ce22d',
    'slate-facade': 'bc805ec4d29862ac0e8f228f665e8fc1',
    'whitewash-facade': '28443f93a618b1469a35969c6bfe87fd',
    'oxide-facade': 'ceb35250eb12ff913334a3248ef5a50e',
    'terrace-facade': '0414d5aa561464cc34d515fd40d66b0b',
    'buff-facade': '80660201aae5bcc8f8760850dd195137',
    'claret-facade': 'c3e058a11518fe986197128c260e84d7',
    'cream-facade': 'da88092b18fc02e0b2030c505e25315a',
    'blinds-facade': 'e2a3b57cccbf48da34fecad4e35cd4e6',
    'balcony-facade': '64d90bc27705fc0a845705fd40b28c5c',
    'court-facade': '4973da96a177193220a012cad9eaea76',
    'inlay-facade': 'd270e83d45189c5b8d4b22dab83f0c07',
    'ivory-facade': 'a9da86851298aed3867706ab85d92b8d',
    'azure-facade': 'b1713f3a663ba1e72d24cb0f3d177765',
    'jade-facade': 'cac69e6f9abaf8794544bf32bebf2346',
    'dock-facade': '14ca32a551b483d8e27e75cbc41e9888',
    'ribbon-facade': 'dea3c55df49b697c04ceddda4d4b5463',
    'alabaster-facade': '0b72e04d5c993668572e7a023cc5c2ef',
    'granite-facade': '574646dc60fe43684c7b5789202ad3bc',
    'limestone-facade': '81e7cfbe67c80a06186a44b784f43cf8',
    'mill-facade': '206f63efa82fdb0c16f8d607fdfac6d5',
    'works-facade': '8b79d89f482bc612e1980db1e369c2ba',
    'quay-facade': '93447d64c2d222dd6185742ff986d351',
    'steel-facade': '64fa64002085b0526b3124e832db9eca',
    'curtain-facade': '663f46f82463cc044847de039be07c84',
    'graphite-facade': 'ead47cfc2a2eab80b70f10a7adbba30d',
    'foundry-facade': '20d85d02d4f09158f960d4ca600def46',
    'casting-facade': '2c15ab2eb43eff202843a235ad554124',
    'stained-facade': '7e0ac39785fa0eacd7ad295d5eb26e17',
    'cracked-facade': 'd23e2bbcf3c642fab0c8994bb7085739',
    'punched-facade': '9d9069da733a77c24881c557fc01b2e4',
    'ledger-facade': '59e20409c5f62f5d2ee9502a5f819f1a',
    'clerestory-facade': 'ae58c16465ec72ff3ee93c4b6060d2f1',
    'course-facade': 'df84b2f7e9a921e00325d1edeaf24374',
    'pier-facade': 'f1f494334c7636f02e6a0798e9473a69',
    'shaft-facade': 'e265b20abb09ffdd44dc5f9aa0c47109',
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

with Image.open(folder/'panes.jpg') as im, Image.open(game/'Art/BuildingSheets/windows.png') as sheet:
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
assert 'Data/Environment/' in projection
with Image.open(folder/'rooms.jpg') as image:
    assert image.size == (512,512)
    for cell in range(32):
        x,y = cell%4*128, cell//4*64
        assert min(ImageStat.Stat(image.crop((x,y,x+128,y+64))).stddev) > 1, cell
for side in ('px','nx','py','ny','pz','nz'):
    with Image.open(game/'Data/Environment'/(side+'.png')) as face:
        assert face.size == (256,256)
        face.verify()
print("PASS: 32 room cells and 6 reflection faces.")
