"""Fit one optional industrial delivery from an existing public flow.

The actual post-cook terrain material masks, protected solids and existing PWN
nodes are authoritative. No new flow seeds or changes to public topology.
"""
import collections, json, math, struct, zlib
import numpy as np
import shapely as geo
from city.terrain.mesh import PLAN_UNIT, ramp_rise
from city.traffic.routes import continuous
# Strict supported materials for this test: the selected road is asphalt,
# markings/paint, a real concrete driveway and walk slab across the curb,
# and the actual asphalt yard. No arbitrary terrain is driveable by fiat.
ROAD={1,9,54}
WALK={2,61,62,63,64,66,67,69}
PAD={53,2,61,66,67}
APRON={68,9}


def terrain(path,region):
    b=path.read_bytes();magic,x,z,size=struct.unpack_from('<4siiI',b)
    assert magic==b'VTP4' and x==z
    cols=-x*2//100;lengths=struct.unpack_from(f'<{cols*cols}I',b,16)
    o=16+4*len(lengths)
    field=np.frombuffer(zlib.decompress(b[o:o+size],-15),dtype='<i2').reshape(cols*20+1,cols*20+1);o+=size
    def relief(point):
        qx,qz=np.clip((np.asarray(point)-[x,z])/5,0,cols*20)
        ix,iz=np.minimum([int(qx),int(qz)],cols*20-1)
        u,v=qx-ix,qz-iz
        return float(((1-u)*(1-v)*field[iz,ix]+u*(1-v)*field[iz,ix+1]+(1-u)*v*field[iz+1,ix]+u*v*field[iz+1,ix+1])*.01)
    kinds=collections.defaultdict(list);ramps=[]
    for i,length in enumerate(lengths):
        raw=b[o:o+length];o+=length
        ox,oz=x+(i%cols)*100,z+(i//cols)*100;tile=geo.box(ox,oz,ox+100,oz+100)
        if not region.intersects(tile):continue
        d=zlib.decompress(raw,-15)
        step,n,*rest=struct.unpack_from('<B6H',d);nr=rest[-1];j=13
        for _ in range(nr):
            row=struct.unpack_from('<5f',d,j);j+=20
            if row not in ramps:ramps.append(row)
        count=100//step;grid=np.frombuffer(d,dtype='u1',count=count*count,offset=j).reshape(count,count);j+=count*count
        def add(kind,shape):
            if kind in ROAD|WALK|PAD|APRON:
                if not shape.is_valid:shape=geo.make_valid(shape)
                if shape.intersects(region):kinds[kind].append(shape)
        for zz,xx in zip(*np.nonzero(grid!=255)):
            add(int(grid[zz,xx]),geo.box(ox+xx*step,oz+zz*step,ox+(xx+1)*step,oz+(zz+1)*step))
        for _ in range(n):
            k,c=struct.unpack_from('<BH',d,j);j+=3
            points=np.frombuffer(d,dtype='<u2',count=c*2,offset=j).reshape(-1,2).astype(float);j+=c*4
            add(k,geo.Polygon(points*PLAN_UNIT+[ox,oz]))
    assert o==len(b)
    masks={k:geo.union_all(v) for k,v in kinds.items()}
    for mask in masks.values():geo.prepare(mask)
    def mask(s):return geo.union_all([g for k,g in masks.items() if k in s])
    walk=mask(WALK);geo.prepare(walk)
    def surface(p):
        y=relief(p)
        if walk.covers(geo.Point(p)):
            y+=.13*min([ramp_rise(np.asarray(p),r) for r in ramps
                       if np.linalg.norm(np.asarray(p)-r[:2])<8.],default=1.)
        return y
    return mask,surface,relief,ramps

def distance_stations(p):
    return np.r_[0,np.cumsum(np.linalg.norm(np.diff(p,axis=0),axis=1))]
def sample_line(a,b,step=.08):
    return np.linspace(a,b,max(2,math.ceil(np.linalg.norm(b-a)/step)+1))
def join(parts):
    return np.vstack([parts[0],*[p[1:] for p in parts[1:]]])
def resample(p,step=.10):
    metres=distance_stations(p)
    assert np.min(np.diff(metres))>1e-5
    at=np.linspace(0,metres[-1],math.ceil(metres[-1]/step)+1)
    return np.column_stack([np.interp(at,metres,p[:,j]) for j in (0,1)]),at
def arc_from(pos,theta,angle,radius,sign):
    # theta is heading measured from local +Z toward +X; sign is curvature
    # (each arc analytic; shared endpoint tangent exact).
    t=np.linspace(theta,theta+sign*angle,max(8,math.ceil(angle*radius/.08)+1))
    result=np.column_stack([radius/sign*(math.cos(theta)-np.cos(t)),
                            radius/sign*(np.sin(t)-math.sin(theta))])+pos
    return result,t[-1]


def geometry(row,flow,flow_id,model,entry_radius,turn_radius):
    yard=np.asarray(row['points'],float);a,b,c,d=yard
    u=(b-a)/np.linalg.norm(b-a);v=(d-a)/np.linalg.norm(d-a);origin=(a+b)*.5
    # Only an actual right-side directed lane, no cross-oncoming approach.
    # Choose X along the actual right-turn legal direction.
    x=u if np.dot([-u[1],u[0]],v)>.99 else -u
    basis=np.stack([x,v])
    original=np.asarray(flow['points'],float)
    local=(original-origin)@basis.T
    road_z=float(np.dot(np.asarray(row['access'][0])-origin,v))
    near=np.argmin(np.linalg.norm(local-[0,road_z],axis=1))
    if np.linalg.norm(local[near]-[0,road_z])>12:return None
    if not 10<=near<len(local)-10:return None
    l=local[near-10:near+11]
    if np.min(np.diff(l[:,0]))<=.01 or np.ptp(l[:,1])>.10:return None
    # Splice exact point on the fitted current lane at either tangent.
    entry_x=-entry_radius;exit_x=entry_radius
    entry_z=np.interp(entry_x,l[:,0],l[:,1]);exit_z=np.interp(exit_x,l[:,0],l[:,1])
    # Need >25m normal approach before turning, >12m trailing room to rejoin.
    start=near-10+np.searchsorted(l[:,0],entry_x-30,side='right')-1
    finish=near-10+np.searchsorted(l[:,0],exit_x+15,side='left')
    if not 0<=start<near<finish<len(local):return None
    if local[start,0]>entry_x-25 or local[finish,0]<exit_x+12:return None
    def subline(xa,xb,startidx,finishidx):
        xs=np.r_[xa,local[startidx:finishidx+1,0][(local[startidx:finishidx+1,0]>xa+.0001)&(local[startidx:finishidx+1,0]<xb-.0001)],xb]
        pts=np.column_stack([xs,np.interp(xs,l[:,0],l[:,1])]);return pts
    prefix=subline(local[start,0],entry_x,start,near)
    suffix=subline(exit_x,local[finish,0],near,finish)
    t=np.linspace(0,math.pi/2,math.ceil(math.pi/2*entry_radius/.08)+1)
    inbound=np.column_stack([-entry_radius+entry_radius*np.sin(t),entry_z+entry_radius*(1-np.cos(t))])
    outbound=np.column_stack([entry_radius*(1-np.cos(t)),exit_z+entry_radius-entry_radius*np.sin(t)])
    clear_radius=10. if row['kind']=='workshop' else 12.5
    turn_center=np.linalg.norm(d-a)*.48
    loop_z=turn_center-math.sqrt(3)*turn_radius
    if loop_z<inbound[-1,1]+3:return None
    # Use a three-arc RLR forward-only reversal on the actual turning
    # apron. It starts and returns through the same gate in opposite
    # directions, never reverses or drives through an arbitrary prop area.
    q=np.array([0.,loop_z]);arc1,theta=arc_from(q,0,math.pi/3,turn_radius,1)
    arc2,theta=arc_from(arc1[-1],theta,5*math.pi/3,turn_radius,-1)
    arc3,theta=arc_from(arc2[-1],theta,math.pi/3,turn_radius,1)
    assert np.linalg.norm(arc3[-1]-q)<1e-5
    loop=join([arc1,arc2,arc3])
    raw=join([prefix,inbound,sample_line(inbound[-1],q),loop,
              sample_line(q,outbound[0]),outbound,suffix])
    p,ds=resample(raw)
    # Smooth curvature transitions over bounded distance, preserving both
    # straight, immutable real-lane splice neighbourhoods exactly.
    at=distance_stations(raw);entry_at=at[len(prefix)-1]
    exit_at=at[-len(suffix)]
    sigma=.46/(ds[1]-ds[0]);n=math.ceil(4*sigma)
    weights=np.exp(-.5*(np.arange(-n,n+1)/sigma)**2);weights/=weights.sum()
    smoothed=np.column_stack([np.convolve(np.pad(p[:,j],(n,n),mode='edge'),weights,'valid') for j in (0,1)])
    blend=(ds>=entry_at-2)&(ds<=exit_at+2)
    p[blend]=smoothed[blend]
    path=p@basis+origin
    metres=distance_stations(path)
    tangent=np.gradient(path,axis=0);tangent/=np.linalg.norm(tangent,axis=1)[:,None]
    yaw=np.unwrap(np.arctan2(tangent[:,1],tangent[:,0]))
    curvature=np.gradient(yaw,metres)
    steer=np.arctan((model['centers'][2][2]-model['centers'][0][2])*curvature)
    stop_index=int(np.argmax(p[:,1]))
    return dict(path=path,local=p,tangent=tangent,metres=metres,steer=steer,curvature=curvature,
                stop=stop_index,start=start,finish=finish,entry=entry_at,exit=exit_at,
                origin=origin,basis=basis,turn_center=turn_center,clear_radius=clear_radius,
                flow=flow_id,entry_radius=entry_radius,turn_radius=turn_radius)


def validate(result,row,model,mask,ground,relief,blockers,data,graph_data):
    path,tangent,metres=result['path'],result['tangent'],result['metres']
    margin=.12
    hw,hl=np.asarray(model['halfSize'])+margin
    rear=model['centers'][2][2]
    right=np.column_stack([-tangent[:,1],tangent[:,0]])
    centers=path+rear*tangent
    corners=centers[:,None,:]+np.array([[-1,-1],[1,-1],[1,1],[-1,1]])[None,:,:1]*right[:,None,:]*hw+np.array([[-1,-1],[1,-1],[1,1],[-1,1]])[None,:,1:]*tangent[:,None,:]*hl
    bodies=geo.polygons(corners)
    yard=geo.Polygon(row['points']);pad=geo.LineString(row['access']).buffer(3.2,cap_style='flat')
    street_mask=mask(ROAD).difference(yard)
    driveway_surface=mask(PAD).intersection(pad)
    yard_surface=mask(APRON).intersection(yard)
    allowed=continuous(geo.union_all([street_mask,driveway_surface,yard_surface]))
    # No footprint uses an unpaved region, raised sidewalk outside the
    # actual driveway, storage rows, other fixed fixtures or occupied cars.
    geo.prepare(allowed)
    cover=geo.covers(allowed,bodies)
    if not cover.all():
        bad=np.flatnonzero(~cover);return None,('surface',len(bad),int(bad[0]),float(bodies[bad[0]].difference(allowed).area))
    blocked=geo.STRtree(blockers);hits=blocked.query(bodies,predicate='intersects')
    if hits.size:return None,('blocker',len(hits[0]),int(hits[0][0]))
    if np.max(abs(result['steer']))>.54-.035:return None,('steering lock',float(np.max(abs(result['steer']))))
    # Slow bounded private-route speed ensures continuous static steering
    # slew is compatible with current actuator limit 1.5 rad/s.
    slew=np.gradient(result['steer'],metres)*1.5
    if np.max(abs(slew))>1.5:return None,('steering slew',float(np.max(abs(slew))))
    st=result['stop'];circle=geo.Point(result['origin']+np.array([0.,result['turn_center']])@result['basis']).buffer(result['clear_radius'],quad_segs=24)
    if not circle.covers(bodies[st]) or not yard.covers(bodies[st]):return None,('stop outside apron',st)
    # Exact same-layer height sampling at all four wheel contact positions.
    wheels=np.asarray([[c[0],-c[2]] for c in model['centers']])
    tire_points=centers[:,None,:]+wheels[None,:,:1]*right[:,None,:]+wheels[None,:,1:]*tangent[:,None,:]
    height=np.array([[ground(p) for p in points] for points in tire_points])
    # Dense RLR path may include turns but each contact moves continuously.
    tire_walk=np.linalg.norm(np.diff(tire_points,axis=0),axis=2)
    max_grade=float(np.max(abs(np.diff(height,axis=0))/np.maximum(.001,tire_walk)))
    if max_grade>.16:return None,('wheel grade',max_grade)
    # Curb crossing safety: record both physical full-body conflict intervals,
    # hold >1m before each and wait for public sidewalk priority. Never stop
    # in the actual pedestrian crossing. No imaginary signal is added.
    walk=mask(WALK)
    crossing=walk.intersection(pad)
    busy=geo.intersects(crossing,bodies)
    runs=np.split(np.flatnonzero(busy),np.flatnonzero(np.diff(np.flatnonzero(busy))>1)+1)
    if len(runs)!=2 or not all(len(run)>0 for run in runs):return None,('crossings',list(map(len,runs)))
    gates=[]
    for label,run in zip(('entry','exit'),runs):
        begin,end=int(run[0]),int(run[-1]);hold=int(np.searchsorted(metres,metres[begin]-1.25,side='right')-1)
        if hold<1 or busy[hold] or walk.intersects(bodies[hold]):return None,('unsafe hold',label,hold)
        if label=='exit' and not yard.union(pad).covers(bodies[hold]):return None,('exit hold in road',hold)
        if label=='entry' and not street_mask.covers(bodies[hold]):return None,('entry hold off road',hold)
        gates.append(dict(kind=label,hold=hold,clearFirst=begin,clearLast=end,
                          distanceToConflict=float(metres[begin]-metres[hold]),
                          holdPoint=path[hold].tolist(),release='public pedestrian priority + downstream lane occupancy check'))
    # Never bypass a real signal stop by leaving/rejoining the corridor.
    original=np.asarray(data['flows'][result['flow']]['points'])
    station=distance_stations(original);lo,hi=station[result['start']],station[result['finish']]
    removed=[stop for c in data['signals'] for stop in c['stops'] if stop['flow']==result['flow'] and lo-4<stop['at']<hi+4]
    if removed:return None,('actual signal in splice',removed)
    assert np.linalg.norm(path[0]-original[result['start']])<1e-6 and np.linalg.norm(path[-1]-original[result['finish']])<1e-6
    # Inspect actual modeled pedestrian graph crossing of this exact private
    # driveway. Every pedestrian edge remains unchanged and owns priority.
    nodes=np.asarray(graph_data['nodes']);crossing_edges=[]
    for i,(a,b,w,flag) in enumerate(graph_data['edges']):
        p,q=nodes[a],nodes[b]
        if max(abs(p-result['origin']))>22 and max(abs(q-result['origin']))>22:continue
        line=geo.LineString([p,q])
        if w<0 and line.intersection(crossing).length>.02:
            crossing_edges.append(i)
    if not crossing_edges:return None,('no actual sidewalk crossing graph',)
    # Quantify immutable through-lane segments on either side outside the
    # private detour, rather than advertising a new path or spawn.
    report=dict(model=model['id'],yard=row['id'],flow=result['flow'],
        startIndex=int(result['start']),rejoinIndex=int(result['finish']),startPoint=path[0].tolist(),rejoinPoint=path[-1].tolist(),
        metres=float(metres[-1]),samples=len(path),minimumRadius=float(1/max(abs(result['curvature']))),
        maxSteeringRadians=float(max(abs(result['steer']))),maxSteeringSlewAt1_5=float(max(abs(slew))),
        maximumWheelGrade=max_grade,contactHeightRange=float(height.max()-height.min()),
        clearanceMargin=margin,minimumSolidGap=float(min(geo.distance(bodies,geo.union_all(blockers)))),
        stop=dict(index=st,point=path[st].tolist(),bodyCenter=centers[st].tolist(),dwell=10,withinClearTurnApron=True),
        yieldGates=gates,publicCrossingEdges=crossing_edges,skippedOriginalSignalStops=0,
        fittedEntryRadius=result['entry_radius'],fittedTurnRadius=result['turn_radius'])
    return report,None



def exact_ring(polygon):
    """Remove only mathematically redundant collinear vertices, even at seam."""
    points=list(polygon.exterior.coords[:-1])
    changed=True
    while changed and len(points)>3:
        changed=False
        for i,p in enumerate(points):
            prev,nxt=points[i-1],points[(i+1)%len(points)]
            if geo.LineString([prev,nxt]).covers(geo.Point(p)):
                del points[i];changed=True;break
    if not polygon.equals(geo.Polygon(points)):raise ValueError('Private crossing ring changed shape')
    if any(math.dist(a,b)<.01 for a,b in zip(points,points[1:]+points[:1])):raise ValueError('Private crossing has unresolved narrow geometry')
    return list(map(list,points))

def bake_delivery(output,plan,fleet,obstacles,graph):
    """Append one finite, unseeded service only after full geometry validation."""
    request=plan['yardDelivery']
    if not isinstance(request,dict) or set(request)!={'yard','model'}:raise ValueError('Invalid yardDelivery recipe')
    # The existing original Muelle is the only supported pilot. Never substitute
    # an unverified truck or a new spawn when the geometry/model no longer fits.
    if request['model']!='muelle':raise ValueError('Unsupported private delivery vehicle')
    model=next((m for m in fleet if m['id']==request['model']),None)
    row=next((r for r in plan.get('industrialYards',[]) if r['id']==request['yard']),None)
    if not graph or not model or not row:raise ValueError('Missing actual private delivery prerequisites')
    f=output/'routes.json';data=json.loads(f.read_text())
    if row['id'] not in json.loads((output/'layout.json').read_text()).get('industrialYards',{}):raise ValueError('Delivery yard not cooked')
    way=next(r for r in plan['roads'] if r['name']==row['street'])
    if plan['profiles'][way['profile']]['lanes']!=2:raise ValueError('Delivery needs two-lane road, no interior-lane shortcut')
    region=geo.Polygon(row['points']).union(geo.LineString(row['access'])).buffer(70)
    blockers=[g for g in obstacles if region.intersects(g)]
    mask,ground,relief,_=terrain(output/'terrain.plan',region)
    failures=collections.Counter()
    for i,flow in enumerate(data['flows']):
        if 'heights' in flow:continue
        for entry in (5.8,5.5,6.1,6.4,6.8,7.2):
            for turn in (5.8,5.5,6.1,6.4):
                fit=geometry(row,flow,i,model,entry,turn)
                if fit is None:continue
                report,error=validate(fit,row,model,mask,ground,relief,blockers,data,graph)
                if report is None:failures[error[0]]+=1;continue
                points=fit['path'].round(4).tolist();last=len(points)-1
                start,end=report['startIndex'],report['rejoinIndex']
                if end+3>=len(flow['points']):continue
                # Extend only for normal steering lookahead; the native owner
                # resumes the original source index before reaching this tail.
                points.extend(flow['points'][end+1:end+4])
                a,b=report['yieldGates'];pad=geo.LineString(row['access']).buffer(3.2,cap_style='flat')
                crossings=geo.get_parts(mask(WALK).intersection(pad))
                if not all(g.geom_type=='Polygon' and not len(g.interiors) for g in crossings):continue
                record=dict(id=row['id'],model=model['id'],sourceFlow=i,sourceBegin=start,sourceRejoin=end,
                    speed=1.5,spacing=40,points=points,rejoin=last,checkpoints=[a['hold'],a['clearFirst'],a['clearLast'],report['stop']['index'],b['hold'],b['clearFirst'],b['clearLast']],
                    dwell=10,halfSize=model['halfSize'],wheelbase=model['centers'][2][2]-model['centers'][0][2],rearOffset=model['centers'][2][2],
                    yieldZones=[[b['hold'],last]],
                    crossingRings=[exact_ring(g) for g in crossings],yardRing=row['points'],
                    clearTurnCenter=(fit['origin']+np.array([0.,fit['turn_center']])@fit['basis']).tolist(),clearTurnRadius=fit['clear_radius'])
                data['yardService']=record;f.write_text(json.dumps(data,ensure_ascii=False)+'\n')
                print('Industrial delivery fitted:',row['id'],'source',i,start,end,round(report['metres'],2),'m min obstacle gap',round(report['minimumSolidGap'],2),flush=True)
                return report
    # No stale route or artificial spawn on re-cook. A requested service must
    # either pass geometry fit or be absent, with explicit cook diagnostic.
    print('Industrial delivery deferred:',row['id'],dict(failures),flush=True)
    return None
