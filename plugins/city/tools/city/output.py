"""Street fixtures and radar layers for authored districts."""
import struct

import numpy as np
from PIL import Image, ImageDraw
import shapely as geo

from city.survey import FRAME
from city.terrain.mesh import FLOOR, parts


# VIL6/VIL7 kind ordinals match LCFixtureKind in the native reader.
KINDS = ('lamp','bin','bench','hydrant','meter','news','tree','post','stop','phone','palm','bollard','shelter',
         'parasol','lounger','loungerRaised','picnicTable','lifeRing','pierLight','crate','pierBench','pierBin',
         'launchPier','linerPier','container','gantry','decoration')
PIERS = frozenset(('launchPier','linerPier'))


class DeckLevel(float):
    """Absolute deck or stacked-cargo height, never terrain elevation or curb rise."""


def world_props(walk,trees,fixtures):
    for x,z in trees:
        model = (round(32*x)*73856093 ^ round(32*z)*19349663) % 3
        yield (6,x,FLOOR if walk.covers(geo.Point(x,z)) else 0,z,0,1,model)
    for item in fixtures:
        x,z = item['point']
        kind = item['kind']
        y = DeckLevel(item['deckLevel']) if 'deckLevel' in item else FLOOR if walk.covers(geo.Point(x,z)) else 0
        yield (KINDS.index(kind),x,y,z,item['yaw'],item.get('scale',1),item.get('size',item.get('variant',0)))


def write_props(output,props,controls,walk,ramps,city,*,cable_context=None,transport=None):
    from city.terrain.mesh import ramp_rise, ramp_index
    index = ramp_index(ramps)
    props.extend((7,x,FLOOR if walk.covers(geo.Point(x,z)) else 0,z,0,1,0)
                 for c in controls for x,z in (h['point'] for h in c['heads']))
    world=[]
    for kind,x,y,z,yaw,scale,variant in props:
        if not isinstance(y,DeckLevel):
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


def chart(output,road,walk,cover,buildings,rail=(),green=(),*,frame=FRAME,transport=None):
    low = np.array(frame.bounds[:2])
    span = np.array(frame.bounds[2:])-low
    def pixels(image,line):
        return [tuple(q) for q in (geo.get_coordinates(line)-low)*(np.asarray(image.size)/span)]
    def layer(image,g,color):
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
                    brush.line(pixels(radar,geo.LineString(p[i:min(i+2,len(p))])),fill='#c0b9a2',width=4)
    radar.save(output/'radar.jpg',quality=92)
    # Unclassified land is neutral hardscape. Only explicit grass gets turf.
    background = '#ff0000'
    land = Image.new('RGB',(1024,1024),background)
    for p,kind in cover:
        if kind=='grass':
            layer(land,p,'#000000')
    land.save(output/'landcover.png')
