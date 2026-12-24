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
      groundMaskCrossingEdges=count(hit&~ordinary),groundMaskSignedCrossingEdges=count(hit&np.isin(e[:,2],list(signalled))),
      lowUnderDeckOrdinaryOnly=count(lowhit&ordinary),highClearanceOrdinaryPreserved=count(highhit&ordinary),
      passingStripOnly=count(striponly&ordinary),compactPassingStripOnly=count(compactonly&ordinary),legacyUnsafeWalkCount=len(unsafe_walk),
      legacyUnsafeMission=[r for r in unsafe_walk if r['reserved']],legacyUnsafeSignalled=[r for r in unsafe_walk if r['signalled']],
      actualNativePedPoints=pointproof)
    summary['runtimeFileHashes']={k:hashlib.sha256((cooked/k).read_bytes()).hexdigest() for k in ('terrain.bin','world.bin','traffic.bin','activity.json','buildings.bin') if (cooked/k).is_file()}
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
