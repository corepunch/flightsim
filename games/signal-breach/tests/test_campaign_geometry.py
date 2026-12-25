"""Audit gameplay cells against real compiled Q3 brush solids, not the authored rectangles."""
import json,sys
from pathlib import Path
from test_cold_return_bsp import Compiled
from cold_return_tactics import CELL,UNIT_RADIUS,swept_interval
from elevation_geometry import inspect_raised,wide_counts
GAME=Path(__file__).resolve().parents[1]
def inspect(folder):
    g=json.loads((folder/'battlefield.json').read_text())['tactics']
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
