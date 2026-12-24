"""QA-only exact before/after street, homes, graph and route identity receipt."""
import argparse,base64,collections,hashlib,json,math,struct,sys,zlib,runpy
from pathlib import Path
import numpy as np
import shapely as geo
ROOT=Path.cwd()
sys.path.insert(0,str(ROOT/'plugins/city/tools'))
from city.district import geometry
from city.traffic.resident_colors import _seeds

from city.traffic.transport import Surfaces,resample
from city.streets.network import rectangle

RAMPS=('East Local Exit','East Local Entrance')
def ramp_snapshot(g,plan,actual,root):
    t=g.survey.transport
    r=json.loads((actual/'routes.json').read_bytes())
    fleet=json.loads((root/'games/harbor-district/data/vehicles/lineup/fleet.json').read_bytes())
    half=np.max(np.asarray([x['halfSize'] for x in fleet]),axis=0)+[.055,.035]
    head=next(x for x in plan['roads'] if x['name']=='Overlook 5')
    center=geo.Point(head['points'][-1]);radius=head['culdesac']
    asphalt=center.buffer(radius,quad_segs=12)
    outer=center.buffer(radius+min(plan['profiles'][head['profile']]['sidewalks']),quad_segs=12)
    marks=lambda value:geo.to_wkb(geo.normalize(value),hex=True)
    ramps={}
    for name in RAMPS:
        spans=[s for s in t.spans if s.owner==name]
        quads=[p for sp in spans for p in sp.quads()]
        # Exclude no physical deck span: exact rendered triangles/quad cover.
        footprint=geo.union_all(quads)
        grade=max(float(np.max(abs(np.diff(sp.samples[:,2]))/np.linalg.norm(np.diff(sp.samples[:,:2],axis=0),axis=1))) for sp in spans)
        ramps[name]=dict(footprint=marks(footprint),grade=grade,asphaltOverlap=footprint.intersection(asphalt).area,
          outerOverlap=footprint.intersection(outer).area,asphaltClearance=footprint.distance(asphalt),outerClearance=footprint.distance(outer),
          quads=len(quads),valid=bool(footprint.is_valid),stationCount=sum(len(sp.samples) for sp in spans))
    a,b=[geo.from_wkb(bytes.fromhex(ramps[name]['footprint'])) for name in RAMPS]
    # Dense independent replay of actual final portal-to-portal lane export
    # within the changed neighborhood. The production compiler already fits
    # every full trip, preserving its original wider collision checks.
    surface=Surfaces(t,g.road,[p for p,_,k in g.volumes if k<2])
    zone=geo.box(590,-955,710,-875)
    paths=[]
    for i,flow in enumerate(r['flows']):
        if not any(n in flow.get('name','') for n in RAMPS):continue
        samples=np.column_stack([np.asarray(flow['points']),np.asarray(flow['heights'])])
        dense=resample(samples,.25)
        d=np.r_[0,np.cumsum(np.linalg.norm(np.diff(dense[:,:2],axis=0),axis=1))]
        # Actual route is sampled at 3m. Use central physical one-metre
        # heading chord rather than invent an instantaneous turn at a vertex.
        tangent=np.column_stack([np.interp(np.minimum(d[-1],d+.75),d,dense[:,j])-np.interp(np.maximum(0,d-.75),d,dense[:,j]) for j in (0,1)])
        tangent/=np.linalg.norm(tangent,axis=1)[:,None]
        valid=geo.intersects(geo.points(dense[:,:2]),zone)
        prev=None;bad=[];worst=0.;coverage_clips=0;segments=0;grade=0.
        for j in np.flatnonzero(valid):
            p=dense[j,:2];h=dense[j,2];u=tangent[j]
            level=surface.level(p,h)
            if level is None:
                bad.append(dict(station=int(j),point=p.tolist(),reason='no physical level'));prev=None;continue
            hull=rectangle(p,u,half)
            if prev is not None and j==prev[0]+1:
                hull=geo.union_all([prev[1],hull]).convex_hull
                grade=max(grade,abs(level-prev[2])/max(.001,d[j]-d[j-1]))
                segments+=1
            prev=(j,rectangle(p,u,half),level)
            parts=[surface.quads[k] for k in surface.index.query(hull,predicate='intersects') if abs(surface.deck_height(k,p)-level)<.85]
            if abs(float(g.city.elevation(p))-level)<.55:parts.append(surface.ground.intersection(hull.buffer(.25)))
            missing=hull.difference(geo.union_all(parts).buffer(.015)).area if parts else hull.area
            worst=max(worst,float(missing));coverage_clips+=int(missing>.002)
            if missing>.01 and len(bad)<15:bad.append(dict(station=int(j),point=p.tolist(),missingArea=round(float(missing),4)))
        paths.append(dict(id=i,name=flow['name'],probes=int(valid.sum()),continuousSweptSegments=segments,
          maxMissingArea=worst,coverageClips=coverage_clips,maxLocalInterpolatedGrade=grade,examples=bad,
          speedZones=flow.get('speedZones'),yieldZones=flow.get('yieldZones')))
    return dict(ramps=ramps,mutualClearance=float(a.distance(b)),mutualOverlap=float(a.intersection(b).area),
      headAsphalt=marks(asphalt),headOuter=marks(outer),bodyHalfSize=half.tolist(),localActualLaneSweeps=paths,
      wayfinding=g.survey.transport_wayfinding,compiledWayfinding=json.loads((actual/'layout.json').read_bytes())['transportWayfinding'])

def json_scalar(o):
    if isinstance(o,np.generic):return o.item()
    raise TypeError(type(o).__name__)

def snap(root,out):
    path=root/'games/harbor-district/maps/Smena.json';plan=json.loads(path.read_text())
    g=geometry(plan);actual=root/'games/harbor-district/data/maps/smena'
    marks=lambda value:geo.to_wkb(geo.normalize(value),hex=True)
    data=dict(
        planSha=hashlib.sha256(path.read_bytes()).hexdigest(),
        volumes=[dict(id=i,polygon=marks(p),bounds=list(p.bounds),height=float(h),kind=int(b)) for i,(p,h,b) in enumerate(g.volumes)],
        entrances=[dict(id=i,shape=marks(p),bounds=list(p.bounds)) for i,p in enumerate(g.survey.entrance_paths)],
        privateDriveways=[dict(id=i,shape=marks(p),bounds=list(p.bounds)) for i,p in enumerate(g.survey.private_driveways)],
        actualTransportFooting=marks(g.survey.transport.render_cut),
        localStreet=next(x for x in plan['roads'] if x['name']=='Overlook 5'),
        rampGeometry=ramp_snapshot(g,plan,actual,root),
        trueAddressPaths=[dict(id=i,location=list(x.point.coords[0]),centerline=marks(x.centerline),shape=marks(x.path)) for i,x in enumerate(g.survey.addresses)],
        low=list(g.survey.low),
    )
    out.write_text(json.dumps(data,separators=(',',':'),default=json_scalar))
def read_graph(r):
    p=r['pedestrians'];raw=zlib.decompress(base64.b64decode(p['packed']),-15)
    magic,n,e,pl=struct.unpack_from('<4sIII',raw);assert magic==b'PWN1'
    xy=np.array(list(struct.iter_unpack('<ff',raw[16:16+8*n])))
    edges=np.array(list(struct.iter_unpack('<IIiB',raw[16+8*n:16+8*n+13*e])),dtype=np.int64)
    places=np.array(list(struct.iter_unpack('<IB',raw[16+8*n+13*e:])),dtype=np.int64)
    return xy,edges,places
def inside(point,area):return area.intersects(geo.Point(*point[:2]))
def path_region(row,area):return geo.LineString(row['points'] if isinstance(row,dict) else row).intersects(area)
def report_pair(old,new,oldg,newg,out):
    m0=old/'games/harbor-district/data/maps/smena';m1=new/'games/harbor-district/data/maps/smena'
    r0=json.loads((m0/'routes.json').read_bytes());r1=json.loads((m1/'routes.json').read_bytes())
    a0=json.loads((m0/'activity.json').read_bytes());a1=json.loads((m1/'activity.json').read_bytes())
    # Only genuine changed source street extent plus actual transport
    # footprint from the existing geometry; no camera/actor-specific filter.
    assert oldg['localStreet']==newg['localStreet'],'Original turning head and full street source must remain unchanged'
    decode=lambda s:geo.from_wkb(bytes.fromhex(s))
    civil=geo.union_all([decode(oldg['rampGeometry']['ramps'][n]['footprint']).symmetric_difference(decode(newg['rampGeometry']['ramps'][n]['footprint'])) for n in RAMPS]).buffer(5.0)
    mask=decode(newg['actualTransportFooting'])
    foot=geo.union_all([civil,mask.buffer(.65)])
    def rows(oldrows,newrows,area,path):
        same=sum(i<len(newrows) and x==newrows[i] for i,x in enumerate(oldrows))
        changed=[i for i,x in enumerate(oldrows) if not path_region(path(x),area) and (i>=len(newrows) or x!=newrows[i])]
        # Distinguish renumbered rows from genuinely different trajectories.
        hashes={hashlib.sha256(json.dumps(x,sort_keys=True,separators=(',',':')).encode()).hexdigest():i for i,x in enumerate(newrows)}
        mapped={i:hashes.get(hashlib.sha256(json.dumps(oldrows[i],sort_keys=True,separators=(',',':')).encode()).hexdigest()) for i in changed}
        return dict(before=len(oldrows),after=len(newrows),exactAtSameId=same,unrelatedChangedCount=len(changed),unrelatedRemappedExamples=list(mapped.items())[:30])
    summary=dict(civilBounds=list(civil.bounds),
      realRampAlignment=dict(before=oldg['rampGeometry'],after=newg['rampGeometry'],
        exactWayfinding=oldg['rampGeometry']['wayfinding']==newg['rampGeometry']['wayfinding'],
        exactPriorNativeBoards=oldg['rampGeometry']['compiledWayfinding']['boards']==newg['rampGeometry']['compiledWayfinding']['boards'],
        exactPriorNativePaintPrefix=oldg['rampGeometry']['compiledWayfinding']['markings']==newg['rampGeometry']['compiledWayfinding']['markings'][:len(oldg['rampGeometry']['compiledWayfinding']['markings'])]),
      exactTrueAddressRowsAtSameId=sum(i<len(newg['trueAddressPaths']) and row==newg['trueAddressPaths'][i] for i,row in enumerate(oldg['trueAddressPaths'])),
      trueAddressCount=[len(oldg['trueAddressPaths']),len(newg['trueAddressPaths'])],

      flows=rows(r0['flows'],r1['flows'],civil,lambda x:x),
      journeys=rows(r0['vehicleTrips']['journeys'],r1['vehicleTrips']['journeys'],civil,lambda x:x),
      busServices=rows(r0['busServices'],r1['busServices'],civil,lambda x:x),
      patrols=rows(r0['walks'],r1['walks'],foot,lambda x:x))
    for k in ('volumes','entrances','privateDriveways'):
        aa=oldg[k];bb=newg[k];shape='polygon' if k=='volumes' else 'shape'
        hashed={x[shape]:x['id'] for x in bb}
        outside=[x for x in aa if not geo.box(*x['bounds']).intersects(civil)]
        lost=[x for x in outside if x[shape] not in hashed]
        sameId=sum(x[shape] in hashed and hashed[x[shape]]==x['id'] for x in outside)
        summary[k]=dict(before=len(aa),after=len(bb),unrelatedBefore=len(outside),unrelatedGeometryIdentical=len(outside)-len(lost),unrelatedSameId=sameId,unrelatedLostExamples=[x['bounds'] for x in lost[:20]])
    for k in ('volumes','entrances','privateDriveways'):
        aa,bb=oldg[k],newg[k];key='polygon' if k=='volumes' else 'shape'
        hashed={x[key]:x for x in bb}
        summary[k]['allExactAtSameId']=sum(i<len(bb) and row==bb[i] for i,row in enumerate(aa))
        summary[k]['allMissingShapes']=[dict(id=x['id'],bounds=x['bounds'],newRoadOverlap=round(float(decode(x[key]).intersection(mask).area),5)) for x in aa if x[key] not in hashed]
    # Actual old western villa was a retained legitimate home, not vacant
    # ground. Verify its true cooked volume still exists with same footprint.
    villa=[x for x in oldg['volumes'] if 610.4<x['bounds'][0]<610.7 and -893.1<x['bounds'][1]<-892.7]
    summary['adjacentOriginalVilla']=[dict(id=x['id'],bounds=x['bounds'],retained=any(y['polygon']==x['polygon'] for y in newg['volumes'])) for x in villa]
    parking0=list(zip(a0['parked'],a0['parkedModels']));parking1=list(zip(a1['parked'],a1['parkedModels']))
    outside=[(i,x) for i,x in enumerate(parking0) if not inside(x[0],civil)]
    mapping={json.dumps(x,separators=(',',':')):i for i,x in enumerate(parking1)}
    summary['parking']=dict(before=len(parking0),after=len(parking1),unrelatedBefore=len(outside),
      unrelatedSameId=sum(i<len(parking1) and parking1[i]==x for i,x in outside),
      unrelatedSamePose=sum(json.dumps(x,separators=(',',':')) in mapping for i,x in outside))
    xy0,e0,p0=read_graph(r0);xy1,e1,p1=read_graph(r1)
    degree0=np.zeros(len(xy0),bool);degree0[e0[:,:2].ravel()]=1
    degree1=np.zeros(len(xy1),bool);degree1[e1[:,:2].ravel()]=1
    outside=np.flatnonzero(degree0&~geo.intersects(geo.points(xy0),foot))
    coords1={tuple(x):i for i,x in enumerate(xy1) if degree1[i]}
    summary['footNodes']=dict(before=len(xy0),after=len(xy1),unrelatedActive=len(outside),
      unrelatedSameId=sum(i<len(xy1) and degree1[i] and np.array_equal(xy0[i],xy1[i]) for i in outside),
      unrelatedSameLocation=sum(tuple(xy0[i]) in coords1 for i in outside),lostExamples=[xy0[i].tolist() for i in outside if tuple(xy0[i]) not in coords1][:20])
    # Bus waiting pads are transient appended helper nodes, not resident
    # identities. Preserve and report their physical position/semantic role
    # separately from public node IDs when genuine new public edges append.
    q0=r0['pedestrians'].get('busQueuePads',[]);q1=r1['pedestrians'].get('busQueuePads',[])
    pub0=len(xy0)-len(q0);pub1=len(xy1)-len(q1)
    original_public=[int(i) for i in outside if i<pub0]
    summary['publicFootNodes']=dict(before=pub0,after=pub1,unrelatedActive=len(original_public),
      unrelatedSameId=sum(i<pub1 and degree1[i] and np.array_equal(xy0[i],xy1[i]) for i in original_public),
      unrelatedSameLocation=sum(tuple(xy0[i]) in coords1 for i in original_public))
    summary['queuePads']=dict(before=len(q0),after=len(q1),samePositionCount=sum(tuple(xy0[i]) in coords1 for i in range(pub0,len(xy0))),
      sameNumericIdCount=sum(i<len(xy1) and np.array_equal(xy0[i],xy1[i]) for i in range(pub0,len(xy0))),
      old=q0,new=q1,oldPositions=xy0[pub0:].tolist(),newPositions=xy1[pub1:].tolist())
    ids0,points0,_=_seeds(r0['pedestrians'],oldg['low']);ids1,points1,_=_seeds(r1['pedestrians'],newg['low'])
    id_to_pos={int(i):tuple(x) for i,x in zip(ids1,points1)};position_ids={tuple(x):int(i) for i,x in zip(ids1,points1)}
    unaffected=[(int(i),tuple(x)) for i,x in zip(ids0,points0) if not inside(x,foot)]
    summary['logicalResidents']=dict(before=len(ids0),after=len(ids1),unrelatedBefore=len(unaffected),
      unrelatedSameId=sum(id_to_pos.get(i)==p for i,p in unaffected),unrelatedSameLocation=sum(p in position_ids for i,p in unaffected))
    old_origins={tuple(map(float,x)):int(i) for i,x in zip(ids0,points0)}
    new_origins={tuple(map(float,x)):int(i) for i,x in zip(ids1,points1)}
    def classification(x):return 'actualMissingGround' if geo.Point(x).distance(mask)<.391 else ('civilRedesign' if inside(x,civil) else 'unrelated')
    missing=[dict(id=i,point=p,reason=classification(p)) for p,i in old_origins.items() if p not in new_origins]
    added=[dict(id=i,point=p,reason=classification(p)) for p,i in new_origins.items() if p not in old_origins]
    summary['residentAddressChanges']=dict(lostByPhysicalReason=dict(collections.Counter(r['reason'] for r in missing)),
      newByPhysicalReason=dict(collections.Counter(r['reason'] for r in added)),lost=missing[:200],new=added[:200])
    places0={(tuple(map(float,xy0[i])),int(k)) for i,k in p0};places1={(tuple(map(float,xy1[i])),int(k)) for i,k in p1}
    missing_places=[dict(point=p,kind=k,reason=classification(p)) for p,k in sorted(places0-places1)]
    new_places=[dict(point=p,kind=k,reason=classification(p)) for p,k in sorted(places1-places0)]
    summary['actualPlaces']=dict(before=len(places0),after=len(places1),lost=missing_places[:200],new=new_places[:200],
       unrelatedLost=sum(x['reason']=='unrelated' for x in missing_places))
    def unsafe_parking(root,activity,occupation):
        model={r['id']:r['halfSize'] for r in json.loads((root/'games/harbor-district/data/vehicles/lineup/fleet.json').read_text())}
        bad=[]
        for i,(pose,identifier) in enumerate(zip(activity['parked'],activity['parkedModels'])):
            x,z,yaw=pose;f=np.array([math.sin(yaw),-math.cos(yaw)]);right=np.array([-f[1],f[0]])
            c=np.array([x,z]);half=model[identifier]
            corners=[c+right*half[0]*u+f*half[1]*v for u,v in ((-1,-1),(1,-1),(1,1),(-1,1))]
            area=geo.Polygon(corners).intersection(occupation).area
            if area>.015:bad.append(dict(id=i,model=identifier,position=pose,area=round(area,3)))
        return bad
    summary['parking']['actualGroundTransportOverlapBefore']=unsafe_parking(old,a0,decode(oldg['actualTransportFooting']))
    summary['parking']['actualGroundTransportOverlapAfter']=unsafe_parking(new,a1,geo.from_wkb(bytes.fromhex(newg['actualTransportFooting'])))
    # Keep exact genuine signal and previous signed crossing slot identity.
    same_sig=sum(i<len(r1['signals']) and x==r1['signals'][i] for i,x in enumerate(r0['signals']))
    signed0={i for s in r0['signals'] for i in s['walks']}
    signed1={i for s in r1['signals'] for i in s['walks']}
    summary['signals']=dict(before=len(r0['signals']),after=len(r1['signals']),exactAtSameId=same_sig,signedBefore=len(signed0),signedAfter=len(signed1),
      signedSameIdAndPath=sum(i in signed1 and r0['walks'][i]==r1['walks'][i] for i in signed0))
    summary['routeFieldHashes']={k:[hashlib.sha256(json.dumps(r[k],sort_keys=True,separators=(',',':')).encode()).hexdigest() for r in (r0,r1)] for k in ('flows','vehicleTrips','signals','busServices','navigation')}
    summary['runtimeFileHashes']={k:[hashlib.sha256((m/k).read_bytes()).hexdigest() for m in (m0,m1)] for k in ('terrain.plan','world.bin','traffic.bin','activity.json','buildings.bin','routes.json')}
    out.write_text(json.dumps(summary,indent=2,default=json_scalar));print(json.dumps(summary,indent=2,default=json_scalar))
    # This first A/B is explicitly diagnostic until preserved identities and
    # actual access are reviewed. Never claim product acceptance from counts.
def main():
    p=argparse.ArgumentParser();p.add_argument('mode',choices=('snapshot','compare'));p.add_argument('output',type=Path);p.add_argument('--old',type=Path);p.add_argument('--new',type=Path);p.add_argument('--old-geometry',type=Path);p.add_argument('--new-geometry',type=Path);a=p.parse_args()
    if a.mode=='snapshot':snap(ROOT,a.output)
    else:report_pair(a.old,a.new,json.loads(a.old_geometry.read_text()),json.loads(a.new_geometry.read_text()),a.output)
if __name__=='__main__':main()
