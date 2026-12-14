"""Compile original Harbor street meshes, parcels and independent traffic cells.

Offline dependencies: Shapely 2.0.7 and NumPy 1.26.4. The game reads only JSON.
"""
import argparse
import json
import math
from pathlib import Path

import numpy as np
import shapely as geo
from shapely.geometry.polygon import orient
from shapely.ops import polygonize

DATA = Path(__file__).resolve().parents[1] / 'Data'
MARKET = np.array([48., 48.])
ANGLE = math.radians(16)
ROTATION = np.array([[math.cos(ANGLE), math.sin(ANGLE)], [-math.sin(ANGLE), math.cos(ANGLE)]])


def market(x, z):
    return tuple(np.round(MARKET + np.array([x, z]) @ ROTATION, 4))


def curve(start, end, handles):
    a, d = np.array(start), np.array(end)
    b, c = map(np.array, handles or [(a*2+d)/3, (a+2*d)/3])
    steps = math.ceil((math.dist(a,b)+math.dist(b,c)+math.dist(c,d))/2.7)
    t = np.linspace(0, 1, steps+1)[:, None]
    return (1-t)**3*a + 3*(1-t)**2*t*b + 3*(1-t)*t**2*c + t**3*d


def network():
    # Landmarks and junctions in metres. Only the old merchant square is orthogonal.
    nodes = dict(hangar=(-96,-48), apron=(-96,31), freight=(-96,124), depot=(-167,142),
                 cove=(-94,-96), strand=(-24,-107), clinic=(48,-101), bluff=(104,-106),
                 exchange=(-48,-48), inn=(0,-48), club=(48,-48), yards=(-48,0),
                 arcade=(0,0), bank=(56,0), fishmarket=(101,-22), ferry=(105,64),
                 quay=(109,94), circus=(48,48), gardens=(-35,66), orchard=(-18,141),
                 hillside=(29,114), ridge=(97,158), westGate=(-750,16), southGate=(-77,375),
                 northPark=(179,-64), island=(179,0), southPark=(179,64),
                 eastBank=(290,0), eastGate=(750,102), valley=(427,54), upland=(299,375))
    links, lines = [], []

    def road(name, start, end, *handles, surface='street', via=()):
        legs = [(nodes[start], handles)] + list(via)
        vertices = [p for p,_ in legs] + [nodes[end]]
        pts = [curve(p,q,h)[:-1] for (p,h),q in zip(legs,vertices[1:])]
        points = np.vstack([*pts, nodes[end]]).round(4)
        if surface == 'street':
            lines.append(geo.LineString(points))
        dist = np.r_[0, np.cumsum(np.linalg.norm(np.diff(points,axis=0),axis=1))]
        run = np.minimum(dist, dist[-1]-dist)
        ramp = np.clip((run-12)/42,0,1) if surface == 'bridge' else np.zeros(len(dist))
        heights = .02 + 1.65*ramp*ramp*(3-2*ramp) if surface != 'street' else ramp
        samples = [[x,z,round(y,4),int(surface=='bridge' and r >= 8)]
                   for (x,z),y,r in zip(points,heights,run)]
        links.append(dict(id=name, **{'from':start}, to=end, surface=surface, width=11, samples=samples))

    # The crescent follows the strand. The jetty access forks off at an angle.
    road('slipway','hangar','cove',(-96,-65),(-99,-81))
    road('strandWest','cove','strand',(-73,-98),(-56,-116))
    road('strandEast','strand','clinic',(-5,-102),(24,-94))
    road('marine','clinic','bluff',(67,-107),(80,-111))
    road('customs','strand','exchange',(-25,-85),(-48,-75))
    road('sweeney','clinic','club')
    road('cliff','bluff','fishmarket',(104,-69),(86,-51))
    road('netmakers','club','fishmarket',(69,-48),(79,-30))
    road('terminal','hangar','exchange')
    road('mercer','exchange','inn')
    road('innRow','inn','club')
    road('oldYard','exchange','yards')
    road('arcade','inn','arcade')
    road('shops','yards','arcade')
    road('theatre','arcade','bank',(23,0),(39,0))
    road('clubRow','club','bank',(48,-27),(60,-18))
    road('airport','hangar','apron')
    road('apronRoad','apron','freight')
    road('workers','apron','yards',(-75,17),(-69,3))
    road('green','yards','gardens',(-48,26),(-23,40))
    road('grove','apron','gardens',(-73,35),(-60,67))
    road('mill','gardens','orchard',(-47,91),(-41,129))
    road('freightRoad','freight','orchard',(-70,117),(-45,129))
    road('orchardHill','orchard','hillside',(3,148),(20,137))
    road('quarry','gardens','hillside',(-14,62),(4,95))
    road('bankHill','bank','circus',(57,5),(59,8),
         via=[(market(0,-33),())])
    road('marketWest','arcade','circus',(0,22),(3,35),
         via=[(market(-33,0),())])
    road('marketEast','circus','ferry',market(16,0),market(37,0))
    road('southHill','circus','hillside',market(0,22),market(0,44))
    road('promenade','fishmarket','ferry',(117,8),(101,34))
    road('port','ferry','quay')
    road('bypass','hillside','quay',(59,103),(76,125))
    road('terraces','hillside','ridge',(36,146),(74,173))
    road('rim','quay','ridge',(118,119),(104,135))

    # The airport approach passes the end of the runway. Trunks continue to
    # the next cells. They do not close a face around the detailed district.
    road('cargo','depot','freight',(-141,133),(-128,129),surface='avenue')
    road('western','westGate','depot',(-578,32),(-392,226),surface='avenue')
    road('inland','orchard','southGate',(24,211),(-123,262),surface='avenue')
    road('headland','bluff','northPark',(104,-134),(107,-157),surface='bridge',
         via=[((133,-157),((174,-157),(179,-116)))])
    road('parkNorth','northPark','island',(179,-31),(182,-25),surface='avenue')
    road('parkSouth','island','southPark',(176,25),(179,31),surface='avenue')
    road('breakwater','southPark','quay',(179,103),(168,129),surface='bridge',
         via=[((147,129),((129,129),(125,106)))])
    road('estuary','island','eastBank',surface='bridge')
    road('coastHighway','eastBank','valley',(346,0),(372,28),surface='avenue')
    road('eastern','valley','eastGate',(551,101),(618,32),surface='avenue')
    road('valleyRoad','valley','upland',(436,191),(290,193),surface='avenue')

    circuits = [
        ['strandWest','customs','-terminal','slipway'],
        ['strandEast','sweeney','-innRow','-mercer','-customs'],
        ['terminal','oldYard','-workers','-airport'],
        ['bankHill','southHill','-quarry','-green','-oldYard','mercer','innRow','clubRow'],
        ['headland','parkNorth','parkSouth','breakwater','-port','-promenade','-cliff'],
    ]
    return nodes, links, list(polygonize(lines)), circuits


def promenade():
    # Footways connect the boulevard to the two landing approaches. They
    # appear in the surface file only and never become routing shortcuts.
    paths = [
        ((-94,-101.5),(-78,-117),(-55,-119),(-24,-117)),
        ((-24,-117),(9,-115),(64,-118),(99,-117)),
        ((-24,-112.5),(-22,-114),(-19,-116),(-14,-116.6)),
        ((48,-106.5),(48,-112),(45,-114),(39,-116.8)),
        ((-9,-116),(-9,-117),(-9,-119),(-9,-120)),
        ((86,-117),(86,-118),(86,-119),(86,-120)),
        ((108,-105),(122,-91),(115,-52),(115,-20)),
        ((115,-20),(115,11),(121,66),(111,90)),
        ((106,-22),(110,-22),(112,-21),(115,-20)),
        ((108,64),(110,64),(113,65),(116,65)),
    ]
    return [curve(a,d,(b,c)).round(4).tolist() for a,b,c,d in paths]


def verge(links, walks):
    roadway = geo.MultiLineString([[p[:2] for p in edge['samples']] for edge in links])
    paths = geo.MultiLineString(walks)
    trees = []
    for edge in links:
        if edge['id'] not in ('strandWest','strandEast','marine','cliff','promenade','port'):
            continue
        line = geo.LineString([p[:2] for p in edge['samples']])
        points,_,inward = frames(line,np.arange(7,line.length,7.8),1)
        for anchor,n in zip(points,inward):
            for setback in (7.2,8.5,10,12):
                p = (anchor-setback*n).round(3)
                if p[1] < -118 or p[0] > 118 or abs(p[0])<4:
                    continue
                if roadway.distance(geo.Point(p))>6.6 and paths.distance(geo.Point(p))>2.25:
                    trees.append(p.tolist())
                    break
    # Short windbreaks along the inland approaches. Keep the runway open.
    for x,z in [(-143,-55),(-166,38),(-205,124),(-188,156),(-65,148),(-29,172),
                (49,167),(106,181),(289,-36),(319,25),(283,89)]:
        for dx,dz in [(-7,1),(-2,-3),(1,4),(4,0),(9,2)]:
            p = [x+dx,z+dz]
            if roadway.distance(geo.Point(p))>10:
                trees.append(p)
    return trees


def navigation(nodes, links, circuits):
    # The local origin lies on the seam between columns 3 and 4, midway
    # down row 3. Shared nodes have a single owner even on the boundary.
    def cell(p):
        col, row = math.floor(p[0]/750)+4, math.floor((p[1]+375)/750)+3
        return 8*min(row,3)+min(col,4)

    cells = {i:dict(version=1,cell=i,nodes={},edges=[],circuits=[]) for i in [27,28]}
    for name,p in nodes.items():
        cells[cell(p)]['nodes'][name] = p
    owners = {}
    for link in links:
        edge = {k:link[k] for k in ('id','from','to','width')}
        edge['points'] = [p[:2] for p in link['samples']]
        owner = cells[cell(nodes[edge['from']])]
        owners[edge['id']] = owner
        owner['edges'].append(edge)
    for route in circuits:
        owners[route[0]]['circuits'].append(route)
    return cells


def ring(polygon):
    return np.array(orient(polygon,sign=1).exterior.coords[:-1]).round(4)


def triangulate(points):
    # Clip ears to preserve concave corners and all boundary vertices.
    pending = list(range(len(points)))
    def side(a,b,p):
        u,v = points[b]-points[a], p-points[a]
        return u[0]*v[...,1]-u[1]*v[...,0]
    while len(pending) > 3:
        for i,b in enumerate(pending):
            a,c = pending[i-1], pending[(i+1)%len(pending)]
            if side(a,b,points[c]) < 1e-7:
                continue
            other = points[[j for j in pending if j not in (a,b,c)]]
            if np.any((side(a,b,other)>=0) & (side(b,c,other)>=0) & (side(c,a,other)>=0)):
                continue
            yield [a,b,c]
            pending.pop(i)
            break
        else:
            raise ValueError('Non-simple curb')
    yield pending


def parcels(faces):
    blocks = []
    for face in faces:
        # Keep a generous turn at intersections and a clear ring around the island.
        poly = face.buffer(-5.5,join_style='mitre').difference(geo.Point(MARKET).buffer(10.3))
        poly = poly.buffer(-2.45).buffer(2.45,quad_segs=4).simplify(.065)
        outline = ring(poly)
        edges = np.roll(outline,-1,axis=0)-outline
        normal = edges[:,::-1]*[-1,1]/np.linalg.norm(edges,axis=1)[:,None]
        prev = np.roll(normal,1,axis=0)
        inner = np.round(outline+.14*(prev+normal)/(1+(prev*normal).sum(axis=1)[:,None]),4)
        assert geo.Polygon(inner).is_valid
        mercer = face.contains(geo.Point(-24,-24))
        walk = ring(poly.buffer(-(.99 if mercer else 1.68)).simplify(.12))
        blocks.append(dict(outline=outline.tolist(),inner=inner.tolist(),walk=walk.tolist(),
                           triangles=list(triangulate(inner)),plantings=[],furniture=[]))
    return blocks


def frames(line, distances, radius):
    # The chord spans a whole facade. A tangent at one point can bury the
    # ends of a long warehouse in the pavement on the outside of a bend.
    def sample(d):
        return geo.get_coordinates(geo.line_interpolate_point(line, d % line.length))
    along = sample(distances+radius)-sample(distances-radius)
    along /= np.linalg.norm(along,axis=1)[:,None]
    return sample(distances), along, along[:,::-1]*[-1,1]


def lots(blocks, district):
    catalog = {x['id']:x for x in json.loads((DATA/'buildings.json').read_text())['definitions']}
    tenants = {x['placementID']:x for x in district['businesses']}
    placements = {p['placementID']:p for p in district['placements']}
    polygons = [geo.Polygon(b['outline']) for b in blocks]
    spaces = [p.buffer(-2.5) for p in polygons]
    for space in spaces:
        geo.prepare(space)
    occupied = [[] for _ in blocks]

    def assign(key, position, yaw, front):
        p = placements[key]
        p.update(x=round(float(position[0]),4),z=round(float(position[1]),4),
                 yaw=round(float(yaw),7),frontage=front)
        model = catalog[p['definitionID']]
        c,s = math.cos(yaw),math.sin(yaw)
        box = np.array([[-1,-1],[1,-1],[1,1],[-1,1]])*[model['width']/2,model['depth']/2]
        shape = geo.Polygon(position + box @ [[c,-s],[s,c]])
        i = next(i for i,area in enumerate(polygons) if area.contains(geo.Point(position)))
        gap = polygons[i].exterior.distance(shape)
        if gap < 1.81 or not polygons[i].contains(shape):
            raise ValueError((key,position,'curb clearance',gap))
        if any(other.distance(shape)<1.81 for other in occupied[i]):
            raise ValueError((key,position,'overlap'))
        occupied[i].append(shape)

    # These addresses are tied to the bespoke arcade and bank forecourt.
    anchors = {'r1c1.corner':(-14.8,-14.8,0),'r1c1.east-office':(-32,-17.8,3),
               'r1c1.south-shop':(-14.05,-31.8,1),'r1c1.south-office':(-30.85,-34.7,2),
               'r1c2.corner':(14.8,-14.8,0),'r1c2.east-shop':(32,-14.1,0),
               'r0c3.corner':(62.8,-81.2,3)}
    for key,(x,z,side) in anchors.items():
        assign(key,np.array([x,z]),0,side)
    corners = {'r2c2.east-office':(-15.8,-17.3,1),'r2c3.rear-warehouse':(20.3,-13.8,0),
               'r3c2.house-0-2':(-13.1,14.1,2),'r3c3.freight-hall':(24,16.3,3)}
    for key,(x,z,side) in corners.items():
        assign(key,np.array(market(x,z)),-ANGLE,side)
    plaza = next(i for i,p in enumerate(polygons) if p.contains(geo.Point(22,-30)))
    occupied[plaza].append(geo.box(6,-43,44,-25))

    # Business districts have preferred locations. All other models are
    # packed along the available frontage, longest and deepest first.
    targets = {'maris':(26,-85),'redClaw':(-32,-91),'tideway':(-12,-90),
               'palmCourt':(88,5),'luna':(73,-83),'bay':(90,-70)}
    def priority(key):
        m = catalog[placements[key]['definitionID']]
        sign = tenants.get(key,{}).get('sign')
        return (sign is None,-m['width']*m['depth'],key)

    for key in sorted(placements.keys()-anchors.keys()-corners.keys(),key=priority):
        p = placements[key]
        m = catalog[p['definitionID']]
        tenant = tenants.get(key,{})
        sign = tenant.get('sign')
        sides = tenant.get('signSides') or [j for j in (0,1,2,3) if j!=p.get('muralSide')]
        side = min(sides,key=lambda j: (m['width'] if j%2 else m['depth']))
        width,depth = m['width'],m['depth']
        if side%2:
            width,depth = depth,width
        target = targets.get(sign)
        best = None
        for i,poly in enumerate(polygons):
            if i==plaza or poly.contains(geo.Point(-24,-24)):
                continue
            if target and poly.distance(geo.Point(target))>90:
                continue
            line = poly.exterior
            pts,tangent,inward = frames(line,np.arange(0,line.length,.86),width/2)
            along,across = tangent*width/2,inward*depth/2
            corners2d = np.stack([-along-across,along-across,along+across,-along+across],axis=1)
            for setback in (3.15,4.6,6.4):
                center = pts + inward*(setback+depth/2)
                rect = geo.polygons(center[:,None,:]+corners2d)
                valid = geo.contains(spaces[i],rect)
                if sign:
                    bounds = geo.bounds(rect)
                    valid &= (bounds[:,1] < -80) | (bounds[:,2] > 80)
                indices = np.flatnonzero(valid)
                for other in occupied[i]:
                    indices = indices[~geo.dwithin(rect[indices],other,1.85)]
                if not len(indices):
                    continue
                score = np.full(len(indices),setback*3)
                if target:
                    score += np.linalg.norm(center[indices]-target,axis=1)
                else:
                    # Prefer active street walls and distribute them across blocks.
                    score += 100*sum(q.area for q in occupied[i])/poly.area
                    score += np.linalg.norm(center[indices],axis=1)*.025
                    score += np.minimum(np.abs(inward[indices]).min(axis=1)*-5,0)
                j = np.argmin(score)
                if best is None or score[j] < best[0]:
                    ix = indices[j]
                    yaw = math.atan2(*-inward[ix])-side*math.pi/2
                    best = score[j],center[ix],math.remainder(yaw,math.tau)
        if best is None:
            raise ValueError('No street frontage for '+key)
        assign(key,best[1],best[2],side)


def streetscape(blocks):
    styles = ['pierBench','transitBench','bench','transitBench','pierBench','bench','transitBench']
    reserved = geo.MultiPoint([(42,-41),(54.7,-88),(6.6,4),(3,-35),(39,-40),(42,3),(8,-35)])
    for i,block in enumerate(blocks):
        poly = geo.Polygon(block['outline'])
        if poly.contains(geo.Point(-24,-24)):
            continue  # Mercer has a hand-authored street kit.
        line = poly.exterior
        distances = np.linspace(0,line.length,int(line.length/7),endpoint=False)
        points,tangents,normals = frames(line,distances,1.3)
        walk = geo.LinearRing(block['walk'])
        seated = planted = False
        for j,(pt,t,n) in enumerate(zip(points,tangents,normals)):
            yaw = round(math.atan2(*-n),6)
            def at(x=0,z=.55):
                return np.round(pt+t*x+n*z,4)
            if reserved.distance(geo.Point(pt))<4 or math.dist(pt,MARKET)<13:
                continue
            if any(not poly.contains(geo.Point(at(x,.19))) or
                   walk.distance(geo.Point(at(x,.6))) < .92 for x in (-1.6,0,1.6)):
                continue
            def prop(kind,w,d,x=0):
                block['furniture'].append(dict(kind=kind,center=at(x).tolist(),half=[w,d],yaw=yaw))
            def plant(kind,x):
                x,z = at(x,.72)
                seed = 10000+i*1000+len(block['plantings'])
                block['plantings'].append(dict(kind=kind,x=x,z=z,seed=seed))
            if styles and not seated and j%4 == 1:
                style = styles.pop(0)
                prop(style,.92,.31,-.5)
                prop('pierBin' if style=='pierBench' else 'bin',.29,.29,1.12)
                seated = True
            elif j%5 == 0:
                prop('lamp',.18,.18)
            elif j%5 == 2:
                plant('tree',0)
            elif j%5 == 4 and not planted:
                for x in (-1.12,0,1.12):
                    plant('bush',x)
                planted = True
            elif j%7 == 3:
                prop('meter',.13,.1)
            elif j%11 == 1:
                prop('phone' if i%2 else 'news',.29,.24)
            elif j%9 == 6:
                prop('hydrant',.29,.21)
    assert not styles


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check',action='store_true')
    args = parser.parse_args()
    nodes,links,faces,circuits = network()
    cells = navigation(nodes,links,circuits)
    blocks = parcels(faces)
    district = json.loads((DATA/'district.json').read_text())
    lots(blocks,district)
    streetscape(blocks)
    walks = promenade()
    roads = dict(version=2,cells=list(cells),nodes=nodes,continuous=['northPark','southPark','eastBank'],
                 links=links,blocks=blocks,walks=walks,verge=verge(links,walks))
    outputs = {'roads.json':roads,'district.json':district}
    outputs.update({f'Traffic/nodes{i}.json':cell for i,cell in cells.items()})
    for name,doc in outputs.items():
        path = DATA/name
        if name == 'district.json':
            body = json.dumps(doc,indent=2,ensure_ascii=False)
        else:
            body = json.dumps(doc,separators=(',',':')).replace('{"id":','\n    {"id":').replace('{"outline":','\n    {"outline":')
        if args.check:
            if path.read_text()!=body+'\n':
                raise SystemExit(f'Stale {name}, run Tools/build_roads.py')
        else:
            path.parent.mkdir(exist_ok=True)
            path.write_text(body+'\n')
    print(len(blocks),'blocks,',len(links),'roads,',len(cells),'navigation cells,',len(circuits),'circuits')


if __name__ == '__main__':
    main()
