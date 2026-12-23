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
                          district=tags.get('district','Original core'),requestedFloors=int(tags.get('building:levels',0)),roof=tags.get('roof:shape','flat'),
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
    driveway_rows=[]
    for pad in getattr(s,'private_driveways',[]):
        ramps=[r for r in g.ramps if r[-1]>=1.6 and geo.Point(r[:2]).dwithin(pad,.25)]
        driveway_rows.append(dict(center=list(pad.centroid.coords[0]),rampCount=len(ramps)))
    crossings=Counter(t.get('crossing') for _,_,t in s.ways if t.get('footway')=='crossing')
    features=[]
    def feature(shape,kind,**props):
        if not shape.is_empty:
            features.append(dict(type='Feature',geometry=geo.geometry.mapping(shape),properties=dict(kind=kind,**props)))
    feature(g.road,'road'); feature(g.walk,'walk'); feature(g.grass,'grass'); feature(s.park_plazas,'park_plaza')
    for a,b in zip(s.footprints.geometries,s.tags): feature(a,'building',use=b['building'],district=b.get('district','Original core'),floors=int(b['building:levels']))
    for p,k in s.cover:
        if k!='grass': feature(p,k)
    for name,zone in plan.get('autoDistricts',{}).items(): feature(geo.box(*zone['bounds']),'neighborhood',name=name)
    for p,t in [(g,t) for g,t in g.lines]: feature(p,'street_axis',name=t.get('name'),lanes=t.get('lanes'))
    for p in s.corner_plazas: feature(p,'corner_plaza')
    feature(s.terminal_walks,'terminal_walk')
    for p in s.entrance_paths: feature(p,'entry_path')
    for p in getattr(s,'private_driveways',[]): feature(p,'private_driveway')
    for item in getattr(s,'waterfront_props',[]): feature(geo.Point(item['point']),'waterfront_prop',model=item['kind'])
    if getattr(s,'decorations',[]):
        from city.decorations import catalog,prop_outline
        records=catalog()
        for item in s.decorations:
            feature(prop_outline(item,records),'decoration',model=item.get('model',item['kind']),domain=item.get('domain','unknown'),district=item.get('district','unknown'),yaw=item['yaw'])
    for d in door_rows: feature(geo.Point(d['point']),'entry',width=d['width'],connected=d['connected'])
    for b in g.bays: feature(b.footprint(), 'garage'); feature(b.approach(g.road),'garage_approach')
    for _,line,t in s.ways:
        if t.get('footway')=='crossing': feature(line,'crossing',control=t.get('crossing'))
    for xy in g.trees: feature(geo.Point(xy),'tree')
    for p,t in s.uses:
        if t.get('amenity') in ('bench','waste_basket'): feature(p,t['amenity'])
    report=dict(summary=dict(sizeMeters=s.size_m,squareKm=s.size_m**2/1e6,streetNames=len(plan['roads']),roadComponents=len(list(parts(g.road))),roadArea=round(g.road.area),sidewalkArea=round(g.walk.area),
        culdesacs=sum(bool(r.get('culdesac')) for r in plan['roads']),districts=dict(Counter(t.get('district','Original core') for t in s.tags)),uses=dict(Counter(t['building'] for t in s.tags)),
        surfaceArea={k:round(sum(p.area for p,t in s.cover if t==k)) for k in set(k for _,k in s.cover)},addresses=len(s.footprints.geometries),compiledLots=len(c.records),
        entrances=len(door_rows),doorWidths=dict(Counter(str(round(d['width'],2)) for d in door_rows)),
        doorLayouts=dict(Counter(d['layout'] for d in door_rows)),
        floorMismatches=sum(b['requestedFloors']!=d['storeys'] for b in c.records for d in b['doors']),missingEntrances=len(positive),unconnectedEntrances=sum(not d['connected'] for d in door_rows),
        offWalkEntrances=sum(d['walkGap']>.25 for d in door_rows),undersizedEntrances=sum(d['width']<.8 or d['height']<1.98 for d in door_rows),
        entranceLinks=len(s.entrance_paths),cornerTreatments=dict(Counter(s.corner_treatments)),
        privateDriveways=len(driveway_rows),privateDrivewaysWithoutRamp=sum(not p['rampCount'] for p in driveway_rows),waterfrontProps=getattr(s,'waterfront_stats',{}),decorations=getattr(s,'decoration_stats',{}),garages=len(garages),garageWithoutRamp=sum(not b['rampCount'] for b in garages),crossings=dict(crossings),
        parks=len(plan.get('parks',[])),parkPlazas=len(list(parts(s.park_plazas))),
        terminalWalks=len(list(parts(s.terminal_walks))),
        pitchedRoofs=sum(r['roofTriangles']>0 for r in c.records),requestedPitchedRoofs=sum(r['roof']!='flat' for r in c.records),
        publicBlankWalls=sum(w['street'] and not w['windows'] for r in c.records for w in r['secondary']),
        lawnUnderBuildings=round(sum(g.grass.intersection(p).area for p in s.footprints.geometries),5)),
        compiler=dict(c.counts),infill=getattr(s,'infill_stats',{}),missing=positive,garages=garages,privateDriveways=driveway_rows,buildings=c.records)
    return report,dict(type='FeatureCollection',features=features)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('plan',type=Path); parser.add_argument('output',type=Path)
    args=parser.parse_args(); args.output.mkdir(parents=True,exist_ok=True)
    report,features=audit(json.loads(args.plan.read_text()))
    (args.output/'audit.json').write_text(json.dumps(report,indent=2,default=lambda v:v.item())+'\n')
    (args.output/'layout.geojson').write_text(json.dumps(features,separators=(',',':'),default=lambda v:v.item())+'\n')
    print(json.dumps(report['summary'],indent=2,default=lambda v:v.item()))
