"""Independent closed-IBSP terrain audit, using the actual axial brush planes.

A terrain support is a brush extending from below the original subfloor to
one of the bounded walkable heights, or one of its physical 15cm stair treads.
Every crossing is checked at the exact X/Z boundary parameters of the real
support/expanded obstruction boxes and the open intervals between them.
"""
from collections import defaultdict,deque
from math import floor,ceil,hypot
CELL=1.5
MAX_STEP=3
MAX_H=8
from cold_return_tactics import UNIT_RADIUS
HSTEP=.15
EPS=.012  # q3 unit rounding, never a full rise
DIRECTIONS=((0,-1),(1,0),(0,1),(-1,0))
def legal_edges(g):
    W,H=g['width'],g['height'];tiles=g['tiles'];e=g['elevation'];mask=g['edges']
    cells={(x,z) for z in range(H) for x in range(W) if tiles[z*W+x] in '.E'}
    def level(p):return e[p[1]*W+p[0]]
    def orth(a,b):
        if b not in cells:return False
        dx=b[0]-a[0];dz=b[1]-a[1];k=DIRECTIONS.index((dx,dz))
        return abs(level(a)-level(b))<=MAX_STEP and not (mask[a[1]*W+a[0]]>>k&1 or mask[b[1]*W+b[0]]>>((k+2)%4)&1)
    for x,z in sorted(cells):
        a=(x,z)
        for dx,dz in ((1,0),(0,1),(1,1),(1,-1)):
            b=(x+dx,z+dz)
            if dx and dz:
                v,u=(x+dx,z),(x,z+dz)
                if (b not in cells or not orth(a,v) or not orth(a,u) or not orth(v,b) or not orth(u,b) or
                    len({level(a),level(b),level(v),level(u)})!=1):continue
            elif not orth(a,b):continue
            yield a,b

class Ground:
    def __init__(self,g,b):
        self.g=g;self.w=g['width'];self.h=g['height'];self.ox,self.oz=g['origin'];self.e=g['elevation']
        assert len(self.e)==self.w*self.h and all(type(h) is int and 0<=h<=MAX_H for h in self.e)
        self.bins=defaultdict(list)
        for name,box in b.solid:
            x,y,z,X,Y,Z=box
            if 'depot/_sky' in name:continue
            terrain=y<-.08 and -.02<=Y<=MAX_H*HSTEP+.18 and 'depot/_solidclip' not in name
            row=(name,box,terrain)
            for i in range(floor((x-self.ox-UNIT_RADIUS)/CELL)-1,ceil((X-self.ox+UNIT_RADIUS)/CELL)+2):
                for j in range(floor((z-self.oz-UNIT_RADIUS)/CELL)-1,ceil((Z-self.oz+UNIT_RADIUS)/CELL)+2):
                    self.bins[i,j].append(row)
    def height(self,p):return self.e[p[1]*self.w+p[0]]*HSTEP
    def world(self,p):return self.ox+p[0]*CELL,self.oz+p[1]*CELL
    def support(self,at,local):
        X,Z=at
        tops=[Y for _,(x,y,z,xx,Y,zz),terrain in local if terrain and x-EPS<=X<=xx+EPS and z-EPS<=Z<=zz+EPS]
        return max(tops) if tops else None
    def cell(self,c):return self.support(self.world(c),self.bins[c])
    def spans(self,a,b):
        """Piecewise-constant actual support along the horizontal cell segment."""
        p,q=self.world(a),self.world(b);dx,dz=q[0]-p[0],q[1]-p[1]
        local=self.bins[a];cuts={0.,1.}
        for _,(x,y,z,X,Y,Z),terrain in local:
            if not terrain or x>max(p[0],q[0]) or X<min(p[0],q[0]) or z>max(p[1],q[1]) or Z<min(p[1],q[1]):continue
            for delta,origin,lo,hi in ((dx,p[0],x,X),(dz,p[1],z,Z)):
                if delta:
                    for v in (lo,hi):
                        t=(v-origin)/delta
                        if 0<t<1:cuts.add(t)
        cuts=sorted(cuts)
        for u,v in zip(cuts,cuts[1:]):
            if v-u<1e-8:continue
            t=(u+v)*.5
            top=self.support((p[0]+t*dx,p[1]+t*dz),local)
            assert top is not None, (a,b,u,v)
            yield (p[0]+u*dx,p[1]+u*dz),(p[0]+v*dx,p[1]+v*dz),top
    def edge(self,a,b):
        p,q=self.world(a),self.world(b);dx,dz=q[0]-p[0],q[1]-p[1]
        local=self.bins[a];h0,h1=self.height(a),self.height(b)
        near=[row for row in local if
              row[1][0]<=max(p[0],q[0])+UNIT_RADIUS and row[1][3]>=min(p[0],q[0])-UNIT_RADIUS and
              row[1][2]<=max(p[1],q[1])+UNIT_RADIUS and row[1][5]>=min(p[1],q[1])-UNIT_RADIUS]
        # Include expanded body bounds as well as exact support-plane transitions.
        cuts={0.,1.}
        for _,(x,_,z,X,__,Z),_ in near:
            for k,delta,origin in ((0,dx,p[0]),(1,dz,p[1])):
                if not delta:continue
                l,r=(x,X) if k==0 else (z,Z)
                for v in (l-UNIT_RADIUS,l,r,r+UNIT_RADIUS):
                    t=(v-origin)/delta
                    if 0<t<1:cuts.add(t)
        cuts=sorted(cuts);points=[0.,1.]+[(u+v)/2 for u,v in zip(cuts,cuts[1:]) if v-u>1e-8]
        prior=None;physical=[]
        for t in sorted(points):
            X,Z=p[0]+t*dx,p[1]+t*dz;support=self.support((X,Z),near)
            expected=h0+(h1-h0)*t
            if support is None or abs(support-expected)>.18+EPS:
                return ('unsupported actual tread',round(t,4),support,round(expected,3)),None
            if prior is not None and abs(support-prior)>.18+EPS:
                return ('actual riser exceeds 15cm',round(t,4),prior,support),None
            prior=support;physical.append(support)
            for name,(x,y,z,xx,Y,zz),terrain in near:
                # The leading foot may meet the next physical tread. Higher
                # terrain, a wall, guard or clip still obstructs the hull.
                cap=support+(.18+EPS if terrain else .045)
                if Y<=cap or y>=support+1.81:continue
                if x<X+UNIT_RADIUS-EPS and xx>X-UNIT_RADIUS+EPS and z<Z+UNIT_RADIUS-EPS and zz>Z-UNIT_RADIUS+EPS:
                    return ('blocked body',round(t,4),name,tuple(round(v,3) for v in (x,y,z,xx,Y,zz)),round(support,3)),None
        return None,(min(physical),max(physical))

def inspect_raised(g,b):
    ground=Ground(g,b);w,h=g['width'],g['height'];errors=[];stairs=0;cells=set();edges=0
    for z in range(h):
        for x in range(w):
            p=x,z;t=g['tiles'][z*w+x]
            if t not in '.EC':continue
            H=ground.height(p);actual=ground.cell(p)
            if actual is None or abs(actual-H)>.025:errors.append((p,'center support',H,actual))
            if t!='C':cells.add(p)
    for a,b in legal_edges(g):
        edges+=1;err,span=ground.edge(a,b)
        if err:errors.append((a,b,err))
        if span and span[1]-span[0]>.05:stairs+=1
    assert edges and stairs,'elevated map needs actual legal stair crossings'
    # Ensure terrain constraints, not just flood of flat tile names, connect all goals.
    adj=defaultdict(list)
    for a,b in legal_edges(g):adj[a].append(b);adj[b].append(a)
    start=tuple(g['units'][0][:2]);todo=deque([start]);seen={start}
    while todo:
        for q in adj[todo.popleft()]:
            if q not in seen:seen.add(q);todo.append(q)
    if cells-seen:errors.append(('orphaned floor',len(cells-seen),sorted(cells-seen)[:8]))
    return ground,len(cells),edges,stairs,errors

def wide_counts(g,b,n):
    """Match the native closed-axis sweep, including real raised terrain planes."""
    w,h=g['width'],g['height'];tiles=g['tiles'];e=g['elevation'];mask=g['edges'];ox,oz=g['origin']
    hero=tuple(g['units'][0][:2]);exit=tuple(g['exit'][:2]);half=n*CELL*.5
    def level(p):return e[p[1]*w+p[0]]
    def open_edge(a,b):
        d=(b[0]-a[0],b[1]-a[1]);k=DIRECTIONS.index(d)
        return not(mask[a[1]*w+a[0]]>>k&1 or mask[b[1]*w+b[0]]>>((k+2)%4)&1)
    def inside(anchor,p):return anchor[0]<=p[0]<anchor[0]+n and anchor[1]<=p[1]<anchor[1]+n
    def fits(a):
        if not (0<=a[0]<=w-n and 0<=a[1]<=h-n) or inside(a,hero):return False
        for dz in range(n):
            for dx in range(n):
                p=a[0]+dx,a[1]+dz
                if tiles[p[1]*w+p[0]] not in '.E' or level(p)!=level(a):return False
                if dx and not open_edge((p[0]-1,p[1]),p):return False
                if dz and not open_edge((p[0],p[1]-1),p):return False
        return True
    def blocked(a,b0):
        ax,az=ox+(a[0]+(n-1)*.5)*CELL,oz+(a[1]+(n-1)*.5)*CELL
        bx,bz=ox+(b0[0]+(n-1)*.5)*CELL,oz+(b0[1]+(n-1)*.5)*CELL
        y=level(a)*HSTEP
        for _,(x,fy,z,X,fy2,Z) in b.solid:
            if fy2<y+.02 or fy>y+1.82:continue
            enter,leave=0.,1.
            for pos,end,lo,hi in ((ax,bx,x-half,X+half),(az,bz,z-half,Z+half)):
                d=end-pos
                if not d:
                    if not lo<=pos<=hi:enter=2;break
                else:
                    t,u=(lo-pos)/d,(hi-pos)/d;enter=max(enter,min(t,u));leave=min(leave,max(t,u))
            if enter<=leave:return True
        return False
    def ortho(a,b0):
        if not fits(b0) or level(b0)!=level(a):return False
        return all(open_edge((a[0]+dx,a[1]+dz),(b0[0]+dx,b0[1]+dz)) for dx in range(n) for dz in range(n))
    count=steps=reject=0;legal=set();adj=defaultdict(list)
    for z in range(h):
        for x in range(w):
            a=x,z
            if tiles[z*w+x] not in '.E':continue
            if not fits(a) or inside(a,exit) or blocked(a,a):reject+=1;continue
            legal.add(a);count+=1
            for dx,dz in ((1,0),(-1,0),(0,1),(0,-1),(1,1),(1,-1),(-1,1),(-1,-1)):
                q=x+dx,z+dz
                if dx and dz:
                    u,v=(x+dx,z),(x,z+dz)
                    if not(ortho(a,u) and ortho(a,v) and ortho(u,q) and ortho(v,q)):continue
                elif not ortho(a,q):continue
                if blocked(a,q):continue
                adj[a].append(q);steps+=1
    assert count>0 and reject>0 and steps>0
    return count,steps,reject,legal,adj
