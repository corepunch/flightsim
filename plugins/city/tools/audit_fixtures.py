#!/usr/bin/env python3
"""Report actual cooked VIL6/VIL7/VIL8 world fixtures by model, height and neighborhood.

Unlike preflight sites this reads the file consumed by the native CityMap.
It is deliberately stdlib-only: agents can compare two cooked worlds without
opening the renderer or loading the geometry cooker.
"""
import argparse
from collections import Counter, defaultdict
import json
from pathlib import Path
import struct

# Stable native LCFixtureKind ordinals, not UI labels.
KINDS=('lamp','bin','bench','hydrant','meter','news','tree','post','stop','phone',
       'palm','bollard','shelter','parasol','lounger','loungerRaised','picnicTable',
       'lifeRing','pierLight','crate','pierBench','pierBin','launchPier','linerPier',
       'container','gantry','decoration','bush')


def world_fixtures(path,catalog):
    data=path.read_bytes()
    if len(data)<12:raise ValueError('Truncated world')
    magic,spans,n=struct.unpack_from('<4sII',data)
    if magic not in (b'VIL6',b'VIL7',b'VIL8'):raise ValueError('Expected production VIL6/VIL7/VIL8 world fixture data')
    offset=12
    for _ in range(spans):
        count=struct.unpack_from('<H',data,offset)[0]
        offset+=9+count*29 if magic==b'VIL8' else 8+count*25
    byid={r['id']:r for r in catalog.get('models',catalog.get('decorations',[]))}
    for _ in range(n):
        kind,=struct.unpack_from('<I',data,offset)
        if kind>=len(KINDS):raise ValueError(f'Unknown fixture kind {kind}')
        if kind==12:
            _,x,y,z,yaw,scale,w,d=struct.unpack_from('<I7f',data,offset);variant=0;offset+=32
        else:
            _,x,y,z,yaw,scale,variant=struct.unpack_from('<I5fB',data,offset);offset+=25
        key=KINDS[kind]
        if key=='decoration' and variant not in byid:raise ValueError(f'Unknown decor id {variant}')
        model=byid[variant]['name'] if key=='decoration' else key
        yield dict(kind=key,model=model,point=[round(x,3),round(z,3)],y=round(y,3),yaw=round(yaw,5),scale=scale,variant=variant)


def district(point,plan):
    x,z=point
    if -500<=x<=500 and -500<=z<=500:return 'Original core'
    choices=[]
    for name,row in plan.get('autoDistricts',{}).items():
        a,b,c,d=row['bounds']
        if a<=x<=c and b<=z<=d:choices.append(((c-a)*(d-b),name))
    if choices:return min(choices)[1]
    if x>=865 and -505<=z<=505:return 'Beachfront'
    if x>=830 and z>=505:return 'Dock Head'
    return 'Outer corridors'


def audit(world,plan,catalog):
    rows=list(world_fixtures(world,catalog));counts=Counter(r['model'] for r in rows)
    districts=defaultdict(Counter)
    for r in rows:
        r['district']=district(r['point'],plan)
        districts[r['district']][r['model']]+=1
    return dict(totalFixtures=len(rows),byModel=dict(sorted(counts.items())),
                byDistrict={k:dict(sorted(v.items())) for k,v in sorted(districts.items())},placements=rows)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('world',type=Path);parser.add_argument('plan',type=Path)
    parser.add_argument('output',type=Path);parser.add_argument('--catalog',type=Path)
    args=parser.parse_args();catalog=json.loads(args.catalog.read_text()) if args.catalog else {}
    result=audit(args.world,json.loads(args.plan.read_text()),catalog)
    args.output.parent.mkdir(parents=True,exist_ok=True)
    args.output.write_text(json.dumps(result,separators=(',',':'))+'\n')
    print(json.dumps({k:v for k,v in result.items() if k!='placements'},indent=2))
