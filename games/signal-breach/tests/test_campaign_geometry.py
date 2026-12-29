"""Audit gameplay cells against real compiled Q3 brush solids, not the authored rectangles."""
import json
from collections import defaultdict,deque
from pathlib import Path
from test_cold_return_bsp import Compiled
from cold_return_tactics import CELL,UNIT_RADIUS,swept_interval
from elevation_geometry import inspect_raised,legal_edges,wide_counts
GAME=Path(__file__).resolve().parents[1]
def inspect_habitat(folder,field,g,b,ground):
    # Both choices reach the coupler on their own and return through the
    # same physically supported edges. One branch cannot certify the other.
    start,end=tuple(g['destinations'][0][:2]),tuple(g['destinations'][1][:2])
    graph=defaultdict(list)
    for a,z in legal_edges(g):
        graph[a].append(z);graph[z].append(a)

    def visit(origin,blocked):
        seen={origin};pending=deque([origin])
        while pending:
            for cell in graph[pending.popleft()]:
                if cell not in seen and not blocked(cell):
                    seen.add(cell);pending.append(cell)
        return seen

    def sun(cell):
        return 25<=cell[0]<=36 and ground.height(cell)>1
    def water(cell):
        return 24<=cell[0]<=39 and cell[1]>=39
    for target,blocked in (((29,22),water),((30,43),sun)):
        assert {target,end}<=visit(start,blocked) and {target,start}<=visit(end,blocked)
    for goal,action in zip(g['destinations'],g['objectives']):
        p=tuple(goal[:2])
        assert len(graph[p])>=2,(goal,'single access point')
        if action['kind']=='use':
            x,z=p
            assert g['tiles'][z*g['width']+x+1]=='C'

    events=json.loads((folder/'world-events.json').read_text())
    [door]=events['doors']
    x,z,nx,nz,half=field['route']['gates'][door['gate']]
    assert (nx,nz)==(1,0) and door['baseMM']==0
    assert door['baseMM']+door['heightMM']+door['travelMM'][1]<0
    drawn=[bounds for name,bounds in b.solid if not name.startswith('depot/_')]
    def solid(x,y,z):
        return any(a-.012<=x<=A+.012 and c-.012<=z<=C+.012 and l-.012<=y<=L+.012
                   for a,l,c,A,L,C in drawn)
    for offset in (-half+.10,0,half-.10):
        assert solid(x,2.50,z+offset) and not solid(x,1.26,z+offset)
    for offset in (-half-.045,half+.045):
        assert solid(x,1.26,z+offset)
    assert any({'open':door['name']} in target['actions'] for target in events['targets'])

    marines={tuple(unit[:3]) for unit in g['units'] if not unit[3]}
    goals=set(map(tuple,g['destinations']))
    vent_cells=set()
    for wave in events['waves']:
        [cell]=g['encounters'][wave['encounter']]
        p=tuple(cell[:2]);X,Z=ground.world(p);y=ground.height(p)
        assert tuple(cell) not in goals|marines|vent_cells and len(graph[p])>=2
        vent_cells.add(tuple(cell))
        # Open niche inside a cell boundary and an actual solid stop
        # behind it. Ordinary flat wall surfaces cannot pass this probe.
        vents=[(dx,dz) for dx,dz in ((1,0),(-1,0),(0,1),(0,-1))
               if not solid(X+.95*dx,y+.60,Z+.95*dz)
               and solid(X+1.55*dx,y+.60,Z+1.55*dz)]
        assert len(vents)==1,(p,'missing or ambiguous duct backstop',vents)
    print(f'{folder.name}: both branches and returns, three protected consoles, backed shelter frame and {len(vent_cells)} bounded duct mouths')

def inspect(folder):
    field=json.loads((folder/'battlefield.json').read_text());g=field['tactics']
    b=Compiled(folder/(folder.name+'.bsp'));w,h=g['width'],g['height'];ox,oz=g['origin']
    if 'elevation' in g:
        ground,cells,edges,stairs,failures=inspect_raised(g,b)
        assert not failures,(folder.name,failures[:10])
        # Every authored cover center must still have real low collision above
        # its *own* physical floor; high clips cannot masquerade as low cover.
        for i,t in enumerate(g['tiles']):
            x,z=i%w,i//w;p=x,z;X,Z=ground.world(p);height=ground.height(p)
            hits=[(y,Y) for _,(a,y,c,A,Y,C),terrain in ground.bins[p] if a<X<A and c<Z<C and not terrain]
            if t=='C':
                assert any(y<=height+.3<=Y for y,Y in hits) and not any(y<height+1.26<Y for y,Y in hits),(folder.name,p,'bad elevated cover')
            elif t=='~':
                supports=[Y for _,(a,y,c,A,Y,C),_ in ground.bins[p] if a<X<A and c<Z<C]
                assert any(Y<-.6 for Y in supports) and not any(abs(Y-height)<.02 for Y in supports),(folder.name,p,'unphysical gap')
        if folder.name=='outer-habitat':inspect_habitat(folder,field,g,b,ground)
        print(f'{folder.name}: actual {cells} raised floor centers, {edges} clear legal edges, {stairs} real stair traversals')
        for side in (2,3):
            fits,sweeps,rejected,legal,adj=wide_counts(g,b,side)
            print(f'{folder.name}: {side}x{side} closed hull: {fits} valid anchors, {sweeps} directed sweeps, {rejected} rejected floor anchors')
            if side==2 and 'titan' in g.get('roles',[]):
                anchor=tuple(g['units'][g['roles'].index('titan')][:2])
                assert anchor in legal and adj[anchor],(folder.name,anchor,'Titan spawn cannot physically move')
        return
    tiles=g['tiles'];boxes=[(x,z,X,Z,y,Y) for _,(x,y,z,X,Y,Z) in b.solid]
    floors={(x,z) for z in range(h) for x in range(w) if tiles[z*w+x] in '.E'}
    # Broadphase same compiled boxes into a cell index. Negative and positive
    # floor/cover comparisons detect a second, disagreeing geometry source.
    from collections import defaultdict
    import math
    buckets=defaultdict(list)
    for box in boxes:
        x,z,X,Z,y,Y=box
        for i in range(math.floor((x-ox)/CELL)-1,math.ceil((X-ox)/CELL)+2):
            for j in range(math.floor((z-oz)/CELL)-1,math.ceil((Z-oz)/CELL)+2):buckets[i,j].append(box)
    pairs=0;walls=0;low=0
    for z in range(h):
        for x in range(w):
            t=tiles[z*w+x];px,pz=ox+x*CELL,oz+z*CELL;local=buckets[x,z]
            under=[(a,b,c,d,y,Y) for a,b,c,d,y,Y in local if a<px<c and b<pz<d]
            if t in '.EC':assert any(y<0 and abs(Y)<1e-3 for a,b,c,d,y,Y in under),(folder.name,(x,z),'no floor')
            if t=='~':
                assert any(Y<-.6 for a,b,c,d,y,Y in under) and not any(abs(Y)<.02 for a,b,c,d,y,Y in under),(folder.name,(x,z),'not a recessed gap')
            chest=any(y<1.26<Y for a,b,c,d,y,Y in under)
            if t=='#':assert chest,(folder.name,x,z,'missing wall');walls+=1
            if t=='C':
                assert not chest and any(y<.3<Y for a,b,c,d,y,Y in under),(folder.name,x,z,'bad cover');low+=1
            if (x,z) not in floors:continue
            assert not chest,(folder.name,(x,z),'occupied walkable cell')
            for dx,dz in ((1,0),(0,1),(1,1),(1,-1)):
                q=(x+dx,z+dz)
                if q not in floors or dx and dz and ((x+dx,z) not in floors or (x,z+dz) not in floors):continue
                end=(px+CELL*dx,pz+CELL*dz)
                for a,b,c,d,y,Y in local:
                    if y>=1.82 or Y<=.02:continue
                    interval=swept_interval((px,pz),end,(a,b,c,d),UNIT_RADIUS)
                    assert interval is None,(folder.name,(x,z),q,'blocked hull',interval)
                pairs+=1
    assert pairs and walls
    print(f'{folder.name}: floor centers={len(floors)}, clear hull transitions={pairs}, solid walls={walls}, low cover={low}')
if __name__=='__main__':
    levels=json.loads((GAME/'environment/levels.json').read_text())['levels'][2:]
    for l in levels:inspect(GAME/'environment'/l['id'])
