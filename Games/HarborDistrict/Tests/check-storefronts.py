"""Verify the shared shop photo library and its source proportions."""
import csv
from pathlib import Path
import sys
from PIL import Image

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'Tools/Textures'))
from pack_storefronts import OUT, size


def check_photos():
    with (OUT/'sizes.csv').open() as stream:
        rows = list(csv.DictReader(stream))
    assert {row['file'] for row in rows} == {p.name for p in OUT.glob('*.jpg')}
    for row in rows:
        with Image.open(OUT/row['file']) as image:
            image.load()
            assert image.size == (int(row['width']),int(row['height']))
            assert image.size == size(int(row['source_width']),int(row['source_height']))


if __name__=='__main__':
    check_photos()
