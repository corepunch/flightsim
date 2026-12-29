"""Cook one real Q3 spot's direct-only irradiance against an exact BSP stage.

The resulting sparse channel is an optional *subtractive* direct visibility
input, never a second bake replacing total light or a painted shadow.
Only unambiguous original lightmap-chart texels are accepted by version 1.
"""
import argparse
import hashlib
import json
import math
import re
import shutil
import struct
import subprocess
import tempfile
from pathlib import Path

TILE = 128
RGB_BYTES = TILE*TILE*3


def digest(b):
    return hashlib.sha256(b).hexdigest()


def read_bsp(data):
    if data[:8] != b'IBSP'+struct.pack('<i',46):
        raise ValueError('Expected Quake III IBSP v46')
    lumps = []
    for i in range(17):
        offset, length = struct.unpack_from('<ii',data,8+i*8)
        if offset<0 or length<0 or offset+length>len(data):
            raise ValueError(f'Bad BSP lump {i}')
        lumps.append(data[offset:offset+length])
    faces = list(struct.iter_unpack('<26i',lumps[13]))
    verts = list(struct.iter_unpack('<10f4B',lumps[10]))
    return lumps,faces,verts


def verify_geometry(base,other):
    a,fa,va = base
    b,fb,vb = other
    if len(fa)!=len(fb) or len(va)!=len(vb):
        raise ValueError('Lighting bake changed face or vertex count')
    if any(a[i]!=b[i] for i in range(1,17) if i not in (10,13,14,15)):
        raise ValueError('Lighting bake changed other BSP geometry or visibility')
    if any(x[:7]!=y[:7] or x[8:]!=y[8:] for x,y in zip(fa,fb)):
        raise ValueError('Lighting bake changed exact face identity')
    if any(x[:5]!=y[:5] or x[7:10]!=y[7:10] for x,y in zip(va,vb)):
        raise ValueError('Lighting bake changed physical vertex or base material UV')


def bounds(verts,face):
    uv = [(v[5]*TILE-.5,v[6]*TILE-.5) for v in verts[face[3]:face[3]+face[4]]]
    if not uv:
        raise ValueError('Empty face chart')
    return (max(0,math.floor(min(p[0] for p in uv))),
            max(0,math.floor(min(p[1] for p in uv))),
            min(TILE-1,math.ceil(max(p[0] for p in uv))),
            min(TILE-1,math.ceil(max(p[1] for p in uv))))


def rectangle(b,face,verts):
    x0,y0,x1,y1=bounds(verts,face)
    page=face[7]
    if page<0 or (page+1)*RGB_BYTES>len(b):
        raise ValueError('Invalid direct bake tile')
    for y in range(y0,y1+1):
        for x in range(x0,x1+1):
            o=page*RGB_BYTES+(y*TILE+x)*3
            yield x,y,tuple(b[o:o+3])


def sparse_channel(base_bytes,spot_bytes,empty_bytes,world_bytes,spot_index):
    base,spot,empty=map(read_bsp,(base_bytes,spot_bytes,empty_bytes))
    verify_geometry(base,spot);verify_geometry(base,empty)
    B,bfaces,bverts=base; S,sfaces,sverts=spot; E,efaces,everts=empty
    authored=json.loads(world_bytes); fixture=authored['spotlights'][spot_index]
    # The authoring axes are x,-game-z,game-y.
    engine=lambda v:[v[0],v[2],-v[1]]
    origin,target=engine(fixture['origin']),engine(fixture['target'])
    active={};receivers=[];distance=0.
    for i,(bf,sf,ef) in enumerate(zip(bfaces,sfaces,efaces)):
        if bf[7]<0:
            # Vertex-lit receivers require a different interpolation channel.
            if any(s[10:13]!=e[10:13] for s,e in zip(
                    sverts[sf[3]:sf[3]+sf[4]],everts[ef[3]:ef[3]+ef[4]])):
                raise ValueError(f'Fixture affects unsupported vertex-lit face {i}')
            continue
        # Q3 stores unused atlas padding as zero; the no-light minimum of
        # actual mapped luxels is otherwise uniform for this v1 contract.
        baseline={rgb for _,_,rgb in rectangle(E[14],ef,everts) if any(rgb)}
        if len(baseline)>1:
            raise ValueError(f'No-light baseline is not uniform on face {i}')
        zero=next(iter(baseline),(0,0,0))
        positive=[(x,y,tuple(max(0,a-b) for a,b in zip(rgb,zero)))
                  for x,y,rgb in rectangle(S[14],sf,sverts)
                  if any(a>b for a,b in zip(rgb,zero))]
        if not positive:
            continue
        deltas=[((s[5]-b[5])*TILE,(s[6]-b[6])*TILE)
                for b,s in zip(bverts[bf[3]:bf[3]+bf[4]],sverts[sf[3]:sf[3]+sf[4]])]
        dx,dy=map(round,deltas[0])
        if any(abs(x-dx)>.002 or abs(y-dy)>.002 for x,y in deltas):
            raise ValueError(f'Active direct face {i} is not an integral chart remap')
        x0,y0,x1,y1=bounds(bverts,bf)
        for x,y,rgb in positive:
            u,v=x-dx,y-dy
            if not (x0<=u<=x1 and y0<=v<=y1):
                raise ValueError(f'Direct sample falls outside original face {i}')
            key=(bf[7],u,v);offset=key[0]*RGB_BYTES+(v*TILE+u)*3
            if any(a>b for a,b in zip(rgb,B[14][offset:offset+3])):
                raise ValueError(f'Direct light exceeds baked total at {key}')
            if key in active and active[key]!=rgb:
                raise ValueError(f'Ambiguous shared direct texel {key}')
            active[key]=rgb
        receivers.append(i)
        for vertex in bverts[bf[3]:bf[3]+bf[4]]:
            point=engine([x/32 for x in vertex[:3]])
            distance=max(distance,math.dist(origin,point))
    receiver_ids=set(receivers)
    for i,face in enumerate(bfaces):
        if i in receiver_ids or face[7]<0:
            continue
        x0,y0,x1,y1=bounds(bverts,face)
        if any(page==face[7] and x0<=u<=x1 and y0<=v<=y1 for page,u,v in active):
            raise ValueError(f'Direct channel aliases another base face {i}')
    if not active:
        raise ValueError('Selected authored spotlight has no supported direct contribution')
    pages={}
    for (page,x,y),rgb in sorted(active.items(),key=lambda kv:(kv[0][0],kv[0][2],kv[0][1])):
        pages.setdefault(page,[]).append([x,y,*rgb])
    return {'format':'q3-baked-direct-v1','bspSHA256':digest(base_bytes),
            'sourceWorldSHA256':digest(world_bytes),'spotIndex':spot_index,
            'fixture':{'origin':origin,'target':target,'coneDegrees':fixture['cone'],
                       'rangeMetres':math.ceil(distance*10)/10},
            'faces':receivers,'lightmaps':[{'index':page,'texels':rows} for page,rows in pages.items()]}


def groups(source):
    level=0; lines=[]
    for line in source.splitlines():
        if line.strip()=='{':
            level+=1
        lines.append(line)
        if line.strip()=='}':
            level-=1
            if level==0:
                yield '\n'.join(lines).strip()
                lines=[]
    if level:
        raise ValueError('Unbalanced authored map')


def direct_cook(stage,world_bytes,spot_index,q3map2):
    stage=Path(stage)
    map_path=stage/'baseq3/maps/world.map'
    bsp_path=map_path.with_suffix('.bsp')
    if not map_path.with_suffix('.srf').is_file():
        raise ValueError('Direct light requires the genuine world.srf from the exact Q3 BSP stage')
    original=bsp_path.read_bytes()
    entity_lump=read_bsp(original)[0][0].decode('ascii',errors='strict')
    samples=re.search(r'-samplesize ([\d.]+)',entity_lump)
    if not samples:
        raise ValueError('Compiled BSP does not record its native sample density')
    world=json.loads(world_bytes)
    fixture=world['spotlights'][spot_index]
    authored=list(groups(map_path.read_text()))
    tag=f'depot_spot_{spot_index}'
    lamp=[e for e in authored if '"classname" "light"' in e and f'"target" "{tag}"' in e]
    aim=[e for e in authored if '"classname" "target_position"' in e and f'"targetname" "{tag}"' in e]
    if len(lamp)!=1 or len(aim)!=1:
        raise ValueError('Authored spot target not unique in exact compiler stage')
    def prop(entity,name):
        match=re.search(r'^"'+re.escape(name)+r'" "([^"]+)"$',entity,re.M)
        if not match:
            raise ValueError(f'Authored fixture lacks {name}')
        return [float(v) for v in match.group(1).split()]
    expected_origin=[x*32 for x in fixture['origin']]
    expected_target=[x*32 for x in fixture['target']]
    radius=max(1,math.dist(expected_origin,expected_target)*math.tan(math.radians(fixture['cone']/2))-16)
    for got,want in ((prop(lamp[0],'origin'),expected_origin),(prop(aim[0],'origin'),expected_target),
                     (prop(lamp[0],'light'),[fixture['strength']]),(prop(lamp[0],'_color'),fixture['color']),
                     (prop(lamp[0],'radius'),[radius])):
        if len(got)!=len(want) or not all(math.isclose(a,b,abs_tol=1e-4,rel_tol=1e-5)for a,b in zip(got,want)):
            raise ValueError('Fixture source metadata does not match exact compiled stage')
    first=re.sub(r'^"(?:_ambient|ambient|_minlight)"\s+"[^"]*"$',
                 lambda m:m.group(0).split()[0]+' "0"',authored[0],flags=re.M)
    others=[e for e in authored[1:]if '"classname" "light"' not in e and '"classname" "target_position"' not in e]
    spawn='{\n"classname" "worldspawn"\n"_ambient" "0"\n"ambient" "0"\n"_minlight" "0"\n}'
    results=[]
    for enabled in (True,False):
        with tempfile.TemporaryDirectory() as work:
            folder=Path(work)/'stage';shutil.copytree(stage/'baseq3',folder/'baseq3')
            for script in (folder/'baseq3/scripts').glob('*.shader'):
                text=re.sub(r'^\s*q3map_(?:surfacelight|lightimage|sun)\s+[^\n]*\n','\n',script.read_text(),flags=re.M|re.I)
                script.write_text(text)
            target_map=folder/'baseq3/maps/world.map';target_bsp=target_map.with_suffix('.bsp')
            target_map.write_text('\n'.join([first,*others,*([*lamp,*aim] if enabled else [])])+'\n')
            # q3map2 imports light entities from the source .map as well as
            # BSP entity targets. Do not duplicate the selected light.
            entities=('\n'.join([spawn,*(aim if enabled else [])])+'\n\0').encode()
            data=bytearray(original)
            data.extend(bytes((-len(data))%4))
            struct.pack_into('<ii',data,8,len(data),len(entities));data.extend(entities)
            target_bsp.write_bytes(data)
            command=[str(Path(q3map2).resolve()),'-game','quake3','-fs_basepath',str(folder),'-light',
                     '-samplesize',samples.group(1),'-bounce','0','-brightness',str(world['brightness']),str(target_bsp)]
            result=subprocess.run(command,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
            log=result.stdout
            print(log,flush=True)
            result.check_returncode()
            if not re.search(r'^\s*0 point lights\s*$',log,re.M) or not re.search(
                    rf'^\s*{int(enabled)} spotlights\s*$',log,re.M):
                raise ValueError('Compiler did not isolate the single authored fixture')
            results.append(target_bsp.read_bytes())
    return sparse_channel(original,*results,world_bytes,spot_index)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('stage',type=Path,help='Exact q3map2 build stage containing baseq3/maps/world.map, world.bsp and world.srf')
    parser.add_argument('world',type=Path,help='Exact authored .world.json')
    parser.add_argument('spot',type=int);parser.add_argument('output',type=Path)
    parser.add_argument('--q3map2',type=Path,required=True)
    args=parser.parse_args()
    if args.spot<0:
        parser.error('spot must be a nonnegative authored index')
    doc=direct_cook(args.stage,args.world.read_bytes(),args.spot,args.q3map2)
    args.output.write_text(json.dumps(doc,separators=(',',':'))+'\n')

if __name__=='__main__':
    main()
