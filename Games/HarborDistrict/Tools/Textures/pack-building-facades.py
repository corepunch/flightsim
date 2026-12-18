#!/usr/bin/env python3
"""Fit OpenGameArt photographs to the shared window aperture and cut facade fragments."""
import sys
from pathlib import Path

from PIL import Image

source, output = map(Path, sys.argv[1:])
with Image.open(source/'mixazzz__my16wins5.png') as image:
    fragment = image.convert('RGB').crop((256, 0, 768, 1024))
    fragment.resize((512, 1024), Image.Resampling.LANCZOS).save(
        output/'urban-render-facade.jpg', quality=92, subsampling=0)

# Six columns and six storeys preserve the photographed blinds and glazing.
with Image.open(source/'rubberduck__building_windows_01.png') as image:
    fragment = image.convert('RGB')
    fragment.resize((1024, 1024), Image.Resampling.LANCZOS).save(
        output/'office-facade.jpg', quality=92, subsampling=0)

with Image.open(source/'building_side2.png') as image:
    fragment = image.convert('RGB').crop((44, 512, 980, 834))
    fragment.resize((512, 256), Image.Resampling.LANCZOS).save(
        output/'factory-facade.jpg', quality=92, subsampling=0)

# A fragment keeps its photographed proportions. Crop whole bays and storeys
# from the 700 x 915 building_15.jpg, between pier centres and from one
# brick course above a lintel to the same course two storeys below.
# FacadeFit.brick in RegionalFacades.swift records where its windows sit.
with Image.open(source/'building_15.jpg') as image:
    fragment = image.convert('RGB').crop((42, 266, 664, 876))
    fragment.resize((512, 512), Image.Resampling.LANCZOS).save(
        output/'brick-facade.jpg', quality=92, subsampling=0)

# Additional rectified multi-window sections from Scouser's urban textures.
variants = [
    ('scouser__building_l2.png', 'stone-office-facade', (0, 0, 682, 661), (512, 512)),
    ('scouser__building_office12.png', 'brick-office-facade', (47, 0, 762, 358), (512, 256)),
    ('scouser__building_dock2.png', 'factory-brick-facade', (45, 0, 490, 222), (512, 256)),
    ('scouser__building_office7.png', 'pale-office-facade', (45, 50, 245, 150), (512, 256)),
]
for filename, name, crop, size in variants:
    with Image.open(source/filename) as image:
        image.convert('RGB').crop(crop).resize(size, Image.Resampling.LANCZOS).save(
            output/(name+'.jpg'), quality=92, subsampling=0)
