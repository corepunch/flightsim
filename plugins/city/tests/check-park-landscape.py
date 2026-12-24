#!/usr/bin/env python3
"""Deterministic clustered planting, actual HPR5 bounds and collision invariants."""
from copy import deepcopy
from pathlib import Path
from types import SimpleNamespace
import math
import struct
import sys
import tempfile

import numpy as np
import shapely as geo
from PIL import Image

ROOT=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(ROOT/'plugins/city/tools'))
from city.survey import Survey
from city.landscape import (TREE_RADIUS,TREE_LEAF,PALM_RADIUS,PALM_LEAF,TRUNK,BUSH_HALF,BUSH_HEIGHT,
                            populate,tree_trait,trunk,foliage_outline)
from city.decorations import catalog, prop_outline
from city.output import world_props,write_props,KINDS,chart
from city.traffic.routes import walks
from city.traffic.population import patrol_slots


def verify_hpr():
    """The canopy/collision budget comes from the actual shipping near/far kit."""
    folder=ROOT/'games/harbor-district/data/foliage'
    for species in ('tree','palm','bush'):
        for variant in range(3):
            raw=(folder/f'{species}{variant}.hprop').read_bytes();assert raw[:4]==b'HPR5';offset=4
            budgets={'tree':(116,40),'palm':(124,80),'bush':(20,8)}[species]
            for budget in budgets:
                vertices,ng=struct.unpack_from('<II',raw,offset);offset+=8
                groups=[struct.unpack_from('<II',raw,offset+8*i) for i in range(ng)];offset+=8*ng
                points=np.asarray([struct.unpack_from('<8f',raw,offset+32*i)[:3] for i in range(vertices)]);offset+=32*vertices
                n=sum(c for _,c in groups);indices=struct.unpack_from(f'<{n}H',raw,offset);offset+=2*n+vertices;offset=(offset+3)//4*4
                assert n//3==budget
                cursor=0
                for slot,count in groups:
                    p=points[np.asarray(indices[cursor:cursor+count])];cursor+=count
                    if species=='bush':
                        assert np.all(np.max(abs(p[:,[0,2]]),axis=0)<=np.asarray(BUSH_HALF[variant])+1e-5)
                        assert p[:,1].max()<=BUSH_HEIGHT[variant]+1e-5 and p[:,1].min()>=-.05
                    elif slot==1:
                        radius=(TREE_RADIUS if species=='tree' else PALM_RADIUS)[variant]
                        leaf=(TREE_LEAF if species=='tree' else PALM_LEAF)[variant]
                        assert np.linalg.norm(p[:,[0,2]],axis=1).max()<=radius+1e-5
                        assert p[:,1].min()>=leaf-1e-5,(species,variant,p[:,1].min(),leaf)
            assert offset==len(raw)


def fixture():
    survey=Survey();names=['Beverly Ridge','Mill Courts','Ocean Downtown','South Port']
    bounds=[(-180,-95,-60,25),(10,-95,130,25),(180,-95,300,25),(360,-95,480,25)]
    parks=[geo.box(*b) for b in bounds];survey.public_parks=tuple(parks)
    roads=geo.box(-210,28,490,40)
    paths=[];park_fixtures=[];original=[];grid=[]
    records=catalog()
    plan={'seed':71,'parks':bounds,'autoDistricts':{name:{'bounds':b} for name,b in zip(names,bounds)},
          'roads':[],'missionAnchors':{'walks':{'99':[[-175,-10],[-175,20]]},'parked':{'20':{'position':[361,20]}}}}
    for i,(name,b) in enumerate(zip(names,bounds)):
        x0,z0,x1,z1=b;cx=(x0+x1)/2
        paths.extend([geo.box(cx-2,z0,cx+2,z1),geo.box(x0,-2,x1,2)])
        for model,x,z in [('parkSwing',cx+12,-12),('parkPergola',cx+7,10),('parkFountain',cx-11,14)]:
            park_fixtures.append(dict(kind='decoration',model=model,point=[x,z],yaw=0.,scale=1,variant=records[model]['id'],district=name))
        original.append([x0+2,z1+1.2]) # explicitly authored curb tree remains unchanged
        grid.extend([[x,z] for x in range(x0+7,x1-5,16) for z in range(z0+7,z1-5,16)])
    walk=geo.union_all(paths);grass=geo.union_all(parks).difference(walk)
    survey.cover=[(grass,'grass')]
    survey.transport=SimpleNamespace(ground_reserve=geo.box(370,-90,390,-65))
    survey.entrance_paths=[geo.box(-168,13,-166,27)]
    survey.doors=geo.STRtree([geo.Point(-167,25)])
    metro=(geo.LineString([(-230,-91),(-50,-91)]),4.,{})
    trees=deepcopy(original+grid);before=deepcopy(park_fixtures)
    elevation=lambda p:np.zeros(np.shape(p)[:-1])
    traits,plants,wear,stats=populate(plan,survey,roads,walk,[],trees,grass,park_fixtures,metro,elevation,grid)
    assert park_fixtures==before and all(p in trees for p in original)
    assert all(tuple(p) not in traits for p in original)
    assert all(.27<=p['open']/p['area']<=.39 and p['groves'] and p['beds'] for p in stats['parks']),stats
    assert stats['removedGridTrees']==len(grid)
    assert stats['newParkTrees']>25 and len(plants)>24
    assert any(p['kind']=='palm' for p in plants),stats
    assert all(tuple(p) not in map(tuple,grid) for p in trees if p not in original)
    shapes=[];tree_sizes={name:[] for name in names}
    for p in trees:
        if p in original:continue
        yaw,size,variant=tree_trait(traits,p);assert .5<=size<=1.7 and -math.pi<=yaw<=math.pi
        shape=trunk(p,size);shapes.append(shape)
        point=geo.Point(p);zone=next(name for name,park in zip(names,parks) if park.covers(point));tree_sizes[zone].append(size)
        canopy=point.buffer(TREE_RADIUS[variant]*size)
        assert roads.distance(canopy)>.42 and not survey.transport.ground_reserve.intersects(canopy)
        assert not metro[0].buffer(metro[1]+8).intersects(canopy)
    assert np.mean(tree_sizes['Beverly Ridge'])>np.mean(tree_sizes['Mill Courts'])+.15
    for p in plants:shapes.append(foliage_outline(p))
    shape_index=geo.STRtree(shapes)
    a,b=shape_index.query(shapes,predicate='intersects');assert not any(i!=j for i,j in zip(a,b)), 'Plant physical solids overlap'
    play=geo.STRtree([prop_outline(p,records).buffer(.65) for p in park_fixtures])
    for shape in shapes:
        assert grass.covers(shape) and not roads.intersects(shape) and walk.distance(shape)>.54
        assert not survey.transport.ground_reserve.intersects(shape) and not play.query(shape,predicate='intersects').size
        assert not any(shape.intersects(p) for p in survey.entrance_paths)
        assert not shape.intersects(geo.LineString(plan['missionAnchors']['walks']['99']).buffer(1.35))
        assert not shape.intersects(geo.Point(plan['missionAnchors']['parked']['20']['position']).buffer(6.))
    assert walk.difference(geo.union_all(shapes)).equals(walk), 'Existing paths lost connectivity'
    assert wear.area>10 and grass.covers(wear) and not walk.intersection(wear).area and not roads.intersection(wear).area
    # Verify actual packed fixture ordinals, scale/yaw and explicit palm
    # variant codes. The unchanged authored trees still use the old recipe.
    props=list(world_props(walk,trees,plants,tree_traits=traits))
    assert sum(row[0]==KINDS.index('bush') for row in props)==sum(p['kind']=='bush' for p in plants)
    assert all(1<=row[-1]<=3 for row in props if row[0]==KINDS.index('palm'))
    with tempfile.TemporaryDirectory() as tmp:
        path=Path(tmp);write_props(path,props,[],walk,[],SimpleNamespace(elevation=elevation))
        chart(path,[roads],[walk],[(grass,'grass'),(wear,'worn')],[],green=[grass],frame=survey.frame)
        with Image.open(path/'landcover.png') as mask:
            pixels=np.asarray(mask);r,g=pixels[:,:,0],pixels[:,:,1]
            assert np.any((g>0)&(g<255)) and not np.any((r>0)&(g>0)), 'Worn soil mask is not fractional turf coverage'
            area=float(g.sum())/255*(survey.size_m/mask.width)**2
            assert .85*wear.area<=area<=1.15*wear.area,(wear.area,area)
        raw=(path/'world.bin').read_bytes();magic,spans,count=struct.unpack_from('<4sII',raw)
        assert magic==b'VIL6' and spans==0 and count==len(props)
        for i,row in enumerate(props):
            cooked=struct.unpack_from('<I5fB',raw,12+i*25)
            assert cooked[0]==row[0] and cooked[-1]==row[-1]
            assert np.allclose(cooked[4:6],row[4:6],atol=1e-6)
    return trees,traits,plants,wear.wkb,stats


def anchored_patrol():
    survey=Survey();survey.ways=[(None,geo.LineString([(-100,0),(100,0)]),dict(highway='footway',footway='sidewalk'))]
    square=SimpleNamespace(walk=geo.box(-100,-3,100,3),crossings=[],survey=survey)
    original=walks(square,[]);row=original[len(original)//2];anchor=[row[0],row[len(row)//2]]
    # The remote obstruction shortens the *other end* of the clear sidewalk,
    # moving ordinary sampling centres without touching the mission segment.
    distant=geo.Point(70,0).buffer(.45)
    legacy=walks(square,[distant]);a=np.asarray(anchor)
    assert all(min(np.linalg.norm(a-np.asarray([r[0],r[len(r)//2]])),np.linalg.norm(a-np.asarray([r[len(r)//2],r[0]])))>4 for r in legacy)
    reserved=patrol_slots(walks(square,[distant],anchors={'0':anchor}),{'0':anchor})
    assert [reserved[0][0],reserved[0][len(reserved[0])//2]]==anchor
    assert len(reserved)==len(legacy), 'Authored patrol duplicated instead of reserving a regular slot'
    try:walks(square,[geo.Point((a[0]+a[1])/2).buffer(.35)],anchors={'0':anchor})
    except ValueError as exc:assert 'No clear mapped sidewalk' in str(exc)
    else:raise AssertionError('An obstructed reserved mission was silently forced')


if __name__=='__main__':
    verify_hpr();a=fixture();b=fixture();assert a==b, 'Landscape proposals were not deterministic';anchored_patrol()
    print('PASS: 18 actual near/far tree/bush/palm envelopes, four district planting policies, deterministic groves, open lawns, retained props/streets, plant/path/collision/cable/rail/wear checks and native packed variants, exact unobstructed mission patrol reservation.')
