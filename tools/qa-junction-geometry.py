"""QA-only exact before/after street, homes, graph and route identity receipt."""
import argparse,base64,collections,hashlib,json,math,struct,sys,zlib,runpy
from pathlib import Path
import numpy as np
import shapely as geo
ROOT=Path.cwd()
sys.path.insert(0,str(ROOT/'plugins/city/tools'))
from city.district import geometry
from city.traffic.resident_colors import _seeds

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
    civil=geo.LineString(oldg['localStreet']['points']).symmetric_difference(geo.LineString(newg['localStreet']['points'])).buffer(20)
    oldhead=geo.Point(oldg['localStreet']['points'][-1]).buffer(oldg['localStreet'].get('culdesac',0)+6)
    civil=geo.union_all([civil,oldhead])
    mask=geo.from_wkb(bytes.fromhex(oldg['actualTransportFooting']))
    foot=geo.union_all([civil,mask.buffer(.65)])
    def rows(oldrows,newrows,area,path):
        same=sum(i<len(newrows) and x==newrows[i] for i,x in enumerate(oldrows))
        changed=[i for i,x in enumerate(oldrows) if not path_region(path(x),area) and (i>=len(newrows) or x!=newrows[i])]
        # Distinguish renumbered rows from genuinely different trajectories.
        hashes={hashlib.sha256(json.dumps(x,sort_keys=True,separators=(',',':')).encode()).hexdigest():i for i,x in enumerate(newrows)}
        mapped={i:hashes.get(hashlib.sha256(json.dumps(oldrows[i],sort_keys=True,separators=(',',':')).encode()).hexdigest()) for i in changed}
        return dict(before=len(oldrows),after=len(newrows),exactAtSameId=same,unrelatedChangedCount=len(changed),unrelatedRemappedExamples=list(mapped.items())[:30])
    summary=dict(civilBounds=list(civil.bounds),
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
    summary['parking']['actualGroundTransportOverlapBefore']=unsafe_parking(old,a0,mask)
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
