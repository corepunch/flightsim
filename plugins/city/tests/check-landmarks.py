#!/usr/bin/env python3
"""Physical landmark integration proof on the real compiled city packets.

Optional exact pre-landmark packet directory verifies all prior collision
records, road rules, navigation, active parking and original traffic lanes.
"""
import argparse
from collections import Counter
import json
from pathlib import Path
import struct
import shapely as geo

ROOT=Path(__file__).resolve().parents[3]
DEFAULT=ROOT/'games/harbor-district/data/maps/smena'


def solids(path):
    data=path.read_bytes(); magic,n=struct.unpack_from('<4sI',data)
    assert magic==b'BLD2';off=8;rows=[]
    for _ in range(n):
        start=off;bottom,top,loops=struct.unpack_from('<ffH',data,off);off+=10;rings=[]
        for _ in range(loops):
            count,=struct.unpack_from('<H',data,off);off+=2
            rings.append(list(struct.iter_unpack('<ff',data[off:off+count*8])));off+=count*8
        poly=geo.Polygon(rings[0],rings[1:]);assert poly.is_valid and top>bottom
        rows.append((poly,bottom,top,data[start:off]))
    assert off==len(data)
    return rows


def check(root,baseline=None):
    plan=json.loads((ROOT/'games/harbor-district/maps/Smena.json').read_text())
    layout=json.loads((root/'layout.json').read_text()); rows=solids(root/'buildings.bin')
    expected={s['id']:s for s in plan['landmarks']};records={s['id']:s for s in layout['landmarks']}
    assert expected.keys()==records.keys()
    assert len(records)==20
    for id,rec in records.items():
        source=expected[id];assert len(rec['parts'])==len(source['parts'])
        known={'base':rec['baseRoof']}
        assert rec.get('styleBase',True)==source.get('styleBase',True)
        for row,part in zip(source['parts'],rec['parts']):
            assert row['id']==part['id'] and abs(known[row['on']]-part['bottom'])<.001
            if not source.get('styleBase',True):assert part['style']==row.get('style',source['style'])
            shape=geo.box(*row['box']) if 'box' in row else geo.Polygon(row['outline'])
            matches=[p for p,lo,hi,_ in rows if p.equals(shape) and abs(lo-part['bottom'])<.001 and abs(hi-part['top'])<.001]
            assert len(matches)==1,(id,row['id'],matches)
            known[row['id']]=part['top']
        assert abs(rec['crest']-max(known.values()))<.001
        assert ('publicInterior' in rec) == ('publicInterior' in source), 'Undeclared or missing public interior'
        if 'publicInterior' in source:
            portal=rec['publicInterior'];assert portal['id']==source['publicInterior']['id']
            base=geo.box(*rec['base']);door=geo.Point(portal['door']);stance=geo.Point(portal['stance'])
            assert base.boundary.distance(door)<.001 and abs(door.distance(stance)-.95)<.001
            projected=geo.Polygon(portal['footprint']);assert projected.is_valid and base.covers(projected)
            interior=source['publicInterior'];half=interior['width']*.5
            local=geo.box(-half,0,half,interior['depth'])
            for wing in interior.get('wings',[]):local=local.union(geo.box(*wing))
            assert abs(projected.area-local.area)<.01
            if 'ground' in source:assert geo.Polygon(source['ground']['outline']).buffer(.001).covers(projected)
            assert all(not p.intersects(stance.buffer(.4)) for p,lo,hi,_ in rows if lo<rec['baseRoof'])
            for garage in layout['garages']:
                x,z=garage['center'];ix,iz=garage['inward'];half=garage['width']*.5+.4
                a=(x-ix*.55,z-iz*.55);b=(x+ix*(garage['depth']+.4),z+iz*(garage['depth']+.4))
                side=(-iz*half,ix*half)
                bay=geo.Polygon([(a[0]-side[0],a[1]-side[1]),(a[0]+side[0],a[1]+side[1]),(b[0]+side[0],b[1]+side[1]),(b[0]-side[0],b[1]-side[1])])
                assert not bay.intersects(projected)
            print(f'PASS: {id} surveyed doorway and occupied public interior do not intersect garages')
    assert records['fortune-crown']['crest']>119 and records['grand-meridian']['crest']>38 and records['st-elian']['crest']>46
    civic=records['st-elian']['square'];assert civic['area']==342 and civic['door']==[356.5,59]
    assert geo.box(*civic['bounds']).covers(geo.Point(*civic['door']))
    if baseline:
        previous=solids(baseline/'buildings.bin');old=Counter(r[-1] for r in previous);new=Counter(r[-1] for r in rows)
        assert not old-new, 'Original physical building/garage records changed'
        novel=new-old
        old_layout=json.loads((baseline/'layout.json').read_text());previous_ids={r['id']for r in old_layout.get('landmarks',[])}
        assert previous_ids<=expected.keys()
        new_specs=[s for s in plan['landmarks']if s['id']not in previous_ids]
        count=sum(len(s['parts'])+int('ground'in s)for s in new_specs)
        # A crown extension may add supported parts above an existing lot.
        # Compare every original part, in order, and all metadata except the
        # derived crest, which is independently checked against the new tops.
        for old_rec in old_layout.get('landmarks',[]):
            current=records[old_rec['id']]
            original=len(old_rec['parts'])
            assert current['parts'][:original]==old_rec['parts']
            count+=len(current['parts'])-original
        assert sum(novel.values())==count,'Unexpected occupied volume outside exact new supported landmark parts'
        for old_rec in old_layout.get('landmarks',[]):
            key=old_rec['id'];current=records[key]
            # Older exteriors did not advertise a portal. Compare every original
            # field exactly, including any portal that the baseline already had.
            if 'publicInterior' not in old_rec and 'publicInterior' in expected[key]:
                current={k:v for k,v in current.items() if k!='publicInterior'}
            if len(current['parts'])>len(old_rec['parts']):
                assert current['crest']>=old_rec['crest']
                current=dict(current,parts=old_rec['parts'],crest=old_rec['crest'])
            assert current==old_rec, 'Changed existing landmark architecture'
        old_tree=geo.STRtree([p[0] for p in previous])
        for shape,lo,hi,record in rows:
            if record not in novel:continue
            for i in old_tree.query(shape,predicate='intersects'):
                other,bottom,top,_=previous[i]
                assert min(hi,top)-max(lo,bottom)<.001 or shape.intersection(other).area<.001, 'New occupied part intersects original collision'
        assert (root/'traffic.bin').read_bytes()==(baseline/'traffic.bin').read_bytes()
        assert (root/'elevated-rail.json').read_bytes()==(baseline/'elevated-rail.json').read_bytes()
        old_routes=json.loads((baseline/'routes.json').read_text());new_routes=json.loads((root/'routes.json').read_text())
        assert old_routes['navigation']==new_routes['navigation']
        assert old_routes['vehicleTrips']==new_routes['vehicleTrips']
        assert old_routes['signals']==new_routes['signals']
        assert old_routes['busServices']==new_routes['busServices']
        def lanes(rs):return [{k:v for k,v in row.items() if k!='spawns'} for row in rs['flows']]
        assert lanes(old_routes)==lanes(new_routes), 'Original physical traffic itineraries changed'
        old_activity=json.loads((baseline/'activity.json').read_text());new_activity=json.loads((root/'activity.json').read_text())
        assert old_activity==new_activity, 'Original parking identities, poses or schedules changed'
        assert len(old_routes['walks'])==len(new_routes['walks'])
        assert max(geo.LineString(a).hausdorff_distance(geo.LineString(b)) for a,b in zip(old_routes['walks'],new_routes['walks']))<.01
        old_rooms=old_routes['pedestrians']['groundApproachRooms']['rows'];new_rooms=new_routes['pedestrians']['groundApproachRooms']['rows']
        assert [r[:3] for r in old_rooms]==[r[:3] for r in new_rooms], 'Changed a physically certified dry-side crossing anchor'
        assert sum(len(r[3]) for r in old_rooms)==sum(len(r[3]) for r in new_rooms), 'Lost a physically certified recovery room'
        print(f'PASS: all {len(previous)} old physical building solids, original parking identities, navigation and traffic itineraries preserved')
    # These crowns must be distinct from the ordinary street skyline, not
    # merely valid additions hidden behind their own city's roofs.
    for key,minimum in {'civic-offices':55,'palace-theatre-house':29,'fortune-exchange':56,
                        'twin-skyline':93,'ocean-needle':102,'ocean-terrace':56,'azure-palace':60}.items():
        assert records[key]['crest']>minimum, (key,records[key]['crest'])
    assert records['grain-elevators']['crest']>33 and records['dock-signal-tower']['crest']>29
    assert all(r['crest']>r['baseRoof'] for r in records.values())
    power=records['south-port-powerhouse']
    assert [part['id'] for part in power['parts']][-2:]==['brick-boiler-stack','brick-stack-cap']
    assert power['parts'][-1]['bottom']==power['parts'][-2]['top']
    terrace=records['ocean-terrace']
    gallery, stairs, lantern=terrace['parts']
    assert [part['id'] for part in terrace['parts']]==['roof-gallery','eastern-stair-tower','ridge-lantern']
    assert lantern['bottom']==gallery['top'] and abs(lantern['top']-stairs['top']-4.35)<.001
    raised_count=sum(len(r['parts']) for r in records.values())
    assert raised_count==58
    print(f'PASS: 20 original architectural landmarks, {raised_count} exact supported raised collision volumes; original three crests preserved')

if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--map',type=Path,default=DEFAULT);ap.add_argument('--baseline',type=Path)
    args=ap.parse_args();check(args.map,args.baseline)
