#!/usr/bin/env python3
"""Fit OpenGameArt photographs to the shared window aperture and cut facade fragments."""
import sys
from pathlib import Path

from PIL import Image

source, output = map(Path, sys.argv[1:])
# Rectangles on the 565 px tall Urban Jungle and 475 px wide Scouser previews.
# The two inner edges on each axis are the boundaries of the photographed glass.
photos = [
    ('building_05.jpg', 'urban-render-facade', 565, (147, 188, 238, 274), (200, 234, 334, 375)),
    ('building_office5.png', 'office-facade', 475, (74, 81, 195, 203), (101, 117, 170, 199)),
    ('building_front5.png', 'factory-facade', 475, (20, 94, 386, 450), (34, 124, 286, 360)),
]
target_x, target_y = (0, 61, 195, 256), (0, 46, 225, 256)
for filename, name, reference, source_x, source_y in photos:
    with Image.open(source/filename) as image:
        scale = (image.height if filename.endswith('.jpg') else image.width)/reference
        slices = []
        for j in range(3):
            for i in range(3):
                x0, x1 = (v*scale for v in source_x[i:i+2])
                y0, y1 = (v*scale for v in source_y[j:j+2])
                target = (target_x[i], target_y[j], target_x[i+1], target_y[j+1])
                slices.append((target, (x0, y0, x0, y1, x1, y1, x1, y0)))
        bay = image.convert('RGB').transform(
            (256, 256), Image.Transform.MESH, slices, Image.Resampling.BICUBIC)
        bay.save(output/(name+'.jpg'), quality=92, subsampling=0)

# A fragment keeps its photographed proportions. Crop whole bays and storeys
# from the 700 x 915 building_15.jpg, between pier centres and from one
# brick course above a lintel to the same course two storeys below.
# FacadeFit.brick in RegionalFacades.swift records where its windows sit.
with Image.open(source/'building_15.jpg') as image:
    fragment = image.convert('RGB').crop((42, 266, 664, 876))
    fragment.resize((512, 512), Image.Resampling.LANCZOS).save(
        output/'brick-facade.jpg', quality=92, subsampling=0)
