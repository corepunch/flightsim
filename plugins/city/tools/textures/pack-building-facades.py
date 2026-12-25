#!/usr/bin/env python3
"""Split Harbor District building sheets and pack the street photo library."""
import argparse
import csv
import hashlib
import shutil
import json
import math
from runpy import run_path
from pathlib import Path
from PIL import Image, ImageFont, ImageStat
from photo_budget import runtime_photo_record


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
photos = json.loads((sheets/'photo-records.json').read_text())
street_grids = {'street':(2,4), 'shops':(4,8), 'narrow':(4,4), 'wide':(4,4),
                'fronts':(4,2), 'docks':(2,2)}


# Order determines the seeded selection within each finish.
def selections(facades):
    groups = {family:[f['name'] for f in facades if f.get('family')==family]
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
    if output is not None:
        image.save(output/(stem+'.jpg'), quality=quality, subsampling=0)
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


def marquee_bounds(image, mark):
    w,h = image.size
    return (round(mark['u0']*w),round((1-mark['v1'])*h),
            round(mark['u1']*w),round((1-mark['v0'])*h))


def marquee_paint(image, mark):
    """Sample the perimeter inside the trim, leaving the central lettering out."""
    board = image.crop(marquee_bounds(image,mark)).convert('RGB')
    w,h = board.size
    inset = max(1,round(min(w,h)*.07))
    band = max(1,round(min(w,h)*.09))
    outer = board.crop((inset,inset,w-inset,h-inset))
    mask = Image.new('L',outer.size,255)
    mask.paste(0,(band,band,outer.width-band,outer.height-band))
    # A median rejects individual letters, bolts and streaks crossing the band.
    red,green,blue = ImageStat.Stat(outer,mask).median
    return (red << 16) | (green << 8) | blue


def mapped_features(image, row):
    return [dict(mark,edgeRGB=marquee_paint(image,mark)) if mark['kind']=='marquee' else mark
            for mark in row['features']]


def letter_marquees(tile, features):
    for mark in features:
        text = mark.get('lettering')
        if not text:
            continue
        l,t,r,b = marquee_bounds(tile,mark)
        span,height = r-l,b-t
        faces = {'plain':'Arial Bold', 'heavy':'Arial Black', 'serif':'Georgia Bold'}
        face = faces[mark.get('typeface','plain')]
        font_path = f'/System/Library/Fonts/Supplemental/{face}.ttf'
        for size in range(height,0,-1):
            font = ImageFont.truetype(font_path,size)
            mask = font.getmask(text,mode='L')
            w,h = mask.size
            if w<=.82*span and h<=.58*height:
                break
        else:
            raise ValueError(f'Lettering does not fit its marquee: {text}')
        x,y = l+(span-w)//2,t+(height-h)//2
        alpha = Image.frombytes('L',(w,h),bytes(mask))
        backdrop = tile.crop((x,y,x+w,y+h)).convert('L')
        dark = ImageStat.Stat(backdrop,alpha).median[0]<128
        ink = (250,243,216) if dark else (27,23,20)
        tile.paste(ink,(x,y,x+w,y+h),alpha)
    return tile


def upper_floors(output):
    fits = [row for row in photos['facades'] if 'family' in row]
    for family in dict.fromkeys(row['family'] for row in fits):
        family_fits = [row for row in fits if row['family']==family]
        for row,tile in split_sheet(family,4,2,family_fits):
            left,head = row['left']/128,row['head']/128
            tile = pack_courses(tile,row['head'],row['courses'])
            entry = facade(tile,output,row['name'],(2,4,left,head,1-head))
            yield dict(entry,family=family,source=family+'.png')
    yield from surveyed_photo_records()


def surveyed_photo_records():
    """Rebuild full-resolution survey geometry without loading a private master raster."""
    receipt = json.loads((kit/'art/runtime-photo-lock.json').read_text())
    for photo in photos['facades']:
        if 'family' in photo:
            continue
        entry = photo.copy()
        file = entry.pop('file')
        measure = receipt[file]
        # All geometry is surveyed on the source, not on the smaller shipping JPEG.
        # The single marquee's sampled source colour is also a source measurement.
        colours = measure.get('marqueeEdgeRGB', {})
        marks = entry['features']
        if set(colours) != {str(i) for i,m in enumerate(marks) if m['kind']=='marquee'}:
            raise ValueError(f'Invalid source marquee measurements: {file}')
        entry['features'] = [dict(m,edgeRGB=colours[str(i)]) if str(i) in colours else m
                             for i,m in enumerate(marks)]
        yield dict(name=Path(file).stem,size=measure['size'],**entry)


def street_photo(tile, row, output):
    # Source pixels refer to the unrectified sheet. Features already use the
    # whole photo's normalized, bottom-up coordinates, just like upper floors.
    l,t,r,b = row['bounds']
    def local(field):
        scale = (tile.width/(r-l),tile.height/(b-t))
        return [round((v-(l,t)[i%2])*scale[i%2]) for i,v in enumerate(row[field])]
    features = mapped_features(tile,row)
    if output is not None:
        tile = letter_marquees(tile,features+row.get('prints',[]))
    entry = save(tile,output,row['name'])
    entry['kind'] = row['kind']
    if row['kind']=='shop':
        entry.update(aspect=tile.width/tile.height,glass=local('opening'),frame=local('outer'),trades=row['trades'])
        # Individually licensed, named storefronts opt into the matching trade.
        # Keep the original generic selection list stable for all existing city seeds.
        if row.get('tradeOnly',row.get('sourcePhoto',False)):
            entry['tradeOnly']=True
    else:
        entry['opening'] = local('opening')
    ext = '.jpg' if row.get('packedSurvey') else '.png'
    return dict(entry,source=row['source']+ext,features=features)


def wall_panels(output, source):
    # Measurements use a 128 px reference square for the full source image.
    roofs = json.loads((kit/'art/roof-sources.json').read_text())['roofs']
    for row in records(tools/'urban-street.csv'):
        name = row['file']
        # The measured roofs have a separate exact CC0 cooker. A retired
        # cached slate/roof PNG must not accidentally overwrite their maps.
        if name in roofs:
            for f in roofs[name]['source']['files'].values():
                path=output/f['file']
                if hashlib.sha256(path.read_bytes()).hexdigest()!=f['sha256']:
                    raise ValueError(f'Run pinned pack-roof-materials.py first: {path}')
        src_path = source/(name+'.png') if source and name not in roofs else None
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
]


def apply_floor_strips(facades):
    """Compile authored storey & survey data; no inference or runtime warping."""
    apply_one = run_path(str(tools/'rectify_floor_photos.py'))['apply_one']
    rows = json.loads((kit/'art/floor-strips.json').read_text())
    sources = {f['name']:f for f in facades if f.get('role') in ('upper','office','strip')}
    if set(rows) != set(sources):
        raise ValueError(f'Explicit floor strips must cover every elevation: {set(rows)^set(sources)}')
    ids = set()
    for name, strips in rows.items():
        source = sources[name]
        w,h = source['size']
        end, seen = 0, []
        for strip in strips:
            l,t,r,b = strip['pixels']
            def require(ok,message):
                if not ok:
                    raise ValueError(f'{name} F{strip["id"]:03d}: {message}')
            require(l==0 and r==w and t==end and t<b<=h,'not one complete floor')
            require(isinstance(strip['id'],int) and strip['id']>0 and strip['id'] not in ids,'duplicate or invalid ID')
            ids.add(strip['id']);end=b
            warp=strip['rectification']; head,sill=warp['windowBandPx'];width=warp['glazingWidthPx']
            knots=warp['knots']; bounds=strip['baysPx']; piers=strip['pierPx']
            require(t<head<sill<b and width>0,'wrong head/sill/width')
            require(len(knots)>=4 and knots[0][:2]==[0,0] and knots[-1][:2]==[w,w] and
                    all(a[0]<c[0] and a[1]<c[1] for a,c in zip(knots,knots[1:])) and
                    all(t<a[2]<a[3]<b for a in knots),'invalid knot lattice')
            require(bounds[0]==0 and bounds[-1]==w and all(x<y for x,y in zip(bounds,bounds[1:])) and
                    len(piers)==2 and all(0<=x<y<=w for x,y in piers),'invalid bay or pier')
            require(len(strip['features'])==len(warp['destFeaturesPx']),'missing feature projection')
            for i,box in zip(strip['features'],warp['destFeaturesPx']):
                require(0<=i<len(source['features']),'unknown feature index')
                x,y,z,q=box
                require(t<y<q<b and any(a<=x<z<=c for a,c in zip(bounds,bounds[1:])),
                        'bay cuts physical opening')
                require(all(max(a,x)>=min(c,z) for a,c in piers),'end pier cuts opening')
                if source['features'][i]['kind']=='window':
                    require(y==head and q==sill and abs(z-x-width)<.00001,'nonuniform window band/width')
                seen.append(i)
            require(any(source['features'][i]['kind']=='window' for i in strip['features']),'no window')
        if end!=h or sorted(seen)!=list(range(len(source['features']))):
            raise ValueError(f'Incomplete configured floors/features: {name}')
        apply_one(source,strips)


def write_catalog(output, facades, bays, panels):
    apply_floor_strips(facades)
    # The original measured rows are compiled first. Runtime raster sizing
    # must not recalculate physical bay/door geometry from rounded dimensions.
    facades=[runtime_photo_record(row) for row in facades]
    # This catalog pass never re-encodes standalone surveyed photos. Produce
    # their actual derived JPEG files with derive-archive-photos.py first.
    # A caller may stage just the catalog in an empty authoring directory;
    # existing runtime image files may never disagree with their raster size.
    for row in facades:
        if "calibrationSize" not in row:continue
        file=output/(row['name']+'.jpg')
        if file.exists():
            with Image.open(file) as raster:
                if list(raster.size)!=row['size']:
                    raise ValueError(f'Use derive-archive-photos.py to stage the calibrated runtime raster: {file}')
    extras = {record['file']:record.copy() for record in photos['textures']}
    for panel in panels:
        record = extras.pop(panel['name']+'.jpg',None)
        if record:
            record.pop('file')
            panel.update(record)
    catalog = dict(facades=facades,bays=bays,panels=panels,shared=shared,choices=selections(facades),
                   textures=list(extras.values()))
    groups = []
    for key,entries in catalog.items():
        lines = ',\n'.join('    '+json.dumps(item) for item in entries)
        groups.append(f'  "{key}": [\n{lines}\n  ]')
    (output/'catalog.json').write_text('{\n'+',\n'.join(groups)+'\n}\n')


def pack(output, source=None, catalog_only=False, standalone_only=False):
    # Missing/private originals must fail before touching or rewriting any output.
    masters = run_path(str(tools/'facade_masters.py'))
    masters['verify_all'](sheets, masters['lock']())
    output.mkdir(parents=True,exist_ok=True)
    if catalog_only and standalone_only:
        raise ValueError('Choose either catalog-only or standalone-only')
    target = None if catalog_only or standalone_only else output
    facades = list(upper_floors(target))
    facades.extend(run_path(str(tools/"photo_elevations.py"))["elevation_records"]())
    panels = list(wall_panels(output,None if catalog_only or standalone_only else source))
    bays = []
    for name,(cols,rows) in street_grids.items():
        entries = [row for row in photos['storefronts'] if row['source']==name]
        for row,tile in split_sheet(name,cols,rows,entries):
            bays.append(street_photo(tile,row,target))
    standalone = [row for row in photos['storefronts'] if row.get('sourcePhoto')]
    seen={entry['name'] for entry in bays}
    authored={}
    for row in standalone:
        name,source=row['name'],row['source']
        if name in seen or source in street_grids or any(Path(x).name!=x for x in (name,source)):
            raise ValueError(f'Duplicate/invalid individual photo source: {name}')
        variant=row.get('variantOf')
        if variant:
            parent=authored.get(variant)
            # A category variant changes typography/trade only. Share exact
            # photo and calibrated relief rather than duplicating source PNGs.
            fields=('source','bounds','outer','opening','sourcePhoto','license','photoAuthor',
                    'sourceURL','sourceSHA256','sourceQuadPixels')
            geometry=lambda r:[{k:v for k,v in m.items() if k not in ('lettering','typeface')} for m in r['features']]
            if (not parent or parent.get('variantOf') or not row.get('tradeOnly') or
                    any(row.get(k)!=parent.get(k) for k in fields) or geometry(parent)!=geometry(row)):
                raise ValueError(f'Invalid calibrated photo variant: {name}')
        elif name!=source:
            raise ValueError(f'An independent photo must own its source: {name}')
        seen.add(name)
        authored[name]=row
        if survey:=row.get('packedSurvey'):
            # These separate CC0 photographs ship already cropped/encoded;
            # never resample their runtime JPEG a second time.
            file=kit/'textures'/(name+'.jpg')
            if hashlib.sha256(file.read_bytes()).hexdigest()!=survey['sha256']:
                raise ValueError(f'Packed photograph does not match calibrated source: {name}')
            with Image.open(file) as tile:
                if [0,0,*tile.size]!=row['bounds']:
                    raise ValueError(f'Wrong packed photograph dimensions: {name}')
                bays.append(street_photo(tile,row,None))
            if not catalog_only and file.resolve()!=(output/file.name).resolve():
                shutil.copyfile(file,output/file.name)
            continue
        with Image.open(sheets/(source+'.png')) as tile:
            bays.append(street_photo(tile,row,None if catalog_only else output))
    assert len(bays)==len(photos['storefronts'])
    write_catalog(output,facades,bays,panels)
    if catalog_only or standalone_only:
        return
    # Filter each window independently so neighbouring frames cannot bleed.
    panes = Image.new('RGB',(512,512))
    for i,window in split_sheet('windows',8,8,range(64)):
        panes.paste(window.resize((64,64),Image.Resampling.LANCZOS),(i%8*64,i//8*64))
    panes.save(output/'panes.jpg',quality=95,subsampling=0)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    parser.add_argument('source', type=Path, nargs='?')
    parser.add_argument('--catalog-only', action='store_true', help='Update measurements without re-encoding images')
    parser.add_argument('--standalone-only',action='store_true',help='Pack individually measured CC0 street photos without rewriting old JPEGs')
    pack(**vars(parser.parse_args()))
