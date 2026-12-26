"""Street fixtures and radar layers for authored districts."""
import struct

import numpy as np
from PIL import Image, ImageDraw, ImageChops
import shapely as geo

from city.survey import FRAME
from city.terrain.mesh import FLOOR, parts


# VIL6/VIL7 kind ordinals match LCFixtureKind in the native reader.
KINDS = ('lamp','bin','bench','hydrant','meter','news','tree','post','stop','phone','palm','bollard','shelter',
         'parasol','lounger','loungerRaised','picnicTable','lifeRing','pierLight','crate','pierBench','pierBin',
         'launchPier','linerPier','container','gantry','decoration','bush')
PIERS = frozenset(('launchPier','linerPier'))


class AbsoluteLevel(float):
    """Fitted world height (deck, stack or exact ground face), no second relief/rise."""


def world_props(walk,trees,fixtures,tree_traits=None):
    from city.landscape import tree_trait
    for x,z in trees:
        yaw,scale,model=tree_trait(tree_traits or {},(x,z))
        yield (6,x,FLOOR if walk.covers(geo.Point(x,z)) else 0,z,yaw,scale,model)
    for item in fixtures:
        x,z = item['point']
        kind = item['kind']
        if 'groundLevel' in item:
            if 'deckLevel' in item:raise ValueError('Fixture cannot use both ground and deck levels')
            y=AbsoluteLevel(item['groundLevel'])
        elif 'deckLevel' in item:y=AbsoluteLevel(item['deckLevel'])
        else:y=FLOOR if walk.covers(geo.Point(x,z)) else 0
        yield (KINDS.index(kind),x,y,z,item['yaw'],item.get('scale',1),item.get('size',item.get('variant',0)))


def write_props(output,props,controls,walk,ramps,city,*,cable_context=None,transport=None,extras=()):
    from city.terrain.mesh import ramp_rise, ramp_index
    index = ramp_index(ramps)
    props.extend((7,x,FLOOR if walk.covers(geo.Point(x,z)) else 0,z,0,1,0)
                 for c in controls for x,z in (h['point'] for h in c['heads']))
    # Preserve all old fixture ordinals, including signal heads and
    # utility cable references. Optional late scenic objects append only.
    props.extend(extras)
    world=[]
    for kind,x,y,z,yaw,scale,variant in props:
        if not isinstance(y,AbsoluteLevel):
            if y:
                point = np.array([x,z])
                nearby = index.query(geo.Point(x,z))
                y *= min((ramp_rise(point,ramps[i]) for i in nearby),default=1)
            y += city.elevation(np.array([x,z]))
        world.append((kind,x,y,z,yaw,scale,variant))
    spans=[]
    if cable_context is not None:
        from city.utility_lines import bake
        spans=bake(world,city=city,**cable_context)
    with (output/'world.bin').open('wb') as f:
        roads=transport.packets() if transport else []
        f.write(struct.pack('<4sII',b'VIL8' if roads else b'VIL7' if spans else b'VIL6',len(roads),len(world)))
        f.writelines(roads)
        for kind,x,y,z,yaw,scale,variant in world:
            if kind==12:
                f.write(struct.pack('<I7f',kind,x,y,z,yaw,scale,*variant))
            else:
                f.write(struct.pack('<I5fB',kind,x,y,z,yaw,scale,variant))
        f.write(struct.pack('<IH',0,0))
        if spans or roads:
            f.write(struct.pack('<H',len(spans)))
            f.writelines(struct.pack('<II',a,b) for a,b in spans)
    if cable_context is not None:
        print(f'Utility line spans: {len(spans)}',flush=True)


def write_chart(path, frame, layers):
    """HCP1: ordered RGB fills, signed winding rings, normalized U16 XY."""
    from shapely.geometry.polygon import orient

    bounds = np.array(frame.bounds)
    span = bounds[2:] - bounds[:2]
    # Subpixel at ordinary radar scale. Keep courtyards and block interiors.
    tolerance = min(span) / 8192
    data = bytearray(b'HCP1')
    for color, shapes in layers:
        surface = geo.union_all(shapes).intersection(frame).simplify(tolerance)
        rings = bytearray()
        for polygon in parts(surface):
            polygon = orient(polygon)
            for ring in (polygon.exterior, *polygon.interiors):
                xy = geo.get_coordinates(ring)[:-1]
                points = np.rint((xy - bounds[:2]) * (65535 / span))
                if not ((points >= 0) & (points <= 65535)).all():
                    raise ValueError('Chart vertex outside clipped frame')
                rings.extend(struct.pack('<I', len(points)))
                rings.extend(points.astype('<u2').tobytes())
        if rings:
            data.extend(struct.pack('<II', int(color[1:], 16), len(rings)))
            data.extend(rings)
    path.write_bytes(data)


def chart(output,road,walk,cover,buildings,rail=(),green=(),*,frame=FRAME,transport=None):
    low = np.array(frame.bounds[:2])
    span = np.array(frame.bounds[2:])-low
    def pixels(image,line):
        return [tuple(q) for q in (geo.get_coordinates(line)-low)*(np.asarray(image.size)/span)]
    layers = []
    def add_shape(color, geometry):
        if not layers or layers[-1][0] != color:
            layers.append((color, []))
        layers[-1][1].append(geometry)

    def layer(image,g,color):
        if image is radar:
            add_shape(color, g)
        brush = ImageDraw.Draw(image)
        for p in parts(g):
            if not p.interiors:
                brush.polygon(pixels(image,p.exterior),color)
                continue
            # A road/walk polygon may enclose an entire grassy block. Its
            # hole is transparent, not the world background color.
            mask = Image.new('L',image.size,0)
            draw = ImageDraw.Draw(mask)
            draw.polygon(pixels(image,p.exterior),255)
            for r in p.interiors:
                draw.polygon(pixels(image,r),0)
            image.paste(color,(0,0,*image.size),mask)
    background = '#d7d4be'
    add_shape(background, frame)
    # JPEG is the cook-time reference for cartography checks only.
    radar = Image.new('RGB',(1024,1024),background)
    for p in green:
        layer(radar,p,'#88a68a')
    for p,kind in cover:
        color = {'sand':'#e7d19e','water':'#5a91a1','yard':'#9a9791'}.get(kind)
        if color:
            layer(radar,p,color)
    for g in walk:
        layer(radar,g,'#eee8d6')
    for g in road:
        layer(radar,g,'#ffffff')
    for p,h,b in buildings:
        layer(radar,p,'#657584')
    for line in rail:
        add_shape('#9a6047', line.buffer(span[0] / 1024, cap_style='flat'))
        ImageDraw.Draw(radar).line(pixels(radar,line),
                                   fill='#9a6047',width=2)
    if transport:
        from city.transport import TUNNEL
        brush=ImageDraw.Draw(radar)
        for transport_span in transport.spans:
            if transport_span.mode!=TUNNEL:
                for q in transport_span.quads(): layer(radar,q,'#efe4c5' if transport_span.mode==4 else '#f8f6df')
            else:
                p=transport_span.samples[:,:2]
                for i in range(0,len(p)-1,3):
                    dash = geo.LineString(p[i:i+2])
                    add_shape('#c0b9a2', dash.buffer(span[0] / 512, cap_style='flat'))
                    brush.line(pixels(radar,dash),fill='#c0b9a2',width=4)
    write_chart(output/'radar.bin', frame, layers)
    radar.save(output/'radar.jpg',quality=92)
    # Unclassified land is neutral hardscape. Only explicit grass gets turf.
    background = '#ff0000'
    land = Image.new('RGB',(1024,1024),background)
    for p,kind in cover:
        if kind=='grass':
            layer(land,p,'#000000')
    # Semantic bare/compacted soil under actual play/shrub beds. Rasterize
    # at quarter-texel spacing, then area filter, so a narrow shrub bed is
    # proportional coverage rather than an entire 2m-wide dirt pixel.
    # Hold the green channel inside the same land class as the grass mask.
    worn=[p for p,kind in cover if kind=='worn']
    if worn:
        # Sample subpixel centres rather than inclusive polygon outlines,
        # which systematically overstate small elongated soil beds.
        width,height=land.width*4,land.height*4
        samples=np.zeros((height,width),dtype=bool)
        pitch=span/np.array([width,height]);extent=np.array([width,height])
        for polygon in parts(geo.union_all(worn)):
            a,b=np.floor((np.array(polygon.bounds[:2])-low)/pitch).astype(int)
            c,d=np.ceil((np.array(polygon.bounds[2:])-low)/pitch).astype(int)
            a,b=np.maximum(0,(a,b));c,d=np.minimum(extent,(c,d))
            if c<=a or d<=b:continue
            x=low[0]+(np.arange(a,c)+.5)*pitch[0]
            z=low[1]+(np.arange(b,d)+.5)*pitch[1]
            samples[b:d,a:c] |= geo.contains_xy(polygon,x[None,:],z[:,None])
        mask=Image.fromarray(samples.astype('u1')*255)
        coverage=mask.resize(land.size,Image.Resampling.BOX)
        red,_,blue=land.split()
        land=Image.merge('RGB',(red,ImageChops.darker(coverage,ImageChops.invert(red)),blue))
    land.save(output/'landcover.png')
