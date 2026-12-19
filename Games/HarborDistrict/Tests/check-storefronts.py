"""Verify the shared shop photo library and its source proportions."""
import csv
from pathlib import Path
import sys
from PIL import Image, ImageChops, ImageOps, ImageStat

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'Tools/Textures'))
from pack_storefronts import OUT, FRAMES, BAYS, LIBRARY, DOORS, size


def check_photos():
    with (OUT/'sizes.csv').open() as stream:
        rows = list(csv.DictReader(stream))
    paths = {Path(row['file']) for row in rows}
    assert len(paths) == len(rows)
    assert paths == {Path(group)/(Path(name).stem+'.jpg') for group,names in LIBRARY.items() for name in names}
    assert {name for name,_,_ in DOORS} <= {name for names in LIBRARY.values() for name in names}
    assert {p.stem for p in FRAMES.glob('*.jpg')} == set(BAYS)
    assert {p for p in paths if p.stem not in BAYS} == {p.relative_to(OUT) for p in OUT.rglob('*.jpg')}
    # The skyline must show the same indoor photography as the nearer
    # displays, even when the frame source originally reflected the street.
    with Image.open(FRAMES.parent/'shop-windows.jpg') as sheet:
        for name,(box,index) in BAYS.items():
            x,y = index%4*512,index//4*256
            view = sheet.crop((x,y,x+512,y+256))
            with Image.open(FRAMES/(name+'.jpg')) as frame:
                glass = frame.crop(box)
                expected = ImageOps.fit(view,glass.size,Image.Resampling.LANCZOS)
                difference = ImageChops.difference(glass,expected)
                assert max(ImageStat.Stat(difference).mean)<5, name
    for row in rows:
        path = Path(row['file'])
        file = FRAMES/path.name if path.stem in BAYS else OUT/path
        with Image.open(file) as image:
            image.load()
            assert image.size == (int(row['width']),int(row['height']))
            assert image.size == size(int(row['source_width']),int(row['source_height']))


if __name__=='__main__':
    check_photos()
