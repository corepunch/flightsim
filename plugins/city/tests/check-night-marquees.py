#!/usr/bin/env python3
"""Prove the narrow emissive pilot uses only existing CC0 source pixels."""
import hashlib
import json
from pathlib import Path
from PIL import Image

kit=Path(__file__).resolve().parents[2]/'buildings'
source=json.loads((kit/'art/building-sheets/photo-records.json').read_text())['storefronts']
packed=json.loads((kit/'textures/catalog.json').read_text())
expected={'cc0-furniture-gallery':'272cf2aeefd0cce63919c398a60e7e641ddb127f3201fe4920910201f1c56f36',
          'cc0-boardwalk-gifts':'b9ccf5d36077344752390ff7257b1232704bfb0e53160cd11997299bd7cecbcd'}
def profiles(rows):
    found={}
    for row in rows:
        marks=[m for m in row.get('features',[]) if 'nightEmission' in m]
        if marks:
            assert len(marks)==1 and marks[0]['kind']=='marquee' and marks[0]['nightEmission']==.55,row['name']
            found[row['name']]=(row,marks[0])
    return found
original=profiles(source)
runtime=profiles([r for group in ('facades','bays','panels','textures') for r in packed[group]])
assert set(original)==set(runtime)==set(expected)
assert {r[0]['sourceSHA256'] for r in original.values()}=={'906715b39dc1e747360fc77183b94fbe70fa1f264ddbef8fab9069c2e1bc2df9'}
assert all(r[0]['license']=='CC0-1.0' and r[0]['sourcePhoto'] and r[0]['photoAuthor']=='Jleewriter208' for r in original.values())
def linear(c):
    c=c/255
    return c/12.92 if c<=.04045 else ((c+.055)/1.055)**2.4
for name,digest in expected.items():
    row,mark=runtime[name]
    assert {k:v for k,v in mark.items() if k!='edgeRGB'}==original[name][1]
    path=kit/'textures'/f'{name}.jpg'
    assert hashlib.sha256(path.read_bytes()).hexdigest()==digest
    with Image.open(path) as image:
        w,h=image.size
        x0,x1=round(w*mark['u0']),round(w*mark['u1'])
        y0,y1=round(h*(1-mark['v1'])),round(h*(1-mark['v0']))
        luma=[sum(linear(c)*weight for c,weight in zip(pixel,(.2126,.7152,.0722)))
              for pixel in image.convert('RGB').crop((x0,y0,x1,y1)).getdata()]
    bright=sum(l>.64 for l in luma)/len(luma)
    dark=sum(l<.12 for l in luma)/len(luma)
    assert .12<bright<.24 and dark>.65,(name,bright,dark)
    print(f'{name}: unchanged CC0-derived JPEG, {bright:.1%} bright glyph pixels / {dark:.1%} dark panel')
print('PASS: exactly two sign profiles, no new texture or generic painted/sign/window changes.')
