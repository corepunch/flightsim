#!/usr/bin/env python3
"""Every linked public landmark must ship the real IBSP, raster roles and matching patch grid."""
import argparse, hashlib, json, re, struct
from pathlib import Path
from PIL import Image

GAME=Path(__file__).resolve().parents[1]
HEADER=struct.Struct('<4sHHfI32s32s')
def check(mapdir):
    data=GAME/'data';rooms=data/'interiors'
    layout=json.loads((mapdir/'layout.json').read_text())
    addressed={item['id'] for item in layout['landmarks'] if item.get('publicInterior')}
    assert addressed=={p.parent.name for p in rooms.glob('*/materials.json')}, 'directory must map to a real public address'
    for name in sorted(addressed):
        path=rooms/name;manifest=json.loads((path/'materials.json').read_text())
        key=manifest['map'];roles=manifest['materials'];assert re.fullmatch('[a-z0-9_-]+',key)
        assert set(manifest['emissive']).issubset(roles)
        blob=(path/(key+'.bsp')).read_bytes();assert blob[:8]==b'IBSP'+struct.pack('<i',46)
        lumps=[blob[o:o+n] for o,n in struct.iter_unpack('<ii',blob[8:8+17*8])]
        art=[v[0].split(b'\0')[0].decode().removeprefix('textures/') for v in struct.iter_unpack('<64sii',lumps[1])]
        faces=list(struct.iter_unpack('<26i',lumps[13]))
        used={art[f[0]] for f in faces if not art[f[0]].startswith('depot/')}
        assert used.issubset(roles),(name,used-set(roles))
        assert all(re.fullmatch('[a-z0-9_-]+/[a-z0-9_-]+',k) for k in set(roles)|set(roles.values()))
        for raster in set(roles.values()):
            src=(data if raster.startswith('street-props/') else path/'textures')/(raster+'.jpg')
            with Image.open(src) as tile:assert tile.format=='JPEG' and 0<max(tile.size)<=512,(name,src,tile.size)
        grid=(path/(key+'.q3grid')).read_bytes()
        magic,v,n,units,spans,a,b=HEADER.unpack_from(grid)
        assert (magic,v,n,units)==(b'Q3PG',1,HEADER.size,32.) and spans>0
        assert a==hashlib.sha256(blob).digest() and b==hashlib.sha256(grid[n:]).digest()
        if name=='st-elian':
            assert len([f for f in faces if f[2]==2])==12 and 'elian/rose' in used
            pews=[f for f in faces if art[f[0]]=='elian-pew/oak'];vertices=list(struct.iter_unpack('<10f4B',lumps[10]))
            assert pews and all(f[2]==3 and f[7]==-3 for f in pews) and sum(f[6]//3 for f in pews)==1600
            assert len({v[10:13] for f in pews for v in vertices[f[3]:f[3]+f[4]]})>20
        print(f'PASS {name}: {len(used)} actual BSP roles; {spans} certified curve spans; all mapped rasters within budget.')
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--map',type=Path,default=GAME/'data/maps/smena');check(p.parse_args().map)
