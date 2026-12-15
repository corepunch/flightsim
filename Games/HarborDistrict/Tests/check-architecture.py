#!/usr/bin/env python3
"""Check shipping photos before running the standalone Mac Metal review."""
from hashlib import md5
from pathlib import Path
import re
from PIL import Image, ImageStat

game = Path(__file__).resolve().parents[1]
folder = game/'Data/Architecture'
# Checksums of the shipping 512 px JPEGs derived from the credited Poly Haven maps.
originals = {
    'brick_wall_001': '2bd06147b29f199c0de4a1c4168b3eee',
    'concrete_floor_02': 'c69f4678b8152ceafb01412e8891bbeb',
    'concrete_wall_004': 'e5beb706bae1a81e4908e7cdf5b1f99f',
    'concrete_wall_006': '77085a0f4abbc9d85c95e9632808fa0f',
    'metal_plate_02': '83385a8e0e0cc87f29d6f6be6e741063',
    'plastered_wall_02': '72c5a79b3605a949cbcfd59e0af99bc7',
    'red_brick_03': '9fb3befcbdf471ab31e48b49096c77f2',
}
for asset, digest in originals.items():
    path = folder / (asset+'.jpg')
    assert md5(path.read_bytes()).hexdigest() == digest, path
    assert Image.open(path).size == (512,512), path

assets = set(originals) | {'display','panes'}
assert {p.stem for p in folder.glob('*.jpg')} == assets, "Unexpected or missing architecture photos"
with Image.open(folder/'display.jpg') as im:
    assert min(im.size) >= 96 and 0.65 <= im.width/im.height <= 1.65
    im.verify()

with Image.open(folder/'panes.jpg') as im:
    assert im.size == (480,192)
    for i in range(10):
        x, y = 96*(i%5), 96*(i//5)
        assert max(ImageStat.Stat(im.crop((x+10,y+10,x+86,y+86))).stddev) > 1, i

source = '\n'.join((game/'Swift'/name).read_text() for name in ('CityRenderer.swift','CityScenery.swift'))
for asset in assets:
    assert f'"{asset}"' in source, asset
# Sky and contact shadows are effects, not architecture.
assert not re.search(r'diffuse\.contents\s*=\s*(?:CityRenderer\.|CityScenery\.)?image\(',source)
assert 'let swatches:' not in source and 'static func facade(_ i:' not in source
print("PASS: 7 scaled CC0 diffuse maps, 1 shop display, 10 pane/trim atlas cells, no legacy diffuse generator.")

interiors = game / 'Data/Interiors'
with Image.open(interiors/'rooms.jpg') as image:
    assert image.size == (512,512)
    for cell in range(32):
        x,y = cell%4*128, cell//4*64
        assert min(ImageStat.Stat(image.crop((x,y,x+128,y+64))).stddev) > 1, cell
for side in ('px','nx','py','ny','pz','nz'):
    with Image.open(interiors/(side+'.png')) as face:
        assert face.size == (256,256)
        face.verify()
print("PASS: 32 room cells and 6 reflection faces.")
