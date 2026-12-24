"""Generate a small, ephemeral ride path using the actual map and its cooker.

The fitted geometry is a fixture, not an autopilot or shipping route. Read
packed ground, solids, fixture bodies and occupied parking; regenerate
from the current source plan, never hardcode route or pedestrian indices.
"""
import base64
import json
import math
from pathlib import Path
import struct
import sys
import zlib

import numpy as np
import shapely as geo
from shapely.ops import substring
from dataclasses import replace

ROOT=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(ROOT/"plugins/city/tools"))
from city.district import geometry
from city.terrain.mesh import PLAN_UNIT
from city.traffic.routes import Lane,directions,track,continuous
from city.traffic.destinations import links,shortest,connector
from city.streets.network import axis,right,rectangle
from city.traffic.transport import ground_surface
from city.decorations import catalog


def read(path):
    return json.loads(path.read_text())


def packed_road(path,region):
    raw=path.read_bytes()
    magic,x,z,size=struct.unpack_from("<4siiI",raw);assert magic==b"VTP4"
    cols=-x*2//100;lengths=struct.unpack_from(f"<{cols*cols}I",raw,16)
    o=16+4*len(lengths)+size
    polygons=[]
    for i,length in enumerate(lengths):
        packet=raw[o:o+length];o+=length
        ox,oz=x+(i%cols)*100,z+(i//cols)*100
        if not region.intersects(geo.box(ox,oz,ox+100,oz+100)):continue
        tile=zlib.decompress(packet,-15)
        step,n,*rest=struct.unpack_from("<B6H",tile);j=13+20*rest[-1]
        count=100//step;grid=np.frombuffer(tile,dtype="u1",count=count*count,offset=j).reshape(count,count)
        j+=count*count
        kinds={1,9,54}  # actual asphalt and its painted markings
        for zz,xx in zip(*np.nonzero(np.isin(grid,list(kinds)))):
            polygons.append(geo.box(ox+xx*step,oz+zz*step,ox+(xx+1)*step,oz+(zz+1)*step))
        for _ in range(n):
            k,c=struct.unpack_from("<BH",tile,j);j+=3
            points=np.frombuffer(tile,dtype="<u2",count=c*2,offset=j).reshape(-1,2).astype(float);j+=c*4
            if k in kinds:
                shape=geo.Polygon(points*PLAN_UNIT+[ox,oz])
                polygons.append(shape if shape.is_valid else geo.make_valid(shape))
    assert o==len(raw)
    return continuous(geo.union_all(polygons).intersection(region))


def packed_solids(map_dir,region,models,activity):
    # Conservative native fixture envelopes. Existing Scener catalogue
    # supplies decoration dimensions instead of fabricating stand-ins.
    sizes=[(.13,.13),(.29,.29),(.94,.32),(.29,.223),(.13,.13),(.36,.32),
           (.35,.35),(.06,.06),(.13,.13),(.35,.28),(.25,.25),(.10,.10),(0,0),
           (.11,.11),(.33,.98),(.33,.98),(.96,.83),(.385,.21),(.11,.11),(.412,.205),(.92,.304),(.278,.278),
           (1.6,11),(2,14.5)]
    decorations={v["id"]:v for v in catalog().values()}
    solids=[]
    raw=(map_dir/"world.bin").read_bytes()
    magic,n,props=struct.unpack_from("<4sII",raw);assert magic==b"VIL8";o=12
    for _ in range(n):
        c,*_=struct.unpack_from("<HfBBB",raw,o);o+=9+c*29
    for _ in range(props):
        kind,=struct.unpack_from("<I",raw,o)
        fmt="<I7f" if kind==12 else "<I5fB"
        _,x,y,z,yaw,scale,*extra=struct.unpack_from(fmt,raw,o);o+=struct.calcsize(fmt)
        if not region.dwithin(geo.Point(x,z),15):continue
        if kind==12: w,d=extra;w/=2;d=max(.06,d)
        elif kind==24: w,d=1.22,6.095 if extra[0]>=4 else 3.03
        elif kind==25: w,d=6.5,3.5
        elif kind==26: w,d=decorations[extra[0]]["half"]
        elif kind==27: w,d=((.65,.65),(.75,.75),(.65,.62))[extra[0]]
        else: w,d=sizes[kind]
        solids.append(rectangle(np.array([x,z]),np.array([math.sin(yaw),-math.cos(yaw)]),np.array([w,d])*scale))
    raw=(map_dir/"buildings.bin").read_bytes()
    magic,n=struct.unpack_from("<4sI",raw);assert magic==b"BLD2";o=8
    for _ in range(n):
        low,high,loops=struct.unpack_from("<ffH",raw,o);o+=10
        for _ in range(loops):
            c,=struct.unpack_from("<H",raw,o);o+=2
            q=np.frombuffer(raw,dtype="<f4",count=c*2,offset=o).reshape(-1,2);o+=c*8
            if high<0:continue
            shape=geo.Polygon(q)
            if shape.intersects(region):solids.append(shape if shape.is_valid else geo.make_valid(shape))
    assert o==len(raw)
    byid={m["id"]:m["halfSize"] for m in models}
    for i,((x,z,yaw),m) in enumerate(zip(activity["parked"],activity["parkedModels"])):
        # Only the actual acquired Bahia leaves its original parking pose.
        if i and region.dwithin(geo.Point(x,z),5):
            solids.append(rectangle(np.array([x,z]),np.array([math.sin(yaw),-math.cos(yaw)]),np.array(byid[m])))
    return solids


def station_samples(points,step=.18):
    p=np.asarray(points)
    d=np.r_[0,np.cumsum(np.linalg.norm(np.diff(p,axis=0),axis=1))]
    at=np.linspace(0,d[-1],math.ceil(d[-1]/step)+1)
    return np.column_stack([np.interp(at,d,p[:,i]) for i in (0,1)]),at


def bodies(points,half):
    route,_=station_samples(points,.15)
    tang=np.gradient(route,axis=0);u=tang/np.linalg.norm(tang,axis=1)[:,None]
    return np.array([rectangle(pos,d,half) for pos,d in zip(route,u)],dtype=object)


def plan_ride(map_dir,plan_path,mission):
    plan=read(plan_path)
    activity=read(map_dir/"activity.json");routes=read(map_dir/"routes.json")
    models=read(plan_path.parent.parent/"data/vehicles/lineup/fleet.json")
    starter=np.asarray(activity["parked"][0])
    model,=(m for m in models if m["id"]==activity["parkedModels"][0])
    assert model["id"]=="bahia" and mission["steps"][1]["target"]=="parked-0"
    talk,pick,drop=mission["steps"][0],mission["steps"][2],mission["steps"][3]
    pickup=np.asarray(pick["zone"]);destination=np.asarray(drop["zone"])
    f=np.array([1.,0.]);start=pickup+[12,-2.8];goal=destination+[-17,-2.8]
    half=np.array(model["halfSize"])+.10
    assert 150 in routes["pedestrians"]["reservedWalks"] and pick["pickupAt"]==talk["place"]
    packed=zlib.decompress(base64.b64decode(routes["pedestrians"]["packed"]),-15)
    magic,n,e,places=struct.unpack_from("<4sIII",packed);assert magic==b"PWN1"
    nodes=np.frombuffer(packed,dtype="<f4",count=2*n,offset=16).reshape(-1,2)
    for position in (talk["place"],drop["dropAt"]):
        assert np.linalg.norm(nodes-position,axis=1).min()<.02, "Passenger needs an actual footway node"
    exitNode=int(np.argmin(np.linalg.norm(nodes-drop["dropAt"],axis=1)))
    exitChoices=[]
    for a,b,w,flags in struct.iter_unpack("<IIiB",packed[16+8*n:16+8*n+13*e]):
        if w<0 and exitNode in (a,b):
            target=nodes[b if a==exitNode else a]
            if math.dist(nodes[exitNode],target)>1.5:exitChoices.append(target.tolist())
    assert exitChoices, "Drop road contact needs a genuine onward footway edge"
    for point in (pickup,destination):
        assert min(math.dist(row["point"],point) for row in routes["vehicleTrips"]["destinations"])>15
        parked=rectangle(point,f,half)
        # Exact scheduled trajectories may pass the bay, but no moving
        # body envelope may use its parked space.
        near=[]
        for rows,bound in ((routes["flows"],[1.2,3.8]),(routes["vehicleTrips"]["journeys"],[.99,2.18]),(routes.get("busServices",[]),[1.33,4.29])):
            for row in rows:
                pts=np.asarray(row["points"]);ix=np.flatnonzero(np.linalg.norm(pts-point,axis=1)<25)
                if len(ix)<2:continue
                near.extend(geo.distance(bodies(pts[ix[0]:ix[-1]+1],bound),parked))
        assert not near or min(near)>.30
        print("Free curb bay",point.tolist(),"minimum scheduled-body gap",round(min(near),3) if near else None,flush=True)
    g=geometry(plan);edges=[]
    for way in g.sections.driving:
        line,t=way.line,way.tags
        if line.length<.05:continue
        for sign,offset in directions(way.direction,way.lanes,float(np.clip(way.width/way.lanes,2.5,3.8))*way.lanes):
            edges.append(Lane(line if sign>0 else geo.reverse(line),t.get("name",""),offset+sign*way.pavement_center,
                              min(10,way.speed/3.6),0,way.direction==0 and offset>0))
    def nearest(point,name):
        matches=[]
        for i,e in enumerate(edges):
            if e.name!=name or e.line.distance(geo.Point(point))>8:continue
            station=e.line.project(geo.Point(point));u=axis(e.line,station)
            if u@f<.99:continue
            q=np.asarray(e.line.interpolate(station).coords[0])+right(u)*e.offset
            matches.append((np.linalg.norm(q-point),i,station))
        assert matches
        return min(matches)
    da,a,sa=nearest(start,"Market");db,b,sb=nearest(goal,"Garden");assert max(da,db)<.02
    seq=shortest(links(edges),a,b);assert seq
    names=list(dict.fromkeys(edges[i].name for i in seq))
    assert names==["Market","Arcade","Garden"], names
    parts=[replace(edges[a],line=substring(edges[a].line,sa,edges[a].line.length)),
           *[edges[i] for i in seq[1:-1]],replace(edges[b],line=substring(edges[b].line,0,sb))]
    region=geo.union_all([part.line.buffer(25) for part in parts]+[geo.Point(pickup).buffer(20),geo.Point(destination).buffer(20)])
    actual=continuous(ground_surface(g.survey.transport,g.road).intersection(packed_road(map_dir/"terrain.plan",region)))
    solids=geo.union_all(packed_solids(map_dir,region,models,activity))
    surface=continuous(actual.difference(solids));clear=surface.buffer(-1.04,quad_segs=3);preferred=surface.buffer(-1.30,quad_segs=3)
    boundary=geo.STRtree([geo.LineString([a,b]) for ring in geo.get_rings(geo.get_parts(preferred)) for a,b in zip(ring.coords,ring.coords[1:])])
    line=track(parts,clear,preferred,boundary,g.survey.frame,portals=False);assert line is not None
    base,at=station_samples(geo.get_coordinates(line))
    assert math.dist(base[0],start)<.02 and math.dist(base[-1],goal)<.02
    # Smooth bounded curvature while preserving the original tangent splices.
    for sigma in (3.5,4,4.5,5):
        s=sigma/(at[1]-at[0]); n=math.ceil(4*s);kernel=np.exp(-.5*(np.arange(-n,n+1)/s)**2);kernel/=kernel.sum()
        smoothed=np.column_stack([np.convolve(np.pad(base[:,j],(n,n),mode="edge"),kernel,mode="valid") for j in (0,1)])
        blend=np.minimum(1,np.minimum(at,at[-1]-at)/10).reshape(-1,1)
        road=base+(smoothed-base)*blend
        points=np.vstack([connector(pickup,start,f,f)[:-1],road,connector(goal,destination,f,f)[1:]])
        route,stations=station_samples(points)
        tang=np.gradient(route,axis=0);u=tang/np.linalg.norm(tang,axis=1)[:,None]
        envelope=np.array([rectangle(pos,d,half) for pos,d in zip(route,u)],dtype=object)
        gap=float(min(geo.distance(solids,envelope)));supported=geo.covers(actual,envelope)
        yaw=np.unwrap(np.arctan2(u[:,1],u[:,0]))
        steer=np.arctan((model["centers"][2][2]-model["centers"][0][2])*np.gradient(yaw,stations))
        if supported.all() and gap>.40 and max(abs(steer))<.55:
            # First actual adjacent curb move uses the starter's vacated
            # space. No other parked footprint may be removed.
            first=[starter[:2],pickup]
            pickupSweep=bodies(first,half)
            assert geo.covers(actual,pickupSweep).all() and min(geo.distance(solids,pickupSweep))>.4
            # This selected route crosses no controlled pedestrian signal
            # (the two local intersections are ordinary unsignalized streets).
            line=geo.LineString(route)
            for junction in routes["signals"]:
                for w in junction["walks"]:
                    loop=routes["walks"][w];path=geo.LineString(loop[:len(loop)//2+1])
                    assert not line.intersects(path),"Unexpected control: route now needs a real signal stop"
            print("Fitted actual road",names,round(stations[-1],1),"m; minimum packed solid gap",round(gap,3),
                  "peak static steer",round(max(abs(steer)),3),flush=True)
            return {"pickup":np.asarray(first).tolist(),"ride":route.round(4).tolist(),
                    "startCar":starter.tolist(),"roads":names,"metres":float(stations[-1]),
                    "dropExitPath":[drop["dropAt"],exitChoices[0]]}
    raise AssertionError("No legally fitted, body-clear compact ride route")


if __name__=="__main__":
    map_dir,plan,pack,output=map(Path,sys.argv[1:])
    mission,=read(pack)
    assert mission["id"]=="late-shift-ride"
    output.write_text(json.dumps(plan_ride(map_dir,plan,mission))+"\n")
