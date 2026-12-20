"""Street fixtures and radar layers for authored districts."""
import struct

import numpy as np
from PIL import Image, ImageDraw
import shapely as geo

from city.terrain.mesh import FLOOR, parts


def world_props(walk,trees,fixtures):
    kinds = ['lamp','bin','bench','hydrant','meter','news','tree','post','stop','phone','palm','bollard','shelter']
    for x,z in trees:
        model = (round(32*x)*73856093 ^ round(32*z)*19349663) % 3
        yield (6,x,FLOOR if walk.covers(geo.Point(x,z)) else 0,z,0,1,model)
    for item in fixtures:
        x,z = item['point']
        y = FLOOR if walk.covers(geo.Point(x,z)) else 0
        yield (kinds.index(item['kind']),x,y,z,item['yaw'],item.get('scale',1),item.get('size',item.get('variant',0)))


def write_props(output,props,controls,walk,ramps,city):
    from city.terrain.mesh import ramp_rise
    props.extend((7,x,FLOOR if walk.covers(geo.Point(x,z)) else 0,z,0,1,0)
                 for c in controls for x,z in (h['point'] for h in c['heads']))
    with (output/'world.bin').open('wb') as f:
        f.write(struct.pack('<4sII',b'VIL6',0,len(props)))
        for kind,x,y,z,yaw,scale,variant in props:
            if y:
                point = np.array([x,z])
                y *= min((ramp_rise(point,slope) for slope in ramps),default=1)
            y += city.elevation(np.array([x,z]))
            if kind==12:
                f.write(struct.pack('<I7f',kind,x,y,z,yaw,scale,*variant))
            else:
                f.write(struct.pack('<I5fB',kind,x,y,z,yaw,scale,variant))
        f.write(struct.pack('<IH',0,0))


def chart(output,road,walk,cover,buildings,rail=(),green=()):
    def layer(image,g,color):
        brush = ImageDraw.Draw(image)
        def path(ring):
            return [tuple(q) for q in (geo.get_coordinates(ring)+500)*(image.width/1000)]
        for p in parts(g):
            brush.polygon(path(p.exterior),color)
            for r in p.interiors:
                brush.polygon(path(r),background)
    background = '#d7d4be'
    radar = Image.new('RGB',(1024,1024),background)
    for p in green:
        layer(radar,p,'#88a68a')
    for g in walk:
        layer(radar,g,'#eee8d6')
    for g in road:
        layer(radar,g,'#ffffff')
    for p,h,b in buildings:
        layer(radar,p,'#657584')
    for line in rail:
        ImageDraw.Draw(radar).line([tuple(q) for q in (geo.get_coordinates(line)+500)*1.024],
                                   fill='#9a6047',width=2)
    radar.save(output/'radar.jpg',quality=92)
    # Unclassified land is neutral hardscape. Only explicit grass gets turf.
    background = '#ff0000'
    land = Image.new('RGB',(1024,1024),background)
    for p,kind in cover:
        if kind=='grass':
            layer(land,p,'#000000')
    land.save(output/'landcover.png')
