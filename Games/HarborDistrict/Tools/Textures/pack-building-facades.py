#!/usr/bin/env python3
"""Pack calibrated building photos from the original CC0 PNGs. See FACADES.md."""
from pathlib import Path
import csv
import json
import math
import sys
from PIL import Image, ImageChops

# Source bounds follow pier and floor centres. Negative coordinates wrap
# an already periodic texture to put the first seam between openings.
tiles = [
    ('concrete', 'poor', 'building_office10', (0, 10, 1024, 1169), (5,6,0.04,0.21,0.77)),
    ('gallery', 'poor', 'apartments7', (55, 119, 969, 1194), (5,8,0.22,0.23,0.76)),
    ('loggia', 'poor', 'balkons1', (0, -32, 1024, 992), (4,4,0.05,0.18,0.84)),
    ('pebble', 'poor', 'apartments4', (171, 53, 853, 863), (7,7,0.25,0.26,0.74)),
    ('slate', 'poor', 'apartment_block6', (198, 93, 411, 764), (2,8,0.22,0.20,0.71)),
    ('balcony', 'mid', 'apartments8', (27, 105, 997, 889), (5,7,0.22,0.22,0.79)),
    ('blinds', 'mid', 'building_windows_01', (-15, -47, 1009, 1243), (6,6,0.10,0.22,0.74)),
    ('buff', 'mid', 'building_office7', (24, 28, 994, 748), (4,5,0.13,0.22,0.78)),
    ('claret', 'mid', 'apartments2-2', (375, 14, 649, 533), (4,8,0.23,0.23,0.77)),
    ('court', 'mid', 'apartments1', (0, -17, 415, 644), (3,6,0.07,0.23,0.78)),
    ('cream', 'mid', 'my16wins5', (0, -20, 1024, 1004), (4,4,0.17,0.23,0.75)),
    ('inlay', 'mid', 'apartments9', (197, 10, 871, 719), (6,7,0.16,0.26,0.73)),
    ('jade', 'mid', 'building_office3', (0, 127, 1024, 967), (3,5,0.06,0.23,0.77)),
    ('terrace', 'mid', 'apartments5', (0, 83, 1024, 1059), (7,9,0.10,0.20,0.80)),
    ('alabaster', 'rich', 'building_dock_apartments2', (-126, 3, 126, 630), (2,7,0.28,0.27,0.72)),
    ('azure', 'rich', 'building_construction', (-162, -18, 163, 1031), (2,7,0.04,0.23,0.71)),
    ('ivory', 'rich', 'building_office2', (14, 0, 490, 1024), (3,5,0.06,0.25,0.72)),
    ('dock', 'rich', 'building_dock_apartments', (19, 97, 1581, 960), (6,4,0.27,0.14,0.74)),
    ('limestone', 'rich', 'building_liver', (0, 195, 512, 809), (3,4,0.16,0.20,0.84)),
    ('ribbon', 'rich', 'building_office8', (-1, -8, 511, 504), (7,5,0.04,0.20,0.79)),
    ('curtain', 'industrial', 'building_lh1', (0, -55, 1024, 627), (6,4,0.04,0.32,0.71),
     (0, 0, 1024, 153), (0, 153, 1024, 315), (0, 315, 1024, 497), (0, 497, 1024, 682)),
    ('quay', 'industrial', 'apartment_block7', (148, -26, 875, 518), (2,4,0.18,0.23,0.74), (0, 0, 287, 544), (440, 0, 727, 544)),
    ('works', 'industrial', 'building_jmu', (88, 143, 936, 711), (2,4,0.10,0.23,0.75)),
    ('graphite', 'industrial', 'building_jmu2', (177, -11, 848, 556), (4,4,0.03,0.23,0.75)),
    ('mill', 'industrial', 'building_office11', (9, -18, 1015, 841), (5,5,0.05,0.22,0.81)),
    ('steel', 'industrial', 'building_office9', (0, 0, 1024, 617), (5,4,0.03,0.08,0.70)),
]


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
min_glass = 32
edges = (128, 256, 512)


# The order within each finish is significant. The building seed indexes
# these names first, followed by measured photos in catalogue order.
finishes = {
    'mid': ('claret balcony terrace inlay cream court', ('apartment', 'brick')),
    'stucco': ('cream inlay pebble loggia limestone balcony terrace', ('stone',)),
    'office': ('buff ribbon ivory steel blinds mill jade concrete graphite curtain limestone azure', ('office', 'modern', 'industrial')),
    'industrial': ('mill steel graphite curtain quay works', ('industrial', 'weathered')),
    'poor': ('gallery pebble loggia slate concrete', ('weathered', 'industrial')),
    'rich': ('dock ivory limestone ribbon alabaster azure buff', ('stone', 'modern')),
    'modern': ('steel ivory ribbon blinds buff concrete jade azure curtain', ('modern', 'office')),
    'historic': ('dock buff mill claret limestone ivory', ('stone', 'brick', 'arched')),
    'tower': ('ivory blinds ribbon dock buff limestone jade inlay alabaster azure', ()),
    'apartments': ('gallery loggia terrace balcony pebble slate court', ('apartment',)),
    'brick': ('dock mill claret slate quay', ('brick', 'weathered')),
    'stone': ('buff cream pebble limestone alabaster ivory', ('stone',)),
}


def selections(facades):
    groups = {}
    for key,(names,styles) in finishes.items():
        groups[key] = [name+'-facade' for name in names.split()]
        groups[key] += [f['name'] for f in facades if f.get('style') in styles]
    groups['hotel'] = groups['tower'] + ['cream-facade','claret-facade']
    groups['historicStone'] = groups['stone'] + [f['name'] for f in facades if f.get('style')=='arched']
    return [dict(use=key, names=names) for key,names in groups.items()]


def records(path):
    with path.open() as stream:
        return list(csv.DictReader(stream))


def dimensions(fit):
    columns, rows, left, head, sill = fit
    def edge(count, fraction):
        return next(n for n in edges if n*fraction >= count*min_glass)
    w, h = edge(columns, 1-2*left), edge(rows, sill-head)
    if max(w,h) < 256:
        if columns >= rows:
            w = 256
        else:
            h = 256
    return w, h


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


def grid(image, bounds, sections, size):
    left, top, right, bottom = bounds
    assert right-left <= image.width and bottom-top <= image.height
    tile = ImageChops.offset(image, -left, -top).crop((0,0,right-left,bottom-top))
    if not sections:
        return tile.resize(size,Image.Resampling.LANCZOS)
    # Fit unequal storeys or separated bays to equal intervals.
    row = sections[0][2] == tile.width
    w,h = size
    step = (h if row else w)//len(sections)
    result = Image.new("RGB",size)
    for i,box in enumerate(sections):
        span = (w,step) if row else (step,h)
        origin = (0,i*step) if row else (i*step,0)
        result.paste(tile.crop(box).resize(span,Image.Resampling.LANCZOS),origin)
    return result


class Axis:
    """Map the intervals measured on the library JPEG directly to the PNG."""
    def __init__(self, intervals, limit):
        spans = [tuple(map(int,p.split(':'))) for p in intervals.split()]
        assert all(0<a<b<limit for a,b in spans)
        gaps = sorted(c-b for (_,b),(c,_) in zip(spans,spans[1:]))
        assert not gaps or gaps[0]>0
        opening = sorted(b-a for a,b in spans)[len(spans)//2]
        gap = gaps[len(gaps)//2] if gaps else min(opening,2*min(spans[0][0],limit-spans[0][1]))
        self.margin = min(.35,max(.055,.5*gap/(gap+opening)))
        # Retain complete central bays when the full grid would undersample glass.
        self.count = min(len(spans),math.floor(max(edges)*(1-2*self.margin)/min_glass))
        first = (len(spans)-self.count)//2
        kept = spans[first:first+self.count]
        start = (spans[first-1][1]+kept[0][0])/2 if first else 0
        end = first+self.count
        stop = (kept[-1][1]+spans[end][0])/2 if end<len(spans) else limit
        self.limit = limit
        self.knots = [(0,max(start,kept[0][0]-gap/2))]
        for i,(a,b) in enumerate(kept):
            self.knots.extend([(i+self.margin,a),(i+1-self.margin,b)])
        self.knots.append((self.count,min(stop,kept[-1][1]+gap/2)))

    def resize(self, image, width):
        # Filter each pier and opening at its own scale, then turn for the next axis.
        result = Image.new('RGB',(width,image.height))
        scale = image.width/self.limit
        for (u,a),(v,b) in zip(self.knots,self.knots[1:]):
            l,r = round(u*width/self.count),round(v*width/self.count)
            box = (a*scale,0,b*scale,image.height)
            result.paste(image.resize((r-l,image.height),Image.Resampling.LANCZOS,box=box),(l,0))
        return result.transpose(Image.Transpose.TRANSPOSE)


def storefront_sizes():
    return {Path(p['file']).stem:(int(p['width']),int(p['height']))
            for p in records(game/'Art/Storefronts/sizes.csv')
            if Path(p['file']).parent.name=='Shopfronts'}


def street_photo(image, row, reference, output, storefronts):
    name,kind = row['file'],row['kind']
    def rect(field, size):
        x,y,r,b = map(int,row[field].split(':'))
        sx,sy = size[0]/reference[0],size[1]/reference[1]
        return x*sx,y*sy,r*sx,b*sy

    # Keep every shopfront intact. Only individual mesh parts use the
    # measured rectangles, including shutters cut into a larger shop.
    if name in storefronts:
        size = storefronts[name]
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
    dict(name='panes', size=[480,192], quality=95, cells=10),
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


def pack(source, output, extra):
    output.mkdir(parents=True,exist_ok=True)
    photos = records(game/'Art/UrbanTextures/sizes.csv')
    refs = {Path(p['file']).stem:(int(p['width']),int(p['height'])) for p in photos}
    fronts = {Path(p['file']).stem for p in photos if p['subject']=='facade'}
    facades, bays, panels = [], [], []
    for name,family,file,bounds,fit,*sections in tiles:
        assert file not in refs or file in fronts
        directory = source if file in refs else extra
        with Image.open(directory/(file+'.png')) as image:
            tile = grid(image.convert('RGB'),bounds,sections,dimensions(fit))
        facades.append(dict(facade(tile,output,name,fit),family=family,source=file))
    for row in records(tools/'urban-windows.csv'):
        name = row['file']
        if name not in fronts:
            continue
        w,h = refs[name]
        x,y = Axis(row['columns'],w),Axis(row['rows'],h)
        # Short strips and isolated windows stay in the measurement library.
        if x.count<2 or y.count<4:
            continue
        fit = x.count,y.count,x.margin,y.margin,1-y.margin
        width,height = dimensions(fit)
        with Image.open(source/(name+'.png')) as image:
            tile = y.resize(x.resize(image.convert('RGB'),width),height)
        facades.append(dict(facade(tile,output,name,fit),style=row['style'],source=name))
    storefronts = storefront_sizes()
    for row in records(tools/'urban-street.csv'):
        if row['kind']=='reference':
            continue
        name = row['file']
        with Image.open(source/(name+'.png')) as image:
            entry = street_photo(image.convert('RGB'),row,refs[name],output,storefronts)
        (panels if row['kind']=='panel' else bays).append(entry)
    write_catalog(output,facades,bays,panels)


if __name__ == '__main__':
    pack(*map(Path,sys.argv[1:]))
