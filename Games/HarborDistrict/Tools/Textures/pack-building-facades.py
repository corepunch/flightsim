#!/usr/bin/env python3
"""Split Harbor District building sheets and pack the street photo library."""
from pathlib import Path
import csv
import json
import math
import sys
from PIL import Image


def join_edges(tile, bands=(4, 4)):
    # Equalize the two outer texels, fading out within the mortar joint.
    for band in bands:
        for i in range(band):
            x = tile.width - 1 - i
            left = tile.crop((i, 0, i+1, tile.height))
            right = tile.crop((x, 0, x+1, tile.height))
            weight = 0.5 * (1-i/band)
            tile.paste(Image.blend(left, right, weight), (i, 0))
            tile.paste(Image.blend(right, left, weight), (x, 0))
        tile = tile.transpose(Image.Transpose.TRANSPOSE)
    return tile


tools = Path(__file__).resolve().parent
game = tools.parents[1]
quality = 96
sheets = game/'Art/BuildingSheets'


# Order determines the seeded selection within each finish.
def selections(facades):
    groups = {family:[f['name'] for f in facades if f['family']==family]
              for family in ('poor','mid','rich','industrial')}
    finishes = {
        'stucco': 'cream inlay pebble loggia limestone whitewash',
        'office': 'buff ribbon ivory granite blinds jade concrete azure inlay',
        'modern': 'azure ribbon blinds granite inlay concrete jade oxide',
        'historic': 'dock buff claret limestone ivory alabaster court',
        'tower': 'ivory blinds ribbon dock buff limestone jade inlay alabaster azure granite',
        'apartments': 'gallery loggia terrace balcony pebble slate court ochre whitewash oxide concrete',
        'brick': 'dock terrace court claret slate gallery ochre balcony',
        'stone': 'buff cream limestone alabaster ivory granite jade',
        'historicStone': 'buff limestone alabaster ivory jade',
    }
    finishes['hotel'] = finishes['tower'] + ' cream claret'
    groups.update({key:[name+'-facade' for name in names.split()] for key,names in finishes.items()})
    return [dict(use=key,names=names) for key,names in groups.items()]


def records(path):
    with path.open() as stream:
        return list(csv.DictReader(stream))


def save(image, output, stem):
    path = output/(stem+'.jpg')
    image.save(path, quality=quality, subsampling=0)
    return dict(name=stem, size=image.size, quality=quality)


def facade(image, output, name, fit):
    cols, rows, left, head, sill = fit
    assert cols>=2 and rows>=4, name
    w, h = image.size
    bands = (min(4,max(1,int(w*left/cols))), min(4,max(1,int(h*min(head,1-sill)/rows))))
    entry = save(join_edges(image,bands), output, name+'-facade')
    entry.update(columns=cols, rows=rows, left=left, head=head, sill=sill,
                 windowPixels=[math.floor(w*(1-2*left)/cols), math.floor(h*(sill-head)/rows)])
    return entry


def split_sheet(name, columns, rows, entries):
    with Image.open(sheets/(name+'.png')) as image:
        assert image.size==(1024,1024) and len(entries)==columns*rows
        w,h = image.width//columns,image.height//rows
        for i,entry in enumerate(entries):
            x,y = i%columns*w,i//columns*h
            yield entry,image.crop((x,y,x+w,y+h))


def upper_floors(output):
    fits = records(sheets/'fits.csv')
    for family in dict.fromkeys(row['family'] for row in fits):
        family_fits = [row for row in fits if row['family']==family]
        for row,tile in split_sheet(family,4,2,family_fits):
            left,head = int(row['left'])/128,int(row['head'])/128
            fit = (2,4,left,head,1-head)
            entry = facade(tile,output,row['name'],fit)
            yield dict(entry,family=family,source=family+'.png')


def storefront_sizes():
    return {Path(p['file']).stem:(int(p['width']),int(p['height']))
            for p in records(game/'Art/Storefronts/sizes.csv')
            if Path(p['file']).parent.name=='Shopfronts'}


def street_photo(image, row, reference, output, size):
    name,kind = row['file'],row['kind']
    def rect(field, size):
        x,y,r,b = map(int,row[field].split(':'))
        sx,sy = size[0]/reference[0],size[1]/reference[1]
        return x*sx,y*sy,r*sx,b*sy

    # Keep every shopfront intact. Only individual mesh parts use the
    # measured rectangles, including shutters cut into a larger shop.
    if size:
        tile = image.resize(size,Image.Resampling.LANCZOS)
        entry = save(tile,output,name)
        a,t,c,d = rect('opening',size)
        opening = [math.floor(a),math.floor(t),math.ceil(c),math.ceil(d)]
        if kind=='shop':
            x,y,r,b = rect('outer',size)
            assert x<a<c<r and y<t<d<b
            entry.update(aspect=image.width/image.height,glass=opening,frame=[x,y,r,b])
        else:
            entry['opening'] = opening
    else:
        assert kind!='shop'
        box = rect('outer' if kind=='panel' else 'opening',image.size)
        tile = image.resize((256,256),Image.Resampling.LANCZOS,box=box)
        entry = save(tile,output,name)
    entry['kind'] = kind
    return entry


# Separate cookers supply these sheets and tiled finishes. The five material
# tiles load at half resolution. Room compression settings are unknown.
shared = [
    dict(name=name, size=[512,512], quality=90, loadedSize=[256,256])
    for name in ('concrete_floor_02','concrete_wall_006','metal_plate_02','plastered_wall_02','red_brick_03')
] + [
    dict(name='restaurant_window', size=[256,256], quality=93),
    dict(name='shop_front3', size=[256,256], quality=93),
    dict(name='doors', size=[256,512], quality=94, cells=16),
    dict(name='panes', size=[512,512], quality=95, cells=64),
    dict(name='rooms', size=[512,512], cells=32),
    dict(name='shop-signs', size=[2048,1024], quality=94, cells=112),
]


def write_catalog(output, facades, bays, panels):
    # Keep one record per line so size and opening detail can be compared directly.
    catalog = dict(facades=facades,bays=bays,panels=panels,shared=shared,choices=selections(facades))
    groups = []
    for key,entries in catalog.items():
        lines = ',\n'.join('    '+json.dumps(item) for item in entries)
        groups.append(f'  "{key}": [\n{lines}\n  ]')
    (output/'catalog.json').write_text('{\n'+',\n'.join(groups)+'\n}\n')


def pack(output, source=None):
    output.mkdir(parents=True,exist_ok=True)
    facades = list(upper_floors(output))
    if source is None:
        # Updating the original art needs no external photo cache.
        catalog = json.loads((output/'catalog.json').read_text())
        bays = [bay for bay in catalog['bays'] if 'source' not in bay]
        panels = catalog['panels']
    else:
        storefronts = storefront_sizes()
        photos = records(game/'Art/UrbanTextures/sizes.csv')
        refs = {Path(p['file']).stem:(int(p['width']),int(p['height'])) for p in photos}
        bays,panels = [],[]
        for row in records(tools/'urban-street.csv'):
            if row['kind']=='reference':
                continue
            name = row['file']
            with Image.open(source/(name+'.png')) as image:
                entry = street_photo(image.convert('RGB'),row,refs[name],output,storefronts.get(name))
            (panels if row['kind']=='panel' else bays).append(entry)
    for name,cols,rows in [('street',2,4),('shops',4,8),('named',4,8)]:
        for row,tile in split_sheet(name,cols,rows,records(sheets/(name+'.csv'))):
            entry = street_photo(tile,row,tile.size,output,tile.size)
            if row['trades']:
                entry['trades'] = row['trades'].split('|')
            if row['sign']:
                column,index = map(int,row['sign'].split(':'))
                entry['sign'] = dict(collection=column,row=index)
            bays.append(dict(entry,source=name+'.png'))
    # Filter each window independently so neighbouring frames cannot bleed.
    panes = Image.new('RGB',(512,512))
    for i,window in split_sheet('windows',8,8,range(64)):
        panes.paste(window.resize((64,64),Image.Resampling.LANCZOS),(i%8*64,i//8*64))
    panes.save(output/'panes.jpg',quality=95,subsampling=0)
    write_catalog(output,facades,bays,panels)


if __name__ == '__main__':
    pack(*map(Path,sys.argv[1:]))
