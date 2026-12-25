"""QA-only audit of real authored layer/foot assignment on exact cooked city."""
import base64, json, math, struct, sys, zlib, hashlib, runpy
from pathlib import Path
import numpy as np
import shapely as geo
from shapely.ops import substring
ROOT=Path.cwd()
sys.path.insert(0,str(ROOT/'plugins/city/tools'))
from city.district import geometry
from city.terrain.mesh import PLAN_UNIT
from city.transport import CUT,TUNNEL,VIADUCT,SUSPENSION

def graph(data):
    raw=zlib.decompress(base64.b64decode(data['packed']),-15)
    magic,n,e,p=struct.unpack_from('<4sIII',raw)
    assert magic==b'PWN1' and len(raw)==16+8*n+13*e+5*p
    nodes=list(struct.iter_unpack('<ff',raw[16:16+8*n]))
    edges=list(struct.iter_unpack('<IIiB',raw[16+8*n:16+8*n+13*e]))
    places=list(struct.iter_unpack('<IB',raw[16+8*n+13*e:]))
    return np.array(nodes),np.array(edges,dtype=np.int64),places
def poly_rows(g,box):
    return [geo.get_coordinates(h.exterior).round(3).tolist() for h in geo.get_parts(g.intersection(box)) if h.geom_type=='Polygon']
def clipped_lines(g,box):return [geo.get_coordinates(h).round(3).tolist() for h in geo.get_parts(g.intersection(box)) if h.geom_type=='LineString' and h.length>0.01]
def distance_box(p,a,b,half):
    v=np.asarray(b)-a;f=v/np.linalg.norm(v);r=np.array([-f[1],f[0]])
    delta=p-a;q=np.abs([delta@r,delta@f])-half
    return float(np.linalg.norm(np.maximum(q,0))+min(0,max(q)))
def bounds(g):return [round(float(x),3) for x in g.bounds] if not g.is_empty else []
def main():
    out=Path(sys.argv[1]);out.mkdir(parents=True,exist_ok=True)
    plan=json.loads((ROOT/'games/harbor-district/maps/Smena.json').read_text())
    cooked=ROOT/'games/harbor-district/data/maps/smena'
    rec=runpy.run_path(str(ROOT/'games/harbor-district/tests/sign_physical_check.py'))['receipt'](ROOT,cooked)
    data=json.loads((cooked/'routes.json').read_bytes());n,e,places=graph(data['pedestrians'])
    g=geometry(plan);t=g.survey.transport
    # Actual terrain-hole polygons are exactly the hidden rendered bed under
    # cut corridors and near-grade viaduct landings; not all projected decks.
    occupation=t.render_cut
    # Separately inventory low-under-deck polygons conservatively from their
    # physical 0.52m slab and 2.10m walk headroom, not a corrective mask yet.
    low=[];clear=[]
    for span in t.spans:
        if span.mode not in (VIADUCT,SUSPENSION):continue
        for i,q in enumerate(span.quads()):
            r=span.samples[i:i+2]
            left=r[:,:2]-r[:,3:5]*r[:,5:6]*span.width/2
            right=r[:,:2]+r[:,3:5]*r[:,5:6]*span.width/2
            pts=np.concatenate([left,right,(left+right)*.5])
            top=np.tile(r[:,2],3)
            gap=top-g.city.elevation(pts)-.52
            if min(gap)<2.10:low.append(q)
            else:clear.append(q)
    low=geo.union_all(low,grid_size=PLAN_UNIT);clear=geo.union_all(clear,grid_size=PLAN_UNIT)
    safe=occupation.buffer(.38,quad_segs=2)
    endpoints=n[e[:,:2]]
    lines=geo.linestrings(endpoints)
    signalled={w for sig in data['signals'] for w in sig['walks']}
    ordinary=e[:,2]<0
    hit=geo.intersects(lines,safe);visible=geo.intersects(lines,occupation)
    lowhit=geo.intersects(lines,low.buffer(.38,quad_segs=2))&~hit
    highhit=geo.intersects(lines,clear)&~geo.intersects(lines,low)&~hit
    # Passing strip occupancy must use actual cooked flags; endpoint-only
    # ordinary checks would miss a valid base edge with a bad side strip.
    flags=e[:,3];striphit=[]
    for i,sign in ((1,1),(2,-1)):
        a,b=endpoints[:,0],endpoints[:,1];delta=b-a;length=np.linalg.norm(delta,axis=1)
        shift=sign*.68*np.stack([-delta[:,1],delta[:,0]],axis=1)/np.maximum(.001,length)[:,None]
        strips=geo.polygons(np.stack([a,b,b+shift,a+shift],axis=1))
        striphit.append(((flags&i)!=0)&geo.intersects(strips,safe))
    striponly=(striphit[0]|striphit[1])&~hit
    cm=data['pedestrians'].get('compactWalks')
    compactonly=np.zeros(len(e),dtype=bool)
    if cm:
        raw=zlib.decompress(base64.b64decode(data['pedestrians']['packed']),-15)
        from city.traffic.compact_walks import stamp
        assert cm['edgeCount']==len(e) and cm['sourceStamp']==stamp(raw)
        bits=np.frombuffer(base64.b64decode(cm['bits']),dtype='u1')
        idx=np.arange(len(e));cf=(bits[idx>>2]>>(2*(idx&3)))&3
        a,b=endpoints[:,0],endpoints[:,1];delta=b-a;length=np.linalg.norm(delta,axis=1)
        for i,sign in ((1,1),(2,-1)):
            shift=sign*.60*np.stack([-delta[:,1],delta[:,0]],axis=1)/np.maximum(.001,length)[:,None]
            strips=geo.polygons(np.stack([a,b,b+shift,a+shift],axis=1))
            compactonly|=((cf&i)!=0)&geo.intersects(strips,safe)&~hit
    # New legitimate local deck zebras have explicit existing wayfinding
    # paint and PWN crossing metadata. Never exempt an ordinary edge or a
    # crossing by ID alone: independently inspect actual cooked support.
    from city.wayfinding import RoadProfile
    layout=json.loads((cooked/'layout.json').read_text())
    wayfinding=layout.get('transportWayfinding',{})
    certified={}
    for row in wayfinding.get('crossings',[]):
        w=int(row['walk']);i=int(row['markingIndex'])
        assert w not in certified and w not in signalled and 0<=w<len(data['walks'])
        way,rows=next((way,rows) for way,rows in t.ways if way['name']==row['way'])
        assert way['lanes']==1 and way['speed']<=10 and any(j.get('street')==row['join'] for j in way['joins'].values())
        profile=RoadProfile(way,rows,[sp for sp in t.spans if sp.owner==way['name']])
        u=float(row['station']);assert profile.mode(u)==CUT and min(u,profile.length-u)<=28.01
        path=data['walks'][w][:len(data['walks'][w])//2+1];line=geo.LineString(path)
        matches=np.flatnonzero(e[:,2]==w);assert len(matches)==1
        edge=e[matches[0]];assert list(map(int,edge[:2]))==row['curbNodes']
        assert math.dist(n[edge[0]],path[0])<.003 and math.dist(n[edge[1]],path[-1])<.003
        assert all(g.walk.covers(geo.Point(p)) and geo.Point(p).distance(occupation)>.38 for p in (path[0],path[-1]))
        assert line.intersection(profile.cover).length>=way['width']*.85 and line.intersects(occupation)
        corridor=line.buffer(.38,cap_style='flat');outside=corridor.difference(profile.cover.buffer(.012))
        assert g.walk.buffer(.003).covers(outside) and g.road.intersection(outside).area<=.005
        from city.terrain.mesh import RAMP_LENGTH,ramp_rise
        slopes=row['curbRamps'];assert len(slopes)==2
        deck_line=line.intersection(profile.cover);assert deck_line.geom_type=='LineString'
        actual_edges=np.array([deck_line.coords[0],deck_line.coords[-1]])
        for slope in slopes:
            q=np.asarray(slope[:2]);v=np.asarray(slope[2:4])
            assert min(np.linalg.norm(actual_edges-q,axis=1))<.003 and abs(np.linalg.norm(v)-1)<1e-6
            assert abs(slope[4]-RAMP_LENGTH/2)<1e-6 and ramp_rise(q,slope)<.001
            approach=geo.LineString([q+v*.025,q+v*RAMP_LENGTH]).buffer(.38,cap_style='flat')
            assert g.walk.buffer(.003).covers(approach) and g.road.intersection(approach).area<=.005
        vertices=np.array(wayfinding['markings'][i]['vertices'],float);assert len(vertices)%3==0 and len(vertices)>0
        # Independently recompute height from actual deck triangles for each
        # native-rendered vertex, not the declared crossing grade.
        for x,y,z in vertices:
            q=geo.Point(x,z);valid=False
            for face_k in profile.face_index.query(q,predicate='dwithin',distance=.002):
                face=profile.faces[face_k]
                v=np.linalg.solve((face[1:,:2]-face[0,:2]).T,np.array([x,z])-face[0,:2])
                if min(*v,1-v.sum())<-.002:continue
                h=face[0,2]+v@(face[1:,2]-face[0,2])
                if abs(y-h-.021)<.002:valid=True;break
            assert valid,(w,(x,y,z))
        assert max(abs((vertices[:,1]-.021)-g.city.elevation(vertices[:,[0,2]])))<=.20
        assert row['actualApproaches'] and all(a['speed']<=10.05 and a['brakingSight']>=a['speed']**2/(2*2.25)+2.99 for a in row['actualApproaches'])
        assert row['paintHalfWidth']==1.2 and len(row['curbApproaches'])==2
        for side,path in enumerate(row['curbApproaches']):
            assert math.dist(path[-1],n[row['curbNodes'][side]])<.003
            assert math.dist(path[0],n[row['connectedOldNodes'][side]])<.003
            assert not geo.LineString(path).intersects(occupation.buffer(.38))
        flows=data['flows']+data.get('vehicleTrips',{}).get('journeys',[])+data.get('busServices',[])
        for native in row['actualApproaches']:
            flow=geo.LineString(flows[native['flow']]['points'])
            footprint=line.buffer(row['paintHalfWidth'],cap_style='flat')
            stop=flow.interpolate(native['stopAt']);center=flow.interpolate(native['centerAt']);exit_point=flow.interpolate(native['exitAt'])
            assert math.dist(stop.coords[0],native['stopPoint'])<.003 and footprint.boundary.distance(stop)<.003
            assert line.distance(center)<.003 and footprint.boundary.distance(exit_point)<.003
            assert .6<native['centerAt']-native['stopAt']<3.0 and .6<native['exitAt']-native['centerAt']<3.
        certified[w]=dict(walk=w,way=row['way'],join=row['join'],curbNodes=row['curbNodes'],actualApproaches=row['actualApproaches'],curbRamps=row['curbRamps'],paintTriangles=len(vertices)//3)
    approved=np.isin(e[:,2],list(certified))
    reserved=set(data['pedestrians']['reservedWalks'])
    unsafe_walk=[]
    for i,row in enumerate(data['walks']):
        line=geo.LineString(row[:len(row)//2+1])
        overlap=line.intersection(safe)
        if not overlap.is_empty and overlap.length>.015:
            unsafe_walk.append(dict(id=i,signalled=i in signalled,reserved=i in reserved,length=round(overlap.length,3),bounds=bounds(overlap)))
    b=geo.box(805,-520,885,-445);focus=geo.Point(843.2802,-481.6856)
    near=geo.intersects(lines,b)
    flow=[]
    for i,row in enumerate(data['flows']):
        points=np.array(row['points']);line=geo.LineString(points)
        if not line.intersects(b):continue
        details=[]
        for j in range(len(points)-1):
            if geo.LineString(points[j:j+2]).intersects(b):
                details.append([j,points[j].tolist(),points[j+1].tolist(),(row.get('heights') or [None]*len(points))[j],(row.get('heights') or [None]*len(points))[j+1]])
        proj=line.interpolate(line.project(focus))
        flow.append(dict(id=i,nearest=[proj.x,proj.y],distance=round(line.distance(focus),4),segments=details))
    actual=[(841.6800,-479.3589),(841.672,-479.356),(840.987,-480.544),(841.058,-479.737)]
    pointproof=[]
    for p in actual:
        q=geo.Point(p)
        pointproof.append(dict(point=p,terrain=float(g.city.elevation(p)),oldWalk=g.walk.covers(q),oldRoad=g.road.covers(q),actualTerrainHidden=occupation.covers(q),lowDeck=low.covers(q)))
    def count(mask):return int(np.count_nonzero(mask))
    summary=dict(mapReceipt=rec,routesSha256=hashlib.sha256((cooked/'routes.json').read_bytes()).hexdigest(),
      nodes=len(n),edges=len(e),places=len(places),ordinary=count(ordinary),projectedGroundFootprintArea=round(occupation.area,3),
      originalWalkOverlapArea=round(g.walk.intersection(occupation).area,3),
      ordinaryTouchesGroundFootMask=count(hit&ordinary),ordinaryActualGroundFootOverlap=count(visible&ordinary),
      groundMaskCrossingEdges=count(hit&~ordinary),unsafeGroundCrossingEdges=count(hit&~ordinary&~approved),groundMaskSignedCrossingEdges=count(hit&np.isin(e[:,2],list(signalled))),
      lowUnderDeckOrdinaryOnly=count(lowhit&ordinary),highClearanceOrdinaryPreserved=count(highhit&ordinary),
      passingStripOnly=count(striponly&ordinary),compactPassingStripOnly=count(compactonly&ordinary),legacyUnsafeWalkCount=len(unsafe_walk),uncertifiedLegacyUnsafeWalkCount=sum(x['id'] not in certified for x in unsafe_walk),certifiedLayeredCrossings=list(certified.values()),
      legacyUnsafeMission=[r for r in unsafe_walk if r['reserved']],legacyUnsafeSignalled=[r for r in unsafe_walk if r['signalled']],
      actualNativePedPoints=pointproof)
    summary['runtimeFileHashes']={k:hashlib.sha256((cooked/k).read_bytes()).hexdigest() for k in ('terrain.plan','world.bin','traffic.bin','activity.json','buildings.bin') if (cooked/k).is_file()}
    summary['routeFieldHashes']={k:hashlib.sha256(json.dumps(data[k],sort_keys=True,separators=(',',':')).encode()).hexdigest() for k in ('flows','vehicleTrips','signals','busServices','navigation') if k in data}
    ids,_,_=__import__('city.traffic.resident_colors',fromlist=['_seeds'])._seeds(data['pedestrians'],g.survey.low)
    summary['logicalResidents']=len(ids)
    region=dict(flow=flow,oldRoad=poly_rows(g.road,b),oldWalk=poly_rows(g.walk,b),actualHiddenGround=poly_rows(occupation,b),
      lowDeck=poly_rows(low,b),clearHighDeck=poly_rows(clear,b),pedestrianEdges=[
      dict(a=int(e[i,0]),b=int(e[i,1]),walk=int(e[i,2]),flags=int(e[i,3]),endpoints=endpoints[i].round(4).tolist(),touchesOccupation=bool(hit[i]),realOverlap=bool(visible[i]))
      for i in np.flatnonzero(near)],unsafeLegacyWalk=unsafe_walk)
    (out/'summary.json').write_text(json.dumps(summary,indent=2));(out/'region.json').write_text(json.dumps(region,separators=(',',':')))
    print(json.dumps(summary,indent=2))
if __name__=='__main__':main()
