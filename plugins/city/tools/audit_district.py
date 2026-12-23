#!/usr/bin/env python3
"""Audit production city geometry into JSON/GeoJSON for agents and designers."""
import argparse
from collections import Counter
import json
from pathlib import Path
import struct
import numpy as np
import shapely as geo
from city.district import geometry, building_compiler
from city.buildings.garages import Bay
from city.buildings.facades import DistrictBuildings
from city.terrain.mesh import WALK, parts, ramp_rise


class AuditCompiler(DistrictBuildings):
    """Observe the actual serialized entrance records, not just survey tags."""
    def __init__(self,*args,**kwargs):
        super().__init__(*args,**kwargs)
        self.records=[]

    def build_lot(self,poly,h,minimum,bottom,top,walls,tags,seed,**kw):
        self.current=dict(center=list(poly.centroid.coords[0]),use=tags.get('building'),
                          requestedFloors=int(tags.get('building:levels',0)),roof=tags.get('roof:shape','flat'),
                          roofTriangles=len(tags.get('roof_mesh',())),doors=[],secondary=[])
        self.records.append(self.current)
        super().build_lot(poly,h,minimum,bottom,top,walls,tags,seed,**kw)

    def entrance(self,p,tags):
        data=super().entrance(p,tags)
        self.record(p,data)
        return data

    def solid_entrance(self,p,kind):
        data=super().solid_entrance(p,kind)
        self.record(p,data)
        return data

    def record(self,p,data):
        lintel=struct.unpack_from('<f',data,8)[0]
        count=struct.unpack_from('<H',data,18)[0]
        for i in range(count):
            left,right,sill,kind,*_=struct.unpack_from('<fffBBBB',data,20+16*i)
            center=(left+right)/2
            self.current['doors'].append(dict(point=p.point(center,0).tolist(),
                approach=p.point(center,-.18).tolist(),width=right-left,height=lintel-sill,
                sill=sill,layout=kind,storeys=p.floors))

    def side_windows(self,p,t,a,b,width):
        yes=super().side_windows(p,t,a,b,width)
        self.current['secondary'].append(dict(start=a.tolist(),end=b.tolist(),width=width,
                                               street=self.faces_open_street(a,b),windows=bool(yes)))
        return yes


def audit(plan):
    g=geometry(plan)
    s=g.survey
    g.patches.extend((bay.footprint(.18),WALK) for bay in g.bays)
    c=building_compiler(g,AuditCompiler)
    for i,row in enumerate(g.volumes): c.register(i,*row)
    c.overhead=geo.STRtree([])
    for i,row in enumerate(g.volumes): c.build(i,*row)
    # The walking surface must not merely brush the address at an isolated
    # point. The entrance must be on a connected component touching a street.
    walkway=geo.union_all([g.walk]).buffer(.015).buffer(-.014)
    connected=geo.union_all([p for p in parts(walkway) if p.dwithin(g.road,.05)])
    door_rows=[door for row in c.records for door in row['doors']]
    for d in door_rows:
        p=geo.Point(d['approach'])
        d['walkGap']=float(p.distance(g.walk))
        d['connected']=bool(connected.dwithin(p,.08))
    positive=[(row['center'],row['use']) for row in c.records if not row['doors']]
    garages=[]
    for b in g.bays:
        crossing=b.approach(g.road)
        ramps=[r for r in g.ramps if r[-1]>=Bay.width/2 and geo.Point(r[:2]).dwithin(crossing,.25)]
        garages.append(dict(**b.layout(),rampCount=len(ramps),curbRise=min([ramp_rise(np.array(r[:2]),r) for r in ramps],default=1)))
    crossings=Counter(t.get('crossing') for _,_,t in s.ways if t.get('footway')=='crossing')
    features=[]
    def feature(shape,kind,**props):
        if not shape.is_empty:
            features.append(dict(type='Feature',geometry=geo.geometry.mapping(shape),properties=dict(kind=kind,**props)))
    feature(g.road,'road'); feature(g.walk,'walk'); feature(g.grass,'grass'); feature(s.park_plazas,'park_plaza')
    for a,b in zip(s.footprints.geometries,s.tags): feature(a,'building',use=b['building'],floors=int(b['building:levels']))
    for p in s.corner_plazas: feature(p,'corner_plaza')
    feature(s.terminal_walks,'terminal_walk')
    for p in s.entrance_paths: feature(p,'entry_path')
    for d in door_rows: feature(geo.Point(d['point']),'entry',width=d['width'],connected=d['connected'])
    for b in g.bays: feature(b.footprint(), 'garage'); feature(b.approach(g.road),'garage_approach')
    for _,line,t in s.ways:
        if t.get('footway')=='crossing': feature(line,'crossing',control=t.get('crossing'))
    for xy in g.trees: feature(geo.Point(xy),'tree')
    for p,t in s.uses:
        if t.get('amenity') in ('bench','waste_basket'): feature(p,t['amenity'])
    report=dict(summary=dict(addresses=len(s.footprints.geometries),compiledLots=len(c.records),
        entrances=len(door_rows),doorWidths=dict(Counter(str(round(d['width'],2)) for d in door_rows)),
        doorLayouts=dict(Counter(d['layout'] for d in door_rows)),
        floorMismatches=sum(b['requestedFloors']!=d['storeys'] for b in c.records for d in b['doors']),missingEntrances=len(positive),unconnectedEntrances=sum(not d['connected'] for d in door_rows),
        offWalkEntrances=sum(d['walkGap']>.25 for d in door_rows),undersizedEntrances=sum(d['width']<.8 or d['height']<1.98 for d in door_rows),
        entranceLinks=len(s.entrance_paths),cornerTreatments=dict(Counter(s.corner_treatments)),
        garages=len(garages),garageWithoutRamp=sum(not b['rampCount'] for b in garages),crossings=dict(crossings),
        parks=len(plan.get('parks',[])),parkPlazas=len(list(parts(s.park_plazas))),
        terminalWalks=len(list(parts(s.terminal_walks))),
        pitchedRoofs=sum(r['roofTriangles']>0 for r in c.records),requestedPitchedRoofs=sum(r['roof']!='flat' for r in c.records),
        publicBlankWalls=sum(w['street'] and not w['windows'] for r in c.records for w in r['secondary']),
        lawnUnderBuildings=round(sum(g.grass.intersection(p).area for p in s.footprints.geometries),5)),
        compiler=dict(c.counts),missing=positive,garages=garages,buildings=c.records)
    return report,dict(type='FeatureCollection',features=features)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('plan',type=Path); parser.add_argument('output',type=Path)
    args=parser.parse_args(); args.output.mkdir(parents=True,exist_ok=True)
    report,features=audit(json.loads(args.plan.read_text()))
    (args.output/'audit.json').write_text(json.dumps(report,indent=2,default=lambda v:v.item())+'\n')
    (args.output/'layout.geojson').write_text(json.dumps(features,separators=(',',':'),default=lambda v:v.item())+'\n')
    print(json.dumps(report['summary'],indent=2,default=lambda v:v.item()))
