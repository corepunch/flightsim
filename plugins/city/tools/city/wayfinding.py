"""Cook signs and lane paint in the same coordinates as the actual deck."""
import numpy as np
import shapely as geo
from city.transport import CUT,TUNNEL,SUSPENSION,posted_kph

# Paint polygons live in metres: lateral to the driver's right and along
# travel. Both a through+exit arrow and the actual merge-left arrow use the
# same shaft dimensions, not decorative UI arrows on a map.
STRAIGHT = geo.Polygon([(-.14,-2.3),(.14,-2.3),(.14,1.05),(.58,1.05),(0,2.3),(-.58,1.05),(-.14,1.05)])
EXIT = geo.Polygon([(-.12,-.95),(.12,-.95),(.99,.31),(.99,-.12),(1.58,.73),(.49,.85),(.73,.58)])
MERGE = geo.Polygon([(-.14,-2.05),(.14,-2.05),(.14,-.38),(-.65,.85),(-.22,.62),(-1.3,1.77),(-1.45,.17),(-1.02,.52),(-.14,-.5)])

def triangles(shape):
    """Ear-clip simple paint contours, including concave arrow branches."""
    for part in geo.get_parts(shape):
        if part.geom_type!='Polygon' or part.interiors:raise ValueError('Paint requires simple polygons')
        p=np.asarray(part.exterior.coords)[:-1];p=p if part.exterior.is_ccw else p[::-1]
        if len(p)<3:continue
        output=[]
        while len(p)>3:
            for i,b in enumerate(p):
                a,c=p[i-1],p[(i+1)%len(p)];u=b-a;v=c-b;cross=u[0]*v[1]-u[1]*v[0]
                if abs(cross)<1.e-10:
                    p=np.delete(p,i,axis=0);break
                if cross<0:continue
                ear=geo.Polygon([a,b,c]);others=np.delete(p,[(i-1)%len(p),i,(i+1)%len(p)],axis=0)
                if geo.covers(ear,geo.points(others)).any():continue
                output.append(ear);p=np.delete(p,i,axis=0);break
            else:raise ValueError('Malformed paint contour')
        output.append(geo.Polygon(p))
        if abs(sum(t.area for t in output)-part.area)>1.e-6:raise ValueError('Incomplete paint contour tessellation')
        yield from output


class RoadProfile:
    def __init__(self,way,rows,spans):
        self.way,self.rows=way,rows
        self.s=np.r_[0,np.cumsum(np.linalg.norm(np.diff(rows[:,:2],axis=0),axis=1))]
        self.spans=[]; station=0.
        for span in spans:
            end=station+float(np.sum(np.linalg.norm(np.diff(span.samples[:,:2],axis=0),axis=1)))
            self.spans.append((station,end,span.mode));station=end
        self.length=self.s[-1]
        self.cover=geo.union_all([q for span in spans for q in span.quads()])
        center=rows[:,:2];across=rows[:,3:5]*rows[:,5:6]*way['width']/2
        left=np.column_stack([center-across,rows[:,2]]);right=np.column_stack([center+across,rows[:,2]])
        self.faces=np.array([face for a,b,c,d in zip(left[:-1],right[:-1],right[1:],left[1:]) for face in ((a,b,c),(a,c,d))])
        self.face_index=geo.STRtree(geo.polygons(self.faces[:,:,:2]))
    def at(self,point):
        line=geo.LineString(self.rows[:,:2]);q=geo.Point(point)
        if line.distance(q)>.4: raise ValueError(f'Wayfinding station must be on the actual road axis: {self.way["name"]} {point}')
        return line.project(q)
    def sample(self,s):
        if not 0<=s<=self.length:raise ValueError('Wayfinding outside way')
        row=np.array([np.interp(s,self.s,self.rows[:,j]) for j in range(6)])
        row[3:5]/=np.linalg.norm(row[3:5]);return row
    def mode(self,s):
        return next(mode for a,b,mode in self.spans if a-1e-4<=s<=b+1e-4)
    def direction(self,name):
        if name not in ('forward','backward') or self.way.get('trafficDirection','both') not in ('both',name):
            raise ValueError(f'Illegal wayfinding direction on {self.way["name"]}: {name}')
        return 1 if name=='forward' else -1
    def lanes(self):
        both=self.way.get('trafficDirection','both')=='both';return self.way['lanes']//2 if both else self.way['lanes']
    def lane(self,lane):
        count=self.lanes();w=(self.way['width']-2)/self.way['lanes']
        if type(lane)!=int or not 0<=lane<count:raise ValueError('Wayfinding references unavailable lane')
        return (lane+.5 if self.way.get('trafficDirection','both')=='both' else lane+.5-count*.5)*w
    def world(self,s,lateral,travel):
        row=self.sample(s);return row[:2]+row[3:5]*lateral*travel*row[5]
    def clip_paint(self,polygon):
        # Clip to both actual rendered deck triangles, not a separately
        # projected flat decal. Every vertex therefore shares the deck plane.
        for index in self.face_index.query(polygon,predicate='intersects'):
            face=self.faces[index];clipped=polygon.intersection(self.face_index.geometries[index])
            v=face[1:,:2]-face[0,:2];inv=np.linalg.inv(v.T)
            for part in geo.get_parts(clipped):
                if part.geom_type!='Polygon' or part.area<1.e-6:continue
                # This intersection is convex (triangle against triangle).
                # A fan covers it exactly, including narrow shoulder strips.
                ring=np.asarray(part.exterior.coords)[:-1]
                if part.exterior.is_ccw:ring=ring[::-1]
                for j in range(1,len(ring)-1):
                    coords=ring[[0,j,j+1]]
                    if geo.Polygon(coords).area<1.e-6:continue
                    weights=(coords-face[0,:2])@inv.T
                    heights=face[0,2]+weights@(face[1:,2]-face[0,2])+.021
                    yield np.column_stack([coords[:,0],heights,coords[:,1]]).tolist()


def compile_wayfinding(plan,transport,road=None,volumes=()):
    spec=plan.get('transportWayfinding',{})
    if not spec:return {},[]
    profiles={w['name']:RoadProfile(w,r,[s for s in transport.spans if s.owner==w['name']]) for w,r in transport.ways}
    boards=[];marks=[];posts=[];frame=geo.box(*transport.city.low,*-transport.city.low)
    obstacles=geo.STRtree([p for p,_,_ in volumes])
    def exit_ahead(profile,s,travel,other_name):
        other=profiles[other_name];way=other.way
        begin=way.get('joins',{}).get('start',{})
        if begin.get('way')!=profile.way['name'] or way.get('trafficDirection','both') not in ('both','forward'):
            raise ValueError('Exit arrow does not reference an actual directed ramp')
        at=profile.at(begin['at']);row=profile.sample(at);right=row[3:5]*travel;delta=other.rows[0,:2]-row[:2]
        if not 0 < (at-s)*travel < 180 or delta@right<=0:
            raise ValueError('Exit arrow does not lead to the right-side branch ahead')

    for sign in spec.get('signs',[]):
        profile=profiles[sign['way']];s=profile.at(sign['at']);row=profile.sample(s);travel=profile.direction(sign['direction']);mode=profile.mode(s)
        if mode in (TUNNEL,SUSPENSION) or row[5]<.98:raise ValueError('Sign must be clear of tunnel, tower or narrow taper')
        center,y,right=row[:2],row[2],row[3:5]*travel;along=(right[1],-right[0]); width=profile.way['width'];kind=sign['kind']
        if kind not in ('gantry','guide','speed','yield'):raise ValueError('Invalid wayfinding sign type')
        if kind=='gantry' and profile.lanes()<2:raise ValueError('Do not build an overhead frame on a single ramp')
        offset=width/2+(.65 if mode==CUT else -.45)
        offsets=[-offset,offset] if kind=='gantry' else [offset]
        base=[]
        for side in offsets:
            post=center+right*side;level=float(transport.city.elevation(post)) if mode==CUT else float(y)
            if level>=y+5 or not frame.covers(geo.Point(post).buffer(.24)):raise ValueError('Unbuildable gantry support')
            if obstacles.query(geo.Point(post),predicate='dwithin',distance=.5).size or (road is not None and road.dwithin(geo.Point(post),.30) and abs(level-transport.city.elevation(post))<1.6):
                raise ValueError('Wayfinding post obstructs mapped frontage or road')
            # A post next to another actual same-level road would put a solid
            # in its lane. Do not solve this by moving it into a travel lane.
            for name,other in profiles.items():
                if name==sign['way']:continue
                if other.cover.dwithin(geo.Point(post),.3):raise ValueError(f'Sign support conflicts with {name}')
            hull=geo.Point(post).buffer(.8)
            if any(hull.intersects(other) and abs(level-h)<2 for other,h in posts):raise ValueError('Overlapping wayfinding supports')
            posts.append((hull,level));base.append(level)
        out=dict(kind=kind,center=[float(center[0]),float(y),float(center[1])],travel=list(map(float,along)),width=float(width),offset=float(offset),bases=base)
        if kind=='gantry':
            panel=[];used=set()
            for p in sign['panels']:
                start,count=p['lanes']; lanes=list(range(start,start+count))
                if not lanes or used.intersection(lanes):raise ValueError('Overlapping wayfinding lane panels')
                used.update(lanes);x=np.mean([profile.lane(l) for l in lanes]);w=(width-2)/profile.way['lanes']*count-.24
                lines=p['lines'];arrow=p['arrow']
                if not 1<=len(lines)<=2 or any(not 1<=len(l)<=24 for l in lines) or arrow not in ('straight','exit','straight-exit','left'):
                    raise ValueError('Invalid wayfinding label')
                if arrow in ('straight-exit','exit'):
                    if lanes!=[profile.lanes()-1]:raise ValueError('Exit indication must be in the actual outer lane')
                    exit_ahead(profile,s,travel,p['exitWay'])
                panel.append(dict(offset=float(x),width=float(w),lines=lines,arrow=arrow))
            if used!=set(range(profile.lanes())):raise ValueError('Gantry should cover the permitted direction only, with every lane accounted for')
            out['panels']=sorted(panel,key=lambda p:p['offset'])
        elif kind=='guide':
            if not 1<=len(sign['lines'])<=2 or any(not 1<=len(l)<=20 for l in sign['lines']):raise ValueError('Invalid guide')
            out['lines']=sign['lines'];out['arrow']=sign.get('arrow','straight')
        elif kind=='speed':out['limit']=posted_kph(profile.way)
        elif kind=='yield':
            if 'yieldAt' not in profile.way or not 5 < travel*(profile.at(profile.way['yieldAt'])-s)<40:
                raise ValueError('Yield board must mark a real approach conflict')
        boards.append(out)
    for row in spec.get('markings',[]):
        profile=profiles[row['way']];s=profile.at(row['at']);travel=profile.direction(row['direction']);lateral=profile.lane(row['lane']);kind=row['kind']
        if kind=='straight': shape=STRAIGHT
        elif kind=='straight-exit':
            if row['lane']!=profile.lanes()-1:raise ValueError('Exit paint must be in the outer lane')
            exit_ahead(profile,s,travel,row['exitWay']);shape=STRAIGHT.union(EXIT)
        elif kind=='merge-left':
            join=profile.way.get('joins',{}).get('end',{})
            if 'way' not in join or profile.way.get('trafficDirection')!='forward' or travel!=1:
                raise ValueError('Merge paint must match a directed ingress ramp')
            other=profiles[join['way']];target=other.sample(other.at(join['at']));start=profile.sample(s)
            if (start[:2]-target[:2])@target[3:5]<=0:raise ValueError('Merge-left arrow lies on the wrong side of main road')
            shape=MERGE
        elif kind=='yield':
            if 'yieldAt' not in profile.way or abs(s-profile.at(profile.way['yieldAt']))>.5:raise ValueError('Yield paint must match traffic conflict station')
            shape=geo.MultiPolygon([geo.Polygon([(x-.22,.35),(x+.22,.35),(x,-.35)]) for x in (-1.35,-.67,0,.67,1.35)])
        else:raise ValueError('Invalid lane paint')
        if not shape.is_valid:raise ValueError(f'Invalid lane paint geometry {kind}')
        paint=[]
        for t in triangles(shape):
            v=[profile.world(s+travel*along,lateral+x,travel) for x,along in list(t.exterior.coords)[:3]]
            polygon=geo.Polygon(v)
            if not profile.cover.buffer(.01).covers(polygon):raise ValueError('Paint leaves pavement: '+kind)
            for clipped in profile.clip_paint(polygon):paint.extend(clipped)
        if not paint:raise ValueError('Missing lane paint')
        marks.append(dict(vertices=paint))
    return dict(boards=boards,markings=marks),posts
