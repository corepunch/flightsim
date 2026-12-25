"""Read the actual cooked dry public footway for optional lane permissions.
No graph edge, route, parking, terrain or signal is changed.
"""
import math
import shapely as geo
from city.traffic.routes import continuous

def packed_infrastructure(path,elevation):
    """Real fixed retaining/pier/rail footprints from the native VIL8
    stations. Only additional dry-side recovery permissions are gated;
    existing ground or deck travel routes are not changed.
    """
    import struct
    import numpy as np
    raw=path.read_bytes();magic,count,_=struct.unpack_from('<4sII',raw)
    if magic!=b'VIL8':raise ValueError('Dry-side rooms require native VIL8 physical transport footprints')
    offset=12;out=[]
    for _ in range(count):
        n,width,lanes,slot,mode=struct.unpack_from('<HfBBB',raw,offset);offset+=9
        rows=list(struct.iter_unpack('<7fB',raw[offset:offset+29*n]));offset+=29*n
        half=width*.5
        for a,b in zip(rows,rows[1:]):
            p=np.asarray(a[:2]);q=np.asarray(b[:2]);u=np.asarray(a[3:5]);v=np.asarray(b[3:5]);sa,sb=a[6],b[6]
            landing=mode==3 and a[7]&8
            if (mode in (1,2)) or landing:
                for side,bit in ((-1,2),(1,4)):
                    inner=p+u*half*sa*side;other=q+v*half*sb*side
                    levels=elevation(np.asarray([inner,other]))
                    # Actual native non-tunnel merge opening and 35cm
                    # retaining wall threshold. Terrain relief is stored
                    # at centimeter precision; include its rounding band.
                    if mode!=2 and ((a[7]|b[7])&bit or min(levels[0]-a[2],levels[1]-b[2])<.34):continue
                    out.append(geo.Polygon([inner,other,other+v*.34*side,inner+u*.34*side]))
            else:
                if a[7]&1 and mode!=4:
                    # Same physical pier as native readBridge: width*.24
                    # on either side, plus its 0.6m longitudinal support.
                    f=np.asarray([u[1],-u[0]])*.6
                    left=p-u*width*.24;right=p+u*width*.24
                    out.append(geo.Polygon([left-f,right-f,right+f,left+f]))
                if min(a[5],b[5])>=.2:
                    for side in (-1,1):
                        l=p+u*half*sa*side;r=q+v*half*sb*side
                        steps=max(1,math.ceil(np.linalg.norm(r-l)/.22))
                        ts=np.linspace(0,1,steps+1);samples=l+ts[:,None]*(r-l)
                        deck=a[2]+ts*(b[2]-a[2]);ground=elevation(samples)
                        # Native rail height test 1.25m. Include the
                        # actual .13m public walk rise/relief rounding
                        # band in the projected conservative envelope.
                        if min(abs(deck-ground))<=1.40:
                            out.append(geo.LineString([l,r]).buffer(.14,cap_style='round'))
    return [q if q.is_valid else geo.make_valid(q) for q in out if not q.is_empty]


def physical(root,fleet,source_solids,elevation,region,margin=.38):
    from city.public_seating import surfaces,world_props,rect
    import json
    walk,road=surfaces(root/'terrain.plan',region)
    _,baked=world_props(root,fleet)
    activity=json.loads((root/'activity.json').read_text())
    models={r['id']:r['halfSize'] for r in fleet}
    for row in activity.get('fittedParking',()):
        x,z,yaw=row['pose'];width,length=models[row['model']]
        baked.append(rect(x,z,-yaw,width,length))
    solids=list(source_solids)+baked+packed_infrastructure(root/'world.bin',elevation)
    safe=continuous(walk).buffer(-margin,quad_segs=2).difference(continuous(road).buffer(margin,quad_segs=2))
    geo.prepare(safe);return safe,geo.STRtree(solids)
