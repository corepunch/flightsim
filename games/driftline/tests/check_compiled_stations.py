"""Small independent Q3 BSP oracle for walkable station architecture.

Reads the shipping v46 file rather than the editable brushes or screenshots.
A conservative upright 64 cm-wide native foot hull (+0.05…1.65 m) can reach every interaction radius.
The sill/ramp/bridge and void probes rule out a fake floor painted over a pit.
"""
from pathlib import Path
import collections,json,math,struct,sys
import numpy as np
MAP=Path(__file__).resolve().parents[1]/'maps'
GRID=.4
class Bsp:
    def __init__(self,path,prelight=False,include_playerclip=True,include_solidclip=True):
        self.b=path.read_bytes();assert self.b[:8]==b'IBSP'+struct.pack('<i',46)
        def arr(l,fmt):
            start,length=struct.unpack_from('<ii',self.b,8+l*8)
            return list(struct.iter_unpack(fmt,self.b[start:start+length]))
        tex=arr(1,'<64sii');planes=arr(2,'<4f');sides=arr(9,'<ii');brush=arr(8,'<iii');m=arr(7,'<6f4i')[0]
        self.br=[]
        for i,k,sh in brush[m[8]:m[8]+m[9]]:
            if not tex[sh][2]&(0x10001 if include_playerclip else 1):continue
            if not include_solidclip and tex[sh][0].rstrip(b"\0")==b"textures/depot/_solidclip":continue
            pl=np.asarray([planes[t[0]] for t in sides[i:i+k]],float)
            pl=pl[:,[0,2,1,3]].copy();pl[:,2]*=-1;pl[:,3]/=32
            low=[-1e4]*3;high=[1e4]*3
            for n in pl:
                for a in range(3):
                    if n[a]>.99999:high[a]=min(high[a],n[3])
                    if n[a]<-.99999:low[a]=max(low[a],-n[3])
            self.br.append((np.array(low),np.array(high),pl))
        self.lights=len(arr(14,'<49152s'));self.vis=len(arr(16,'<B'));assert (self.lights>0 or prelight) and self.vis>8
    def sweep(self,p,q,halfs):
        p=np.array(p);q=np.array(q);h=np.array(halfs)
        best=1.
        for lo,hi,pl in self.br:
            if (np.maximum(p,q)+h<lo).any() or (np.minimum(p,q)-h>hi).any():continue
            a=pl[:,:3]@p-pl[:,3]-abs(pl[:,:3])@h;b=pl[:,:3]@q-pl[:,3]-abs(pl[:,:3])@h
            if ((a>0)&(b>=a)).any():continue
            t0=0.;t1=1.
            for u,v in zip(a,b):
                if u<=0 and v<=0:continue
                if u>v:t0=max(t0,u/(u-v))
                elif v>u:t1=min(t1,u/(u-v))
            if t0<=t1:best=min(best,t0)
        return best
    def nav(self,g,required_extra=None):
        box=g['zones'] or [{'min':[-5,0,-1],'max':[5,3.8,30.2]}]
        x0=min(z['min'][0] for z in box)-GRID;z0=min(z['min'][2] for z in box)-GRID
        x1=max(z['max'][0] for z in box)+GRID;z1=max(z['max'][2] for z in box)+GRID
        xs=np.arange(x0,x1,GRID);zs=np.arange(z0,z1,GRID)
        # Footwalk receives the dock deck, lounge, ship ramp and 20cm risers.
        floors={0.};data=[]
        for lo,hi,pl in self.br:
            if hi[1]<-.1 or lo[1]>3.15 or hi[0]<x0 or hi[2]<z0 or lo[0]>x1 or lo[2]>z1:continue
            up=[q[3] for q in pl if q[1]>.99999]
            if up and -.08<=min(up)<=1.4:floors.add(round(min(up),4))
            ix=np.flatnonzero((xs>lo[0]-.321)&(xs<hi[0]+.321));iz=np.flatnonzero((zs>lo[2]-.321)&(zs<hi[2]+.321))
            if len(ix) and len(iz):data.append((np.ix_(iz,ix),xs[ix][None,:],zs[iz][:,None],pl,lo,hi))
        levels=sorted(floors);walk={}
        for y in levels:
            support=np.zeros((len(zs),len(xs)),bool);occupied=support.copy()
            for sl,X,Z,pl,lo,hi in data:
                if hi[1]<y-.05 or lo[1]>y+1.65:continue
                if abs(hi[1]-y)<.012 and any(q[1]>.9999 for q in pl):
                    found=np.ones((len(Z),X.shape[1]),bool)
                    for a,b,c,v in pl:found &= a*X+b*y+c*Z<=v+.001+abs(a)*.32+abs(c)*.32
                    support[sl]|=found
                if hi[1]<=y+.05:continue
                hit=np.ones((len(Z),X.shape[1]),bool)
                for a,b,c,v in pl:hit &= a*X+b*(y+.85)+c*Z <= v+abs(a)*.32+abs(b)*.80+abs(c)*.32
                occupied[sl]|=hit
            walk[y]=support&~occupied
        start=g['spawn'];candidates=[]
        for y,m in walk.items():
            for z,x in zip(*np.where(m)):
                if abs(y-start[1])<.3 and abs(xs[x]-start[0])<1.6 and abs(zs[z]-start[2])<1.6:
                    candidates.append((math.hypot(xs[x]-start[0],zs[z]-start[2]),y,z,x))
        assert candidates,'spawn not on free walk surface';_,y,z,x=min(candidates)
        reached={y:np.zeros_like(walk[y]) for y in levels};reached[y][z,x]=True;queue=collections.deque([(y,z,x)]);nears={y:[q for q in levels if abs(q-y)<=.38] for y in levels}
        while queue:
            y,z,x=queue.popleft()
            for zz,xx in ((z+1,x),(z-1,x),(z,x+1),(z,x-1)):
                if zz<0 or zz>=len(zs) or xx<0 or xx>=len(xs):continue
                for yy in nears[y]:
                    if walk[yy][zz,xx] and not reached[yy][zz,xx]:reached[yy][zz,xx]=True;queue.append((yy,zz,xx))
        positions=[]
        for y,m in reached.items():
            z,x=np.where(m);positions.extend(zip(xs[x],np.repeat(y,len(z)),zs[z]))
        xyz=np.asarray(positions)
        def access(p):return round(float(np.min(np.linalg.norm(xyz-np.asarray(p),axis=1))),2)
        terminals={r['id']:access(r['pos']) for r in g['terminals']}
        for key,d in terminals.items():assert d<=2.4,(g['id'],key,d)
        required={'freeport':{'messAisle':[-3.55,0,30.6],'galleyQueue':[4.0,0,32.0]},
                  'sluice':{'portLanding':[-6,0,32],'filterCrossing':[0,0,34.8],'starboardLanding':[6,0,32]},
                  'cinder':{'furnaceApproach':[-18,0,30.6],'furnaceOverlook':[-13.8,0,37.25]},
                  'ship':{'avionicsTrunk':[.3,.7,18.3],'crewCockpit':[.3,.7,27.0]},
                  'drift':{'customsEntry':[0,0,74.9]}}
        for label,target in {**required.get(g['id'],{}),**(required_extra or {})}.items():
            terminals[label]=access(target);assert terminals[label]<.62,(label,terminals[label])
        if g['id']=='sluice':
            assert self.sweep((0,.12,29.5),(0,-1.,29.5),(.05,.035,.05))==1,'filter pit painted over'
            assert self.sweep((0,.25,34.8),(0,-.8,34.8),(.05,.035,.05))<.5,'filter bridge does not carry weight'
        if g['id']=='drift':
            for key,point in {'rampLanding':[16.8,1.2,54],'bridgeCentre':[0,0,100],'westCatwalk':[-10,0,95],'eastCatwalk':[10,0,95]}.items():
                terminals[key]=access(point);assert terminals[key]<.6,(key,terminals[key])
            for px in (-4.4,4.4):
                assert self.sweep((px,.1,95.3),(px,-1,95.3),(.06,.04,.06))==1,'painted hole'
            assert self.sweep((0,.3,100),(0,-.7,100),(.08,.02,.08))<.5,'missing load-bearing bridge'
            # Native review also walks the original public gallery loop and
            # returns to the real exchange terminal. Catch obstructions here
            # using the cooked movement hull, not source/map visual estimates.
            route=json.loads((MAP.parent/'tests/exchange-gallery-route.json').read_text())
            assert route['station']=='drift' and len(route['goals'])==17
            points=[[x,y+.85,z]for x,y,z in [g['spawn'],*route['goals']]]
            for i,(a,c) in enumerate(zip(points,points[1:])):
                assert self.sweep(a,c,(.32,.80,.32))==1,('gallery route blocked',i,a,c)
            market=next(r for r in g['terminals']if r['kind']=='market')
            assert math.dist(route['goals'][-1],market['pos'])<3.2
        return dict(reachableFootSamples=len(xyz),interactionDistances=terminals)
def test(id,prelight=False):
    bsp=Bsp(MAP/(id+'.bsp'),prelight=prelight);g=json.loads((MAP/(id+'.json')).read_text());diag=bsp.nav(g)
    from check_wall_ink import check
    diag.update(check(MAP/(id+'.bsp'),g,prelight=prelight))
    if id!='ship':
        p=g['dockingPortal'];q=(0,6,p['center'][2]+2);r=(p['max'][0]+.4,6,p['center'][2]+2)
        for span in ((3.8,1.7,6.35),(5.94,1.15,6.33)):
            assert bsp.sweep(p['exterior'],p['interior'],span)==1,(id,'blocked ingress',span)
            assert bsp.sweep(p['interior'],p['exterior'],span)==1,(id,'blocked egress',span)
        assert bsp.sweep([r[0],6,q[2]-5],r,(.35,.35,.35))<1,(id,'solid jamb missing')
    if id=='ship' and not prelight:
        from check_ship_lighting import check_ship
        check_ship(MAP/'ship.bsp')
    return dict(map=id,lightPages=bsp.lights,visibilityBytes=bsp.vis,**diag)
if __name__=='__main__':
    for id in sys.argv[1:] or ('drift','sluice','cinder','helix','freeport','ship'):print(json.dumps(test(id)),flush=True)
