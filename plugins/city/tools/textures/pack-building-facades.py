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
kit = tools.parents[3]/'plugins/buildings'
quality = 96
sheets = kit/'art/building-sheets'


# Order determines the seeded selection within each finish.
def selections(facades):
    groups = {family:[f['name'] for f in facades if f['family']==family]
              for family in ('poor','mid','rich','industrial')}
    finishes = {
        'stucco': 'cream inlay pebble loggia limestone whitewash stained cracked',
        'office': 'buff ribbon ivory granite blinds jade concrete azure inlay punched ledger clerestory shaft',
        'modern': 'azure ribbon blinds granite inlay concrete jade oxide punched ledger',
        'historic': 'dock buff claret limestone ivory alabaster court',
        'tower': 'ivory blinds ribbon dock buff limestone jade inlay alabaster azure granite shaft',
        'apartments': 'gallery loggia terrace balcony pebble slate court ochre whitewash oxide concrete stained cracked course pier',
        'brick': 'dock terrace court claret slate gallery ochre balcony course pier',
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
        assert image.width%columns==image.height%rows==0 and len(entries)==columns*rows
        w,h = image.width//columns,image.height//rows
        for i,entry in enumerate(entries):
            x,y = i%columns*w,i//columns*h
            yield entry,image.crop((x,y,x+w,y+h))


def pack_courses(tile, head, rows):
    """Fit the photographed opening and continue plain masonry down to the storey seam."""
    spans = [tuple(map(int, interval.split(':'))) for interval in rows.split()]
    height = 128
    count = tile.height//height
    assert len(spans) in (1,count) and tile.height==count*height
    result = tile.copy()
    for i in range(count):
        bottom, seam, l, t, r, b = spans[i%len(spans)]
        assert head<bottom<=seam<=height and height-head<=seam
        assert 0<=l<r<=tile.width and 0<=t<b<=height
        y = i*height
        # The glazing and skyline share the calibrated lower edge. The raw
        # photo may have a shorter opening or an uneven gap between floors.
        edge = height-head
        if bottom!=edge:
            opening = tile.crop((0,y+head,tile.width,y+bottom))
            result.paste(opening.resize((tile.width,edge-head),Image.Resampling.LANCZOS),(0,y+head))
        # Sample a course below the opening or a pier alongside it. Tile
        # at the original scale so mortar joints keep the same spacing.
        if seam>edge:
            patch = tile.crop((l,y+t,r,y+b))
            wall = Image.new(tile.mode,(tile.width,seam-edge))
            for x in range(l%patch.width-patch.width,wall.width,patch.width):
                for v in range(wall.height-patch.height,-patch.height,-patch.height):
                    wall.paste(patch,(x,v))
            result.paste(wall,(0,y+edge))
    return result


def upper_floors(output):
    courses = {row['name']:row['rows'] for row in records(sheets/'courses.csv')}
    fits = records(sheets/'fits.csv')
    for family in dict.fromkeys(row['family'] for row in fits):
        family_fits = [row for row in fits if row['family']==family]
        for row,tile in split_sheet(family,4,2,family_fits):
            left,head = int(row['left'])/128,int(row['head'])/128
            fit = (2,4,left,head,1-head)
            tile = pack_courses(tile,int(row['head']),courses[row['name']])
            entry = facade(tile,output,row['name'],fit)
            yield dict(entry,family=family,source=family+'.png')


def street_photo(tile, row, output):
    entry = save(tile,output,row['file'])
    entry['kind'] = row['kind']
    opening = list(map(int,row['opening'].split(':')))
    if row['kind']=='shop':
        frame = list(map(int,row['outer'].split(':')))
        entry.update(aspect=tile.width/tile.height,glass=opening,frame=frame)
    else:
        entry['opening'] = opening
    return entry


def wall_panels(output, source):
    # Measurements use a 128 px reference square for the full source image.
    for row in records(tools/'urban-street.csv'):
        name = row['file']
        src_path = source/(name+'.png') if source else None
        if src_path is not None and src_path.exists():
            with Image.open(src_path) as image:
                box = tuple(int(v)*image.size[i%2]/128 for i,v in enumerate(row['outer'].split(':')))
                panel = image.convert('RGB').resize((256,256),Image.Resampling.LANCZOS,box=box)
                save(panel,output,name)
        with Image.open(output/(name+'.jpg')) as image:
            yield dict(name=name,size=image.size,quality=quality,kind='panel',finish=row['finish'])


# Separate cookers supply these sheets and tiled finishes. The five material
# tiles load at half resolution. Room compression settings are unknown.
shared = [
    dict(name=name, size=[512,512], quality=90, loadedSize=[256,256])
    for name in ('concrete_floor_02','concrete_wall_006','metal_plate_02','plastered_wall_02','red_brick_03')
] + [
    dict(name='doors', size=[256,512], quality=94, cells=16),
    dict(name='panes', size=[512,512], quality=95, cells=64),
    dict(name='rooms', size=[512,512], cells=32),
    dict(name='shop-signs', size=[2048,1024], quality=94, cells=112),
    dict(name='cinema-fascias', size=[512,512], quality=94, cells=8),
    dict(name='corner-fascias', size=[2048,1024], quality=94, cells=96),
    dict(name='hotel-fascias', size=[512,512], quality=94, cells=8),
]


def photo_records(bays, panels):
    # A packed image has one runtime record, including any measured studio marks.
    measured = json.loads((sheets/'photo-records.json').read_text())['textures']
    by_file = {entry['file']:entry for entry in measured}
    assert len(by_file) == len(measured)
    def fitted(entry):
        record = by_file.pop(entry['name']+'.jpg', {})
        if record:
            record.pop('file')
            if entry['kind'] != 'panel':
                assert record.pop('role') == entry['kind']
        return dict(entry, **record)
    return [fitted(b) for b in bays], [fitted(p) for p in panels], list(by_file.values())


def write_catalog(output, facades, bays, panels):
    # Keep one record per line so size and opening detail can be compared directly.
    bays, panels, textures = photo_records(bays, panels)
    catalog = dict(facades=facades,bays=bays,panels=panels,shared=shared,choices=selections(facades),
                   textures=textures)
    groups = []
    for key,entries in catalog.items():
        lines = ',\n'.join('    '+json.dumps(item) for item in entries)
        groups.append(f'  "{key}": [\n{lines}\n  ]')
    (output/'catalog.json').write_text('{\n'+',\n'.join(groups)+'\n}\n')


def pack(output, source=None):
    output.mkdir(parents=True,exist_ok=True)
    facades = list(upper_floors(output))
    panels = list(wall_panels(output,source))
    bays = []
    for name,cols,rows in [('street',2,4),('shops',4,8),('narrow',4,4),('wide',4,4),
                           ('fronts',4,2),('docks',2,2)]:
        for row,tile in split_sheet(name,cols,rows,records(sheets/(name+'.csv'))):
            entry = street_photo(tile,row,output)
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
