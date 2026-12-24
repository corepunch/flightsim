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


def parking(routes, activity, target):
    trips = routes["vehicleTrips"]
    # This is the actual swept curb destination, not a road guidance snap.
    i, = (i for i, stop in enumerate(trips["destinations"])
          if math.dist(stop["point"], target) < .02)
    incoming = [j for j in trips["journeys"] if j["destination"] == i]
    outgoing = [j for j in trips["journeys"] if j["origin"] == i]
    assert incoming and outgoing, "The bay needs both fitted ingress and egress"
    gap = min(math.dist(row[:2], target) for row in activity["parked"])
    assert gap > 6, "Static parked vehicle obstructs the quest bay"
    # Every incoming journey ends at the same actual curb-bay center.
    for j in incoming:
        points = j["points"]
        assert math.dist(points[-1], target) < .02
    points = incoming[0]["points"]
    # Take the last >=30m of the actual lane/forward parking connector.
    k = len(points) - 1
    length = 0
    while k and length < 30:
        length += math.dist(points[k], points[k-1])
        k -= 1
    assert length >= 30 and len(points[k:]) > 12
    print(f"Bay {target}: {len(incoming)} fitted ingress, {len(outgoing)} egress; "
          f"nearest static parked car {gap:.2f}m, local approach {length:.1f}m.")
    return points[k:]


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
    # The test starts already aligned in the driveway. This is not a
    # claim that the long journey or turn from West Belt has been driven.
    outer, inner = yard["access"]
    length = math.dist(outer, inner)
    yard_start = [a+(b-a)*3.5/length for a,b in zip(outer,inner)]
    assert math.dist(yard_start, first["zone"]) > first["radius"] + 10
    park = parking(routes, activity, second["zone"])
    walk = footway(routes, [second["zone"][0], second["zone"][1]+3.3], third["place"])
    output.write_text(json.dumps({"yard":[yard_start, first["zone"]],
                                  "park":park, "walk":walk})+"\n")


if __name__ == "__main__":
    main()
