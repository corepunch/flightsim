"""Isolated QA: exact parking product then physical civil source union.

Read authoritative freshly cooked packets from two exact commits. Do not
author or modify city inputs, sample actors, move parking positions, or
weaken a previously established condition. Native direct parking witnesses
and the actual full player route run separately on the same union map.
"""
import base64, hashlib, json, math, sys, struct, zlib
from pathlib import Path
import numpy as np
import shapely as geo

ROOT=Path.cwd()
sys.path.insert(0,str(ROOT/'plugins/city/tools'))
from city.district import geometry
from city.traffic.resident_colors import _seeds

PACK=ROOT/'games/harbor-district/data/maps/smena'
PLAN=ROOT/'games/harbor-district/maps/Smena.json'
FLEET=ROOT/'games/harbor-district/data/vehicles/lineup/fleet.json'
# Real V7 output from hosted artifact17811242304, exact source
# 4a78803e813cfeed2491d25b4ad8e4e923ae03ec; parking adds only
# activity/layout. Preserve all physical ground, path and identity bytes.
V7={
 'routes.json':'50ca698310e285963fe2d88a4aea3bd24fa49f5786749017ba308ba4013aa309',
 'terrain.plan':'08b919dcfe93c5221ad2d0996188f7d788248cb79166cdaa44227c7b076aa6a1',
 'world.bin':'7f800bd741e7b7f4974a41d2c88fcaa0ece0d3d8f1b8e6c404d7de873ed72764',
 'traffic.bin':'7f8a3d9b1a5a4026ca3363b21843e43d6bf0b5095cce6445f1755f03815533a8',
 'buildings.bin':'93305662f4610da23f2de6a1a9cb4484ab47a067146dd672eb889fa5ab370678',
}
def digest(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()
def load(p):
    return json.loads(p.read_bytes())
def at(obj):
    return hashlib.sha256(json.dumps(obj,sort_keys=True,separators=(',',':'),ensure_ascii=False).encode()).hexdigest()
def body_at(point,forward,half):
    c=np.asarray(point);u=np.asarray(forward);v=np.array([-u[1],u[0]])
    return geo.Polygon([c+v*half[0]*i+u*half[1]*j for i,j in ((-1,-1),(1,-1),(1,1),(-1,1))])

def packing():
    activity=load(PACK/'activity.json');layout=load(PACK/'layout.json');routes=load(PACK/'routes.json')
    fitted=activity.get('fittedParking',[])
    rows=layout.get('fittedParking',[])
    assert len(fitted)==len(rows)>0 and [x['address'] for x in fitted]==[x['address'] for x in rows]
    assert len(set(x['address'] for x in rows))==len(rows)
    assert all(all(x[k]==w[k] for k in ('address','kind','model','pose','away')) for x,w in zip(fitted,rows))
    assert len(activity['parked'])==len(activity['parkedModels'])==999
    hashes={p.name:digest(p) for p in PACK.iterdir() if p.is_file() and p.name in (
        'routes.json','terrain.plan','world.bin','traffic.bin','activity.json','buildings.plan','buildings.bin',
        'landcover.png','radar.jpg','layout.json','elevated-rail.json','missions.json','shelter-posters.jpg')}
    return activity,layout,routes,fitted,rows,hashes
def receipt(hashes):
    required={'terrain.plan','world.bin','traffic.bin','routes.json','activity.json','buildings.plan','buildings.bin','landcover.png','radar.jpg','layout.json','elevated-rail.json'}
    assert required.issubset(hashes)
    return at(hashes)

def read_space_audit(path):
    audit=load(path)
    assert len(audit['spaces'])>0 and len(audit['drives'])>0
    return dict(spaces=audit['spaces'],drives=audit['drives'],fitted=audit['fitted'])
def snapshot(out,audit_path):
    activity,layout,routes,fitted,rows,hashes=packing()
    assert len(rows)==113, len(rows)
    audit=read_space_audit(audit_path)
    assert len(audit['spaces'])==3331 and len(audit['drives'])==91
    assert {q['address']:q for q in rows}=={q['address']:q for q in audit['fitted']}

    out.write_text(json.dumps(dict(files=hashes,mapReceipt=receipt(hashes),publicParking=list(zip(activity['parked'],activity['parkedModels'])),
        fitted=rows,homeStats=layout['homeParkingFit'],curbStats=layout['curbParkingFit'],
        spaces=audit['spaces'],drives=audit['drives'],
        layoutOther={k:v for k,v in layout.items() if k not in ('transportWayfinding','homeParkingFit','curbParkingFit','fittedParking')}),
        ensure_ascii=False,separators=(',',':')))
    print('Exact original parking parent',len(rows),'fitted addresses, 999 original curb IDs, actual files',hashes,flush=True)

def footprint_check(mask,row,model):
    x,z,yaw=row['pose'];f=np.array([math.sin(yaw),-math.cos(yaw)]);p=np.array([x,z]);half=np.asarray(model['halfSize'])
    body=body_at(p,f,half)
    result={'address':row['address'],'kind':row['kind'],'bodyMissingArea':float(body.intersection(mask).area)}
    if row['kind']=='home':
        assert row['access'][1]==row['pose'][:2]
        swept=geo.union_all([body,body_at(row['access'][-1],f,half)]).convex_hull
        door=geo.LineString(row['doorPath']).buffer(.38,cap_style='round')
        result.update(sweptMissingArea=float(swept.intersection(mask).area),doorMissingArea=float(door.intersection(mask).area))
    return result

def compare_landscape(old,new,old_layout,new_layout):
    """Only a physically demonstrated variation of *existing garden trees*
    can differ. The exact park inventory, gardens, soil, fixtures and their
    locations remain non-negotiable; do not waive the landscape category.
    """
    result=dict(layoutBefore=old_layout,layoutAfter=new_layout)
    a,b=old['stats'],new['stats']
    # Rejection counters are diagnostic attempts, not rendered landscape.
    result['changedStats']={k:[a.get(k),b.get(k)] for k in a.keys()|b.keys()
        if a.get(k)!=b.get(k) and k!='rejected'}
    result['changedLayoutFields']={k:[old_layout.get(k),new_layout.get(k)]
        for k in old_layout.keys()|new_layout.keys() if old_layout.get(k)!=new_layout.get(k)}
    for key in ('props','parks','wear'):
        result[key+'Exact']=old[key]==new[key]
    old_points={tuple(p) for p in old['trees']};new_points={tuple(p) for p in new['trees']}
    assert len(old_points)==len(old['trees']) and len(new_points)==len(new['trees'])
    lost=sorted(old_points-new_points);added=sorted(new_points-old_points)
    old_traits={tuple(p[:2]):p[2:] for p in old['traits']};new_traits={tuple(p[:2]):p[2:] for p in new['traits']}
    assert len(old_traits)==len(old['traits']) and len(new_traits)==len(new['traits'])
    assert set(old_traits)<=old_points and set(new_traits)<=new_points
    changed=sorted(p for p in old_traits.keys()|new_traits.keys() if old_traits.get(p)!=new_traits.get(p))
    # The exact real changed reserve, not an arbitrary map bounding-box or
    # special list of existing tree IDs. The source lot/road geometry remains
    # governed by the independently tested V7 packet checks.
    def shape(d,k):return geo.from_wkb(bytes.fromhex(d[k]))
    def delta(k):return geo.symmetric_difference(shape(old,k),shape(new,k),grid_size=.03125)
    reserve=delta('reserve');cut=delta('cut');road=delta('road');walk=delta('walk')
    physical=geo.union_all([reserve,cut],grid_size=.03125)
    result['physicalDelta']=dict(reserveArea=reserve.area,cutArea=cut.area,
        roadArea=road.area,walkArea=walk.area,physicalBounds=list(physical.bounds))
    # Existing source removes trees within 1.6m actual ground reserve;
    # earlier cut pass uses .45m, a strictly smaller clearance. Thus additions/
    # removals must fall within that exact changed physical region.
    def rec(p):return dict(point=p,reserveDistance=float(physical.distance(geo.Point(p))))
    result['lostTrees']=[rec(p) for p in lost];result['addedTrees']=[rec(p) for p in added]
    from city.landscape import TREE_RADIUS
    # Garden variation is deterministic per position. A changed clearance
    # can arise from its exact crown/reserve interaction, or another actual
    # tree added/removed in its preexisting trunk-spacing test. The native
    # model envelope and existing source formula determine the bound.
    result['traitChanges']=[]
    for p in changed:
        o=old_traits.get(p);n=new_traits.get(p);v=n if n is not None else o
        assert v is not None and 0<=int(v[2])<len(TREE_RADIUS)
        radius=float(TREE_RADIUS[int(v[2])]*v[1])
        q=geo.Point(p);distance=float(physical.distance(q))
        rd=float(road.distance(q));wd=float(walk.distance(q))
        near=[]
        from city.landscape import old_variant
        for x in lost+added:
            if x==p:continue
            if math.dist(x,p)<max(2.35,.67*(radius+TREE_RADIUS[old_variant(x)])):
                near.append(x)
        legal=distance<=max(radius,1.6)+.015 or (physical.distance(q)<=radius+.465 and rd<=radius+.465) or bool(near)
        result['traitChanges'].append(dict(point=p,before=o,after=n,radius=radius,
            physicalDistance=distance,roadDistance=rd,walkDistance=wd,changedNeighbor=near,locallyExplained=legal))
    result['countDeltaMatches']=(b['variedGardenTrees']-a['variedGardenTrees']==len(new_traits)-len(old_traits))
    # Explicit exact semantic subset: only the count of existing varied
    # garden trees; all park counts, fixture counts, materials and actual
    # landscape geometry remain exact. A future different change fails.
    result['pass']=(set(result['changedStats'])<= {'variedGardenTrees'} and
        set(result['changedLayoutFields'])<= {'variedGardenTrees'} and
        all(result[k+'Exact'] for k in ('props','parks','wear')) and
        all(x['reserveDistance']<=1.615 for x in result['lostTrees']+result['addedTrees']) and
        all(x['locallyExplained'] for x in result['traitChanges']) and result['countDeltaMatches'])
    return result

def compare(before_path,out,audit_path):
    before=load(before_path);activity,layout,routes,fitted,rows,hashes=packing()
    g=geometry(load(PLAN));mask=g.survey.transport.render_cut
    models={r['id']:r for r in load(FLEET)}
    audit=read_space_audit(audit_path)
    assert {q['address']:q for q in rows}=={q['address']:q for q in audit['fitted']}
    # Source legal curb slot geometry is checked independently of whether
    # a real car was selected there. Never relabel a newly invalid slot.
    def key(r):return tuple(r['pose'])+(r['model'],)
    old_spaces={key(r):r for r in before['spaces']};new_spaces={key(r):r for r in audit['spaces']}
    assert len(old_spaces)==len(before['spaces']) and len(new_spaces)==len(audit['spaces'])
    lost_slots=sorted(old_spaces.keys()-new_spaces.keys());new_slots=sorted(new_spaces.keys()-old_spaces.keys())
    changed_slots=[k for k in old_spaces.keys()&new_spaces.keys() if old_spaces[k]!=new_spaces[k]]
    unsafe_slots=[]
    for r in audit['spaces']:
        x,z,yaw=r['pose'];f=np.array([math.sin(yaw),-math.cos(yaw)])
        area=body_at((x,z),f,models[r['model']]['halfSize']).intersection(mask).area
        if area>.015:unsafe_slots.append(dict(pose=r['pose'],model=r['model'],street=r['street'],area=float(area)))
    changed_drives=before['drives']!=audit['drives']

    public=list(zip(activity['parked'],activity['parkedModels']))
    expected=[tuple(x) for x in before['publicParking']]
    assert public==expected,'Original 999 public parking positions/models/IDs changed'
    # Actual V7 raw packets bind 50,104 graph nodes, 98,648 edges, exact
    # stable logical IDs, original guide/route geometry, building solids.
    for name,value in V7.items():
        assert hashes[name]==value,(name,'real civil physical packet changed',hashes[name],value)
    for name in ('buildings.plan','buildings.bin','elevated-rail.json','missions.json','shelter-posters.jpg'):
        assert hashes.get(name)==before['files'].get(name),(name,'unrelated actual package')
    # Independent current full-depth graph parsing, never rely on a prior
    # source candidate's declared counts.
    raw=zlib.decompress(base64.b64decode(routes['pedestrians']['packed']),-15)
    magic,n,e,pl=struct.unpack_from('<4sIII',raw)
    assert magic==b'PWN1' and (n,e,pl)==(50104,98648,1647)
    assert len(raw)==16+8*n+13*e+5*pl
    logical,_,_=_seeds(routes['pedestrians'],g.survey.low)
    assert len(logical)==24875
    crossing=layout['transportWayfinding']['crossings']
    assert len(crossing)==1 and crossing[0]['walk']==3179 and crossing[0]['paintHalfWidth']==1.2
    assert crossing[0]['actualApproaches'][0]['flow']==25 and len(crossing[0]['curbRamps'])==2
    z=crossing[0]
    assert z['curbNodes']==[50090,50091] and z['connectedOldNodes']==[38429,38433]
    assert z['actualApproaches']==[{'flow':25,'speed':9.72,'brakingSight':23.995,
        'approach':[651.899,-877.439],'stopAt':1894.206,'stopPoint':[657.103,-897.564],
        'centerAt':1895.407,'exitAt':1896.607}]
    assert z['curbApproaches']==[[[658.0,-902.0],[657.27,-901.184]],[[658.0,-892.253],[658.612,-893.462],[659.224,-894.671]]]
    assert z['markingIndex']==6 and len(layout['transportWayfinding']['markings'][z['markingIndex']]['vertices'])==144

    old_by={r['address']:r for r in before['fitted']};new_by={r['address']:r for r in rows}
    changed=[i for i in old_by.keys()&new_by.keys() if old_by[i]!=new_by[i]]
    lost=sorted(old_by.keys()-new_by.keys());added=sorted(new_by.keys()-old_by.keys())
    # All public parked bodies and supplemental identities must sit on
    # actual rendered ground, not a projected road/foot path through a deck.
    overlap=[]
    for i,(pose,model) in enumerate(public):
        x,z,yaw=pose;f=np.array([math.sin(yaw),-math.cos(yaw)])
        area=body_at((x,z),f,models[model]['halfSize']).intersection(mask).area
        if area>.015:overlap.append(dict(publicID=i,area=float(area)))
    checks=[footprint_check(mask,r,models[r['model']]) for r in rows]
    bad=[r for r in checks if any(v>.015 for k,v in r.items() if k.endswith('Area'))]
    previous_bad=[footprint_check(mask,old_by[i],models[old_by[i]['model']]) for i in sorted(set(lost)|set(changed))]
    old_other=before['layoutOther'];new_other={k:v for k,v in layout.items() if k not in ('transportWayfinding','homeParkingFit','curbParkingFit','fittedParking')}
    different_layout=sorted(k for k in old_other.keys()|new_other.keys() if old_other.get(k)!=new_other.get(k))
    landscape=compare_landscape(load(before_path.parent/'smena-landscape-audit.json'),
        load(audit_path.parent/'smena-landscape-audit.json'),old_other['landscape'],new_other['landscape'])
    (out.parent/'paired-landscape-summary.json').write_text(json.dumps(landscape,indent=2))
    print('Actual landscape field and physical geometry delta:',json.dumps({k:v for k,v in landscape.items() if k not in ('layoutBefore','layoutAfter')}),flush=True)
    summary=dict(files=hashes,mapReceipt=receipt(hashes),originalParkingMapReceipt=before['mapReceipt'],originalCurb=999,supplementalBefore=len(old_by),supplementalAfter=len(new_by),
        exactSupplemental=sum(old_by[i]==new_by.get(i) for i in old_by),lostAddresses=lost,newAddresses=added,
        changedAddresses=changed,actualHiddenGroundArea=mask.area,unsafePublic=overlap,unsafeSupplemental=bad,
        priorChangedFootprints=previous_bad,unrelatedLayoutChanges=different_layout,
        legalSlotsBefore=len(old_spaces),legalSlotsAfter=len(new_spaces),exactLegalSlots=sum(v==new_spaces.get(k) for k,v in old_spaces.items()),
        lostLegalSlots=lost_slots,newLegalSlots=new_slots,changedLegalSlots=changed_slots,unsafeLegalSlots=unsafe_slots,
        drivewaysBefore=len(before['drives']),drivewaysAfter=len(audit['drives']),changedDriveways=changed_drives,

        logicalResidents=len(logical),nodes=n,edges=e,places=pl,homeStats=layout['homeParkingFit'],curbStats=layout['curbParkingFit'])
    out.write_text(json.dumps(summary,indent=2));print(json.dumps(summary,indent=2),flush=True)
    assert not overlap and not bad,'Actual hidden ground under a parking body, driveway sweep or foot access'
    assert not unsafe_slots,'A nominal legal curb slot is not on actual rendered ground'
    assert not lost_slots and not new_slots and not changed_slots,'Underlying legal public curb space inventory changed; inspect exact actual geometry'
    assert not changed_drives,'Actual prior home driveway survey changed'

    assert set(different_layout)<= {'landscape'},'Unexpected unrelated actual layout changed'
    assert landscape['pass'],'Actual landscape variation is outside proven existing garden-tree reserve effect'
    # No unexplained identity/pose churn. If an old optional fit truly no
    # longer physically fits due to the two real curve edits, leave this
    # gate red and review the exact address/geometry before accepting it.
    assert not lost and not added and not changed,'Supplemental parking identity/physical paths changed; inspect exact reasons'
    print('PASS: exact V7 physical packets and all actual parking parent rows, no hidden-ground overlap or identity churn.',flush=True)

if __name__=='__main__':
    if len(sys.argv)==4 and sys.argv[1]=='snapshot':snapshot(Path(sys.argv[2]),Path(sys.argv[3]))
    elif len(sys.argv)==5 and sys.argv[1]=='compare':compare(Path(sys.argv[2]),Path(sys.argv[3]),Path(sys.argv[4]))
    else:raise SystemExit('snapshot OUT PARKING_AUDIT or compare BEFORE OUT PARKING_AUDIT')
