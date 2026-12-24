"""Waterfront furnishing is scoped to authored sand and port yards."""
import math
import random

import numpy as np
import shapely as geo
from shapely.affinity import rotate, translate

# Match the existing HPR5 local footprint, plus an allowance for users.
# Parasols use a very small physical mast; canopy clearance is checked
# separately as an arrangement, and loungers may sit under the canopy.
HALF = {'parasol':(.11,.11),'lounger':(.33,.98),'loungerRaised':(.33,.98),
        'picnicTable':(.96,.83),'lifeRing':(.385,.21),'pierLight':(.11,.11),
        'crate':(.412,.205),'pierBench':(.92,.304),'pierBin':(.278,.278),
        'launchPier':(1.60,11),'linerPier':(2,14.5),'container':(1.22,3.03),'gantry':(6.5,3.5)}


def prop_outline(prop):
    w,d=np.asarray(HALF[prop['kind']])*prop.get('scale',1)
    if prop['kind']=='container' and prop.get('variant',0)>=4: d=6.095*prop.get('scale',1)
    rect=geo.box(-w,-d,w,d)
    return translate(rotate(rect,-prop['yaw']*180/math.pi,origin=(0,0)),*prop['point'])


def populate(plan,survey,road,walk,bays,trees):
    """Place clusters, not randomly scattered individual street objects."""
    props=[]; footprints=[]; stats={}
    sand=geo.union_all([p for p,k in survey.cover if k=='sand'])
    water=geo.union_all([p for p,k in survey.cover if k=='water'])
    yard=geo.union_all([p for p,k in survey.cover if k=='yard'])
    solids=geo.STRtree([*survey.footprints.geometries,road,walk,water,
                        *[b.approach(road) for b in bays],
                        *[geo.Point(p).buffer(.45) for p in trees]])
    rng=random.Random(f"{plan['seed']}:waterfront")
    def add(kind,x,z,yaw=0,scale=1,*,area,variant=0):
        prop=dict(kind=kind,point=[x,z],yaw=yaw,scale=scale,variant=variant)
        hull=prop_outline(prop)
        if not area.covers(hull.buffer(.25)) or solids.query(hull.buffer(.25),predicate='intersects').size or any(hull.dwithin(q,.12) for q in footprints):
            return False
        props.append(prop);footprints.append(hull)
        stats[kind]=stats.get(kind,0)+1
        return True
    for group in plan.get('waterfront',{}).get('beachGroups',[]):
        x,z=group
        if not sand.covers(geo.Point(x,z).buffer(1.9)):
            raise ValueError(f'Beach furniture outside sand at {group}')
        yaw=rng.uniform(-.22,.22)+math.pi/2
        if add('parasol',x,z,yaw,area=sand):
            for k,offset in enumerate((-1.03,1.03)):
                # Local X is tangent to the beach. Chairs face the sea.
                add('lounger' if k else 'loungerRaised',x+offset*math.cos(yaw),z-offset*math.sin(yaw),yaw,area=sand)
    for x,z in plan.get('waterfront',{}).get('picnicGroups',[]):
        add('picnicTable',x,z,0,area=sand)
        add('pierBin',x+2.6,z,0,area=sand)
    for x,z in plan.get('waterfront',{}).get('lifeguardPoints',[]):
        add('lifeRing',x,z,math.pi/2,area=sand)
    for corners in plan.get('waterfront',{}).get('cargoYards',[]):
        shape=geo.box(*corners).intersection(yard)
        # Working container bays aligned with access aisles, rather than a
        # continuous fence of tiny crates. The crane straddles the central
        # clear loading lane; stacks preserve the same actual footprint.
        x0,z0,x1,z1=shape.bounds
        midpoint=(x0+x1)/2
        add('gantry',midpoint,(z0+z1)/2,0,area=shape)
        for x in (x0+5,x0+12,x0+19,x1-19,x1-12,x1-5):
            z=z0+9
            while z<z1-9:
                variant=rng.randrange(8)
                half=6.095 if variant>=4 else 3.03
                if z+half>z1-3:break
                if add('container',x,z,0,area=shape,variant=variant):
                    # No other props occupy this footprint. Stacked pieces
                    # sit at the exact 2.59m height of the lower container.
                    if rng.random()<.30:
                        props.append(dict(kind='container',point=[x,z],yaw=0,scale=1,variant=variant,deckLevel=2.59))
                        stats['container']=stats.get('container',0)+1
                        if rng.random()<.18:
                            props.append(dict(kind='container',point=[x,z],yaw=0,scale=1,variant=variant,deckLevel=5.18))
                            stats['container']+=1
                z+=2*half+7.5
        for x,z in [(x0+27,z0+4),(x0+30,z0+6),(x1-25,z1-4),(x1-29,z1-6)]:
            add('crate',x,z,rng.choice((0.,math.pi/2)),rng.uniform(1.4,2.1),area=shape)
        for z in np.arange(z0+4,z1-3,24):
            add('pierLight',x1-2,float(z),0,1.4,area=shape)
    for pier in plan.get('waterfront',{}).get('piers',[]):
        kind=pier['kind']
        if kind not in ('launchPier','linerPier') or pier.get('scale')!=1:
            raise ValueError(f'Unsupported dock: {pier}')
        x,z=pier['point']; length=11 if kind=='launchPier' else 14.5
        direction=np.array([math.sin(pier['yaw']),math.cos(pier['yaw'])])
        land=geo.Point(np.array([x,z])-direction*length)
        sea=geo.Point(np.array([x,z])+direction*length)
        if water.covers(land) or not water.covers(sea) or not walk.dwithin(land,1.2):
            raise ValueError(f'Pier needs shoreline crossing and a walk: {pier}')
        props.append(pier); stats[kind]=stats.get(kind,0)+1
    return props,stats
