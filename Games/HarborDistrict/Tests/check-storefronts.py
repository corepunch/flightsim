"""Verify the shared shop photo library and its source proportions."""
import csv
from pathlib import Path
import sys
from PIL import Image

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'Tools/Textures'))
from pack_storefronts import OUT, FRAMES, BAYS, LIBRARY, size


def check_photos():
    with (OUT/'sizes.csv').open() as stream:
        rows = list(csv.DictReader(stream))
    paths = {Path(row['file']) for row in rows}
    assert len(paths) == len(rows)
    assert paths == {Path(group)/(Path(name).stem+'.jpg') for group,names in LIBRARY.items() for name in names}
    assert all((FRAMES/(name+'.jpg')).is_file() for name in BAYS)
    assert {p for p in paths if p.stem not in BAYS} == {p.relative_to(OUT) for p in OUT.rglob('*.jpg')}
    for row in rows:
        path = Path(row['file'])
        file = FRAMES/path.name if path.stem in BAYS else OUT/path
        with Image.open(file) as image:
            image.load()
            assert image.size == (int(row['width']),int(row['height']))
            assert image.size == size(int(row['source_width']),int(row['source_height']))


if __name__=='__main__':
    check_photos()
