"""Re-derive Salt Air's local parking and pedestrian acceptance fixtures.

Only uses the actual cooked map (no generated world, no copied route indices).
Outputs ephemeral JSON for SaltAirReview. This proves route connectivity and
the existence of the cooked compact-car parking approach, not runtime driving.
"""
import base64
import heapq
import json
import math
from pathlib import Path
import struct
import sys
import zlib


def read(path):
    return json.loads(path.read_text())


def parked_separation(routes, point):
    """Conservative separating-axis gap to actual moving road-user rectangles.

    The authored stall may not be a local trip destination, but a neighboring
    departure could still cut into it. Check every sampled nearby route
    (including buses), not just center distances. Samples are <=.25m apart;
    require >.25m of positive overlap-axis separation.
    """
    def dot(a,b):
        return sum(x*y for x,y in zip(a,b))
    def separation(center, u, half):
        v=(-u[1],u[0])
        delta=(center[0]-point[0],center[1]-point[1])
        return max(abs(dot(delta,a)) - 2.18*abs(a[0]) - .99*abs(a[1])
                   - half[1]*abs(dot(u,a)) - half[0]*abs(dot(v,a))
                   for a in ((1,0),(0,1),u,v))
    groups=((routes["flows"],(1.20,3.8)),
            (routes["vehicleTrips"]["journeys"],(.99,2.18)),
            (routes.get("busServices",[]),(1.33,4.29)))
    best=math.inf
    count=0
    for rows, half in groups:
        for route in rows:
            found=False
            for a,b in zip(route["points"],route["points"][1:]):
                if min(math.dist(a,point),math.dist(b,point)) > 25:
                    continue
                span=math.dist(a,b)
                if span<1e-6:
                    continue
                found=True
                u=((b[0]-a[0])/span,(b[1]-a[1])/span)
                n=math.ceil(span/.25)
                for k in range(n+1):
                    center=(a[0]+(b[0]-a[0])*k/n,a[1]+(b[1]-a[1])*k/n)
                    best=min(best,separation(center,u,half))
            count+=found
    assert count and best>.25, f"Player parking intersects actual traffic route ({best:.3f}m)"
    print(f"Parked compact envelope vs {count} nearby scheduled routes: min SAT gap {best:.3f}m.")


def parking(routes, activity, source, target):
    """Regenerate the unassigned public curb bay from actual road/traffic."""
    trips = routes["vehicleTrips"]
    # Garden East is a 180m section, with the cooker retaining 148m of
    # parking beyond the 16m setbacks. This is the exact public stall
    # center on the same curb pitch as the occupied slots on the other side.
    road, = (r for r in source["roads"] if r["name"]=="Garden East")
    profile=source["profiles"][road["profile"]]
    a,b=road["points"][-2:]
    assert profile["parking"] and a[1]==b[1] and a[0]<b[0]
    span=b[0]-a[0]-32
    n=int(span/6.3)
    pitch=span/n
    assert min(abs(target[0]-(a[0]+16+(i+.5)*pitch)) for i in range(n)) < .02
    assert abs(target[1]-(a[1]+profile["width"]/2-1.3)) < .02
    gap = min(math.dist(row[:2], target) for row in activity["parked"])
    assert gap > 6, "Static parked vehicle obstructs the quest bay"
    assert all(math.dist(stop["point"],target)>10 for stop in trips["destinations"]), "Quest bay must not reserve a commuter's own stop"
    parked_separation(routes,target)
    # Determine the actual eastbound lane from nearby incoming/departing
    # journeys, then build the same forward tangent connector as the cooker.
    origin_x = target[0]-17
    candidates=[]
    for route in trips["journeys"]:
        p=route["points"]
        for a,b in zip(p,p[1:]):
            if a[0]<=origin_x<=b[0] and b[0]-a[0]>1 and abs(b[1]-a[1])<.01 and -4< a[1]-target[1]<-1.6:
                candidates.append(a[1])
    assert candidates and max(candidates)-min(candidates)<.05
    lane_z=candidates[0]
    start=(origin_x,lane_z)
    span=math.dist(start,target)
    reach=max(1.,span*.38)
    a=(start[0]+reach,start[1]);b=(target[0]-reach,target[1])
    count=max(12,math.ceil(span/.48)+1)
    curve=[]
    for i in range(count):
        t=i/(count-1);q=1-t
        curve.append([q**3*start[j]+3*q*q*t*a[j]+3*q*t*t*b[j]+t**3*target[j] for j in (0,1)])
    # Native review validates the actual body continuously against the
    # recooked colliders. Packed static swept proof separately documented.
    prefix=[[start[0]-d,lane_z] for d in (16,12,8,4)]
    print(f"Unassigned public bay {target}: nearest static parked {gap:.2f}m, actual lane z={lane_z}, 33m local approach.")
    return [*prefix,*curve]


def footway(routes, start, target):
    packed = zlib.decompress(base64.b64decode(routes["pedestrians"]["packed"]), -15)
    magic, n, edges, places = struct.unpack_from("<4sIII", packed)
    assert magic == b"PWN1" and len(packed) == 16 + 8*n + 13*edges + 5*places
    nodes = list(struct.iter_unpack("<ff", packed[16:16+8*n]))
    adj = [[] for _ in nodes]
    for a, b, crossing, flags in struct.iter_unpack("<IIiB", packed[16+8*n:16+8*n+13*edges]):
        # A crossing edge may encode multiple samples. Use the actual walk
        # patrol geometry rather than pretending it is a straight line.
        path = [nodes[a], nodes[b]]
        if crossing >= 0:
            row = routes["walks"][crossing]
            path = row[:len(row)//2+1]
            if math.dist(path[0], nodes[a]) > .2:
                path.reverse()
            assert math.dist(path[0], nodes[a])+math.dist(path[-1], nodes[b]) < .4
        cost = sum(math.dist(x,y) for x,y in zip(path,path[1:]))
        adj[a].append((b, crossing, cost))
        adj[b].append((a, crossing, cost))
    src = min(range(n), key=lambda i: math.dist(nodes[i], start))
    dst = min(range(n), key=lambda i: math.dist(nodes[i], target))
    assert math.dist(nodes[src], start) < 4 and math.dist(nodes[dst], target) < .2
    distance = {src: 0}
    prev = {}
    queue = [(0, src)]
    while queue:
        cost, a = heapq.heappop(queue)
        if cost != distance[a]:
            continue
        if a == dst:
            break
        for b, cross, length in adj[a]:
            new = cost + length
            if new < distance.get(b, math.inf):
                distance[b] = new
                prev[b] = (a, cross)
                heapq.heappush(queue, (new, b))
    edges_path = []
    a = dst
    while a != src:
        b, crossing = prev[a]
        edges_path.append((b, a, crossing))
        a = b
    edges_path.reverse()
    steps = [{"point": nodes[src]}]
    count = 0
    for a, b, cross in edges_path:
        if cross >= 0:
            count += 1
            row = routes["walks"][cross]
            path = row[:len(row)//2+1]
            if math.dist(path[0], nodes[a]) > .2:
                path.reverse()
            steps.extend({"point": p, **({"crossing": cross} if i == 1 else {})}
                         for i,p in enumerate(path[1:], 1))
        else:
            steps.append({"point": nodes[b]})
    assert count > 0, "Expected a real marked crossing, not crossing via a shortcut"
    print(f"Pedestrian route {distance[dst]:.1f}m, {len(steps)} samples, {count} marked crossing(s).")
    return steps


def yard_approach(routes, yard, target):
    """Continue an actual directed lane into the authored private driveway."""
    outer, inner = yard["access"]
    span = math.dist(outer, inner)
    inward = tuple((b-a)/span for a,b in zip(outer,inner))
    forward = (inward[1],-inward[0])  # this driveway is a right turn
    # Straight approach, exact legal direction and same lane as cooked.
    dot = lambda a,b: sum(x*y for x,y in zip(a,b))
    sub = lambda a,b: tuple(x-y for x,y in zip(a,b))
    candidates = []
    for flow in routes["flows"]:
        p = flow["points"]
        for k in range(1,len(p)-1):
            delta = sub(p[k+1],p[k])
            if not 1e-4 < math.hypot(*delta):
                continue
            if dot(delta,forward)/math.hypot(*delta) < .999:
                continue
            # Only the legal road direction, close to the actual driveway.
            along = dot(sub(p[k],outer),forward)
            lateral = dot(sub(p[k],outer),inward)
            if abs(along)>8 or not -8<lateral<0:
                continue
            samples=p[max(0,k-8):k+8]
            if len(samples)<12 or max(abs(dot(sub(q,p[k]),inward)) for q in samples)>.01:
                continue
            if min(dot(sub(q,p[k]),forward) for q in samples)>-24:
                continue
            candidates.append((-lateral,abs(along),p,k))
    assert candidates, "No actual same-direction lane for yard-01"
    _,_,p,k = min(candidates,key=lambda row:row[:2])
    # Exact lane station aligned with the driveway's centerline.
    cross = tuple(x-dot(sub(p[k],outer),forward)*v for x,v in zip(p[k],forward))
    radius=4.5
    add=lambda p,v,t: tuple(a+t*b for a,b in zip(p,v))
    turn_start=add(cross,forward,-radius)
    # Continuous lane to circular tangent, then straight on private path.
    usable=[q for q in p[:k+1] if -35<dot(sub(q,turn_start),forward)<-.10
            and abs(dot(sub(q,cross),inward))<.01]
    assert usable
    arc=[add(add(turn_start,forward,radius*math.sin(i*math.pi/2/32)),inward,
             radius*(1-math.cos(i*math.pi/2/32))) for i in range(33)]
    assert abs(dot(sub(target,arc[-1]),forward))<.02 and dot(sub(target,arc[-1]),inward)>5
    path=[*usable,*arc,target]
    assert math.dist(path[0],turn_start)>20
    print(f"Yard approach from actual right-turn lane, start {path[0]}, r={radius}m")
    return path


def main():
    directory, source, pack, output = map(Path, sys.argv[1:])
    routes = read(directory/"routes.json")
    activity = read(directory/"activity.json")
    layout = read(directory/"layout.json")
    mission, = read(pack)
    assert mission["id"] == "salt-air"
    first, second, third = mission["steps"]
    assert [s["kind"] for s in mission["steps"]] == ["arrive", "arrive", "talk"]
    assert all(s["requireVehicle"] and s["stop"] for s in (first, second))
    assert third["target"] == "walker-150" and 150 in routes["pedestrians"]["reservedWalks"]
    assert "yard-01" in layout["industrialYards"]
    yard, = [y for y in read(source)["industrialYards"] if y["id"] == "yard-01"]
    print("Work-yard gate access", yard["access"])
    yard_path = yard_approach(routes, yard, first["zone"])
    park = parking(routes, activity, read(source), second["zone"])
    walk = footway(routes, [second["zone"][0], second["zone"][1]+3.3], third["place"])
    output.write_text(json.dumps({"yard":yard_path,
                                  "park":park, "walk":walk})+"\n")


if __name__ == "__main__":
    main()
