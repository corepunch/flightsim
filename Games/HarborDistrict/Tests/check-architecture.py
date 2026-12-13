#!/usr/bin/env python3
"""Check shipping photos before running the standalone Mac Metal review."""
from hashlib import md5
from pathlib import Path
import re
from PIL import Image, ImageStat

game = Path(__file__).resolve().parents[1]
folder = game/'Data/Architecture'
# Poly Haven's published Diffuse / 1k / jpg checksums, not a visual heuristic.
originals = {
    'brick_wall_001': '955d2d4500eb549be0f2873305782798',
    'concrete_floor_02': '1cfee53d2f82fa59726ab7ae6a2e8c09',
    'concrete_wall_004': '49abd471d18a8526908d8ac9176278d8',
    'concrete_wall_006': '62ac61307a3321ecec26e1abd045f2ab',
    'metal_plate_02': '531b7e067dc537e0b3c7962175e04ffd',
    'plastered_wall_02': '3ca0d02e87ad5c6eb21efa4b05b7748e',
    'red_brick_03': 'd157c6d6dd774762b4269927a87fe9b5',
}
for asset, digest in originals.items():
    path = folder / (asset+'.jpg')
    assert md5(path.read_bytes()).hexdigest() == digest, path
    assert Image.open(path).size == (1024,1024), path

assets = set(originals) | {'display','panes'}
assert {p.stem for p in folder.glob('*.jpg')} == assets, "Unexpected or missing architecture photos"
with Image.open(folder/'display.jpg') as im:
    assert min(im.size) >= 96 and 0.65 <= im.width/im.height <= 1.65
    im.verify()

with Image.open(folder/'panes.jpg') as im:
    assert im.size == (640,256)
    for i in range(10):
        x, y = 128*(i%5), 128*(i//5)
        assert max(ImageStat.Stat(im.crop((x+10,y+10,x+118,y+118))).stddev) > 1, i

source = '\n'.join((game/'Swift'/name).read_text() for name in ('CityRenderer.swift','CityScenery.swift'))
for asset in assets:
    assert f'"{asset}"' in source, asset
# Sky and contact shadows are effects, not architecture.
assert not re.search(r'diffuse\.contents\s*=\s*(?:CityRenderer\.|CityScenery\.)?image\(',source)
assert 'let swatches:' not in source and 'static func facade(_ i:' not in source
print("PASS: 7 original CC0 diffuse maps, 1 shop display, 10 pane/trim atlas cells, no legacy diffuse generator.")

interiors = game / 'Data/Interiors'
with Image.open(interiors/'rooms.jpg') as image:
    assert image.size == (2048,2048)
    for cell in range(32):
        x,y = cell%4*512, cell//4*256
        assert min(ImageStat.Stat(image.crop((x,y,x+512,y+256))).stddev) > 1, cell
for side in ('px','nx','py','ny','pz','nz'):
    with Image.open(interiors/(side+'.png')) as face:
        assert face.size == (256,256)
        face.verify()
print("PASS: 32 room cells and 6 reflection faces.")
