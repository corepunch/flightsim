"""Allocate finite through traffic to actual inhabited street corridors."""
import math
import numpy as np
import shapely as geo

THROUGH_CAP = 300


class Activity:
    def __init__(self,survey,streets):
        self.survey=survey; self.streets=streets
        self.axes=geo.STRtree([g for g,_ in streets]); self.cache={}
        floors=[]
        for tags in survey.tags:
            # Dispatch/control premises serve the same existing yard labour;
            # they do not represent an independent regional traffic generator.
            if tags.get('industrial_service'):
                floors.append(0);continue
            use=tags.get('building','')
            floors.append(int(float(tags.get('building:levels',1)))*
                          (1.45 if use in ('retail','office','hotel') else .8 if use=='industrial' else 1.))
        self.floors=np.asarray(floors)

    def point(self,p):
        key=tuple(np.floor(np.asarray(p)/45).astype(int))
        density=self.cache.get(key)
        if density is None:
            where=geo.Point((np.asarray(key)+.5)*45)
            ids=self.survey.footprints.query(where,predicate='dwithin',distance=78)
            # Number of residents/jobs served by a real footprint neighbourhood.
            # Saturate so one very tall office tower cannot commandeer the city.
            density=.35+min(2.85,.19*math.sqrt(float(self.floors[ids].sum())))
            self.cache[key]=density
        nearest=self.axes.nearest(geo.Point(p))
        width=float(self.streets[nearest][1].get('width',9)) if nearest is not None else 9
        return density*math.sqrt(max(5,min(width,20))/10.)

    def edge(self,lane):
        d=np.linspace(0,lane.line.length,max(2,math.ceil(lane.line.length/45)))
        pts=geo.get_coordinates(geo.line_interpolate_point(lane.line,d))
        return float(np.mean([self.point(p) for p in pts]))

    def seed(self,flows,budget=THROUGH_CAP):
        masses=[]
        for f in flows:
            pts=np.asarray(f['points']);delta=np.linalg.norm(np.diff(pts,axis=0),axis=1)
            w=np.asarray([self.point((a+b)*.5) for a,b in zip(pts,pts[1:])]);
            masses.append(np.r_[0,np.cumsum(delta*w/f['spacing'])])
        raw=np.array([m[-1] for m in masses]);desired=raw*(budget/raw.sum())
        n=np.floor(desired).astype(int)
        for i in sorted(range(len(n)),key=lambda i:desired[i]-n[i],reverse=True)[:budget-n.sum()]:n[i]+=1
        for f,m,count in zip(flows,masses,n):
            if not count:f['spawns']=[];continue
            # Distinct station indices; a route can represent a genuinely busy
            # shopping corridor without artificially adding a second vehicle
            # at the same path pose. Spawn at half occupied-density intervals.
            requested=np.linspace(m[-1]/2/count,m[-1]*(1-.5/count),count)
            ids=np.searchsorted(m,requested,side='right')-1
            f['spawns']=sorted(set(int(i) for i in np.clip(ids,0,len(f['points'])-2)))
        assert sum(len(f['spawns']) for f in flows)<=budget
        print('Regional traffic slots',sum(len(f['spawns']) for f in flows),'across',len(flows),'routes (activity weighted)',flush=True)
        return flows
