"""Purposeful public-space clusters on already reserved city surfaces.

Do not change addresses, terrain, roads, earlier decoration seeds, or build a
parallel mesh system. Reuse Placement for every actual collider/envelope.
A cluster may decline a site if there is no safe, relatively level ground.
"""
from collections import Counter
import math
import random

import numpy as np
import shapely as geo
from shapely.ops import nearest_points

from city.streets.network import axis, right


def _position(p):
    return np.asarray(p.coords[0], float)


def _bearing(v):
    return math.atan2(v[0],v[1])


def _box(at,tangent,forward,half):
    return geo.Polygon(np.asarray(at)+np.array([[-1,-1],[1,-1],[1,1],[-1,1]])@np.stack([tangent*half[0],forward*half[1]]))


def _cells(shape):
    a,b,c,d=np.floor(np.asarray(shape.bounds)/16).astype(int)
    return ((x,z) for x in range(a,c+1) for z in range(b,d+1))


class PublicSpaces:
    def __init__(self, plan, place, green, district, *, elevation=None):
        # Same authored 5m height field as the production district. A caller
        # testing a synthetic surveyed fixture can inject its actual height.
        if elevation is None:
            from city.district import plan_terrain
            elevation=plan_terrain(plan).elevation
        from city.decorations import prop_outline
        self.outline=prop_outline
        self.place,self.plan,self.green,self.district=place,plan,green,district
        self.elevation=elevation
        self.rng=random.Random(f"{plan['seed']}:public-spaces-v1")
        self.reserve=getattr(getattr(place.survey,'transport',None),'ground_reserve',geo.Polygon())
        self.before=len(place.props)
        self.original=list(place.props)
        self.actual=geo.STRtree([self.outline(p,place.records) for p in self.original])
        self.stats=Counter()

    def envelope(self,name,at,yaw):
        return self.outline(dict(kind='decoration' if name in self.place.records else name,model=name,
                                 point=list(at),yaw=yaw,scale=1),self.place.records)

    def free(self,shape,area,*,occupancy=True):
        p=self.place
        if (shape.is_empty or not p.survey.frame.covers(shape) or not area.covers(shape)
                or p.road.intersects(shape) or p.water.intersects(shape) or self.reserve.intersects(shape)
                or p.static.query(shape,predicate='intersects').size): return False
        return not occupancy or not any(shape.intersects(other) for key in _cells(shape) for other in p.hulls[key])

    def flat(self,shape,limit):
        # Inspect actual hull corners and edge centres, not just the origin.
        # Large kits may not levitate on a hillside even if their origin fits.
        points=np.asarray(geo.get_coordinates(shape.exterior),float)
        points=np.vstack([points,(points[:-1]+points[1:])*.5,_position(shape.centroid)])
        heights=[self.elevation(p) for p in points]
        return max(heights)-min(heights)<=limit

    def route(self,point,path):
        """The near side of a destination meets a real public paved path."""
        if path.is_empty:return False
        start=geo.Point(point);end=nearest_points(start,path)[1]
        if start.distance(end)>3.4:return False
        link=geo.LineString([start,end]).buffer(.45,cap_style='flat')
        if link.is_empty:return False
        if self.place.road.intersects(link) or self.place.water.intersects(link) or self.reserve.intersects(link):return False
        if self.place.static.query(link,predicate='intersects').size or self.actual.query(link,predicate='intersects').size:return False
        return not any(self.outline(p,self.place.records).intersects(link) for p in self.place.props[self.before:])

    def add(self,name,at,yaw,domain,zone,area,*,clear=.25,relief=.14,spacing=0,behind=None):
        shape=self.envelope(name,at,yaw)
        if not self.flat(shape,relief) or self.reserve.intersects(shape.buffer(clear)):return False
        if not self.place.propose(name,at,yaw,domain,zone,area,half_clear=clear,spacing=spacing,behind=behind):return False
        self.stats[name]+=1
        return True

    def park_play(self,park,path,area,zone,anchor):
        # Existing swing sets seed a play corner with a slide and small spinner,
        # kept out of the walking path and outside each other's swing/run-out.
        at=np.asarray(anchor['point'],float)
        edge=_position(nearest_points(geo.Point(at),path)[1]);delta=edge-at
        if np.linalg.norm(delta)<.25:return
        to=delta/np.linalg.norm(delta);side=right(to)
        for name,reach in (('parkSlide',4.6),('parkRoundabout',4.0)):
            offsets=[(sign*s,d) for sign in (-1,1) for s in (reach,reach+1.4,reach+2.6) for d in (0,-1.7,-3.0)]
            self.rng.shuffle(offsets)
            for along,off in offsets:
                spot=at+side*along+to*off
                dist=path.distance(geo.Point(spot))
                if not 2.8<dist<13:continue
                # The slide exits into lawn, never onto the main promenade.
                if self.add(name,spot,_bearing(-to),'park',zone,area,clear=1.0,relief=.17,spacing=18):break

    def park_shelter(self,park,path,area,zone,anchors):
        # Sheltered facing seats, with a proper opening directed to the path.
        # A shaded focal point belongs on the path shoulder, not far out in a
        # bare lawn. Try existing fountain/plaza anchors first.
        if park.area<4200:return
        bounds=park.bounds
        seeds=[np.asarray(p['point'],float) for p in anchors if p['model']=='parkFountain']
        seeds.extend([_position(park.centroid)])
        seeds.extend(np.array([self.rng.uniform(bounds[0]+3,bounds[2]-3),
                               self.rng.uniform(bounds[1]+3,bounds[3]-3)]) for _ in range(90))
        for p in seeds:
            q=_position(nearest_points(geo.Point(p),path)[1]);v=p-q
            length=np.linalg.norm(v)
            if length<.1:continue
            v/=length;side=right(v)
            for offset in (2.05,2.50,2.95):
                at=q+v*offset;toward=-v;yaw=_bearing(toward)
                if not self.route(at+toward*1.72,path):continue
                if not self.add('parkPergola',at,yaw,'park',zone,area,clear=.35,relief=.15,spacing=45):continue
                # Existing planted troughs provide an entrance pair, when both
                # sit on adequate ground without narrowing the opening.
                for sign in (-1,1):
                    edge=at+side*sign*2.7+toward*.35
                    self.add('stonePlanter',edge,yaw,'park',zone,area,clear=.18,relief=.12,spacing=2.4)
                return

    def park_cart(self,park,path,zone):
        # A small vendor on a broad paved node, with a 1.8m clear queue lane.
        if zone not in ('Original core','Ocean Downtown','Ocean Heights','West Gardens','West Market','Seaside Quarter'):return
        plazas=getattr(self.place.survey,'park_plazas',geo.Polygon()).intersection(park)
        for plaza in geo.get_parts(plazas):
            if plaza.area<25:continue
            c=_position(plaza.centroid)
            angles=list(np.linspace(0,2*math.pi,16,endpoint=False));self.rng.shuffle(angles)
            for angle in angles:
                out=np.array([math.cos(angle),math.sin(angle)]);forward=-out;tangent=right(forward)
                for offset in (2.65,2.30):
                    at=c+out*offset;lane=_box(at+forward*1.78,tangent,forward,(1.39,.9))
                    if self.add('vendorCart',at,_bearing(forward),'commercial',zone,path,clear=.10,relief=.11,spacing=85,behind=lane):return

    def parks(self):
        from city.decorations import local_seeds,entity_rng
        for bounds in self.plan.get('parks',[]):
            if local_seeds(self.plan):self.rng=entity_rng(self.plan,'public-space',bounds)
            park=geo.box(*bounds);zone=self.district(park.centroid.coords[0])
            path=self.place.walk.intersection(park)
            area=self.green.intersection(park)
            if path.is_empty or area.area<50:continue
            geo.prepare(area)
            anchors=[p for p in self.original if p.get('model') in ('parkSwing','parkFountain') and park.covers(geo.Point(p['point']))]
            for swing in (p for p in anchors if p['model']=='parkSwing'):
                self.park_play(park,path,area,zone,swing)
            self.park_shelter(park,path,area,zone,anchors)
            self.park_cart(park,path,zone)

    def beach(self):
        area=geo.union_all([g for g,k in self.place.survey.cover if k=='sand']).difference(self.place.walk)
        geo.prepare(area)
        for i,(x,z) in enumerate(self.plan.get('waterfront',{}).get('picnicGroups',[])):
            # Two stalls beside leisure facilities; face the land side, not
            # the water. Keep their doors and a little approach clear.
            for dx,dz in ((4,-15),(4,15),(8,-15),(8,15),(4,-22),(4,22)):
                at=np.array([x+dx,z+dz]);yaw=-math.pi/2
                if self.add('beachChanging',at,yaw,'seaside','Beachfront',area,clear=.72,relief=.13,spacing=62):break
            if i%2:continue
            # Reserve an entire playable beach volleyball rectangle (plus
            # margins) around the narrow real net object. No loungers, tower,
            # bin, road or seawater may occupy that court footprint.
            found=False
            for dz in (-30,30,-39,39,-48,48):
                for xx in (x+15,x+23,x+31,x+10):
                    at=np.array([xx,z+dz]);court=geo.box(at[0]-4.9,at[1]-8.8,at[0]+4.9,at[1]+8.8)
                    if not self.free(court,area) or not self.flat(court,.26):continue
                    if self.add('beachNet',at,0,'seaside','Beachfront',area,clear=.36,relief=.16,spacing=95):
                        # Keep later proposals out of the actual play area. A
                        # reservation does not become an invisible collider.
                        for cell in _cells(court):self.place.hulls[cell].append(court)
                        found=True;break
                if found:break

    def headlands(self):
        """Explicit leisure pockets at real promenade shoulders, added last.

        All props reuse existing physical assets. Keep a full canopy/access
        envelope on sand and both metres of clear space off the walking path.
        Invalid authored placements fail rather than losing part of a cluster.
        The independent input never consumes an earlier decoration seed.
        """
        sites=self.plan.get('waterfront',{}).get('headlandAmenities',[])
        if not sites:return
        area=geo.union_all([g for g,k in self.place.survey.cover if k=='sand']).difference(self.place.walk)
        geo.prepare(area)
        allowed={'parkPergola','picnicTable','beachShower','lifeguardStand','pierBin','beachChanging'}
        names=set()
        # These are actual accepted leisure focal points, not extra props or
        # standable sand coordinates. The pedestrian graph fits a safe paved
        # approach after all physical obstacles and through paths are known.
        leisure=[]
        def fit(shape,site):
            clear=shape.buffer(.35,quad_segs=8)
            if not self.free(clear,area) or not self.flat(shape,.14) or clear.dwithin(self.place.walk,1.5) or clear.dwithin(self.place.water,1.5) or shape.distance(self.place.walk)>16:
                raise ValueError(f'Headland amenity lacks clear sand/promenade space: {site}')
        for site in sites:
            name=site['name']
            if not isinstance(name,str) or not name.strip() or name in names:raise ValueError(f'Invalid headland name: {name}')
            names.add(name)
            foci=[]
            for item in site.get('facilities',[]):
                kind=item['kind']; at=np.asarray(item['point'],float); yaw=float(item['yaw'])
                if kind not in allowed or at.shape!=(2,) or not np.isfinite(at).all() or not math.isfinite(yaw):raise ValueError(f'Invalid headland facility: {item}')
                fit(self.envelope(kind,at,yaw),item)
                if not self.add(kind,at,yaw,'seaside','Beachfront',area,clear=.25,relief=.14):raise ValueError(f'Could not place headland facility: {item}')
                if kind in ('parkPergola','picnicTable','beachShower','beachChanging'):foci.append(tuple(at))
            # Chairs face the open east-coast water. The mast alone is a
            # collider in the existing kit; reserve the actual 3.32m canopy
            # and both lounger footprints before accepting all three props.
            yaw=math.pi/2
            for at in site.get('shadeSeats',[]):
                at=np.asarray(at,float)
                if at.shape!=(2,) or not np.isfinite(at).all():raise ValueError(f'Invalid headland seat group: {at}')
                seats=[('parasol',at),('loungerRaised',at+[0,1.03]),('lounger',at-[0,1.03])]
                footprint=geo.union_all([geo.Point(at).buffer(1.70,quad_segs=12),*[self.envelope(kind,pt,yaw) for kind,pt in seats]])
                fit(footprint,at)
                for kind,pt in seats:
                    if not self.add(kind,pt,yaw,'seaside','Beachfront',area,clear=.10,relief=.14):raise ValueError(f'Incomplete headland shade group: {at}')
                for cell in _cells(footprint):self.place.hulls[cell].append(footprint)
                foci.append(tuple(at))
            leisure.append((name,tuple(foci)))
        self.place.survey.headland_leisure=tuple(leisure)

    def dock(self):
        for bounds in self.plan.get('waterfront',{}).get('cargoYards',[]):
            yard=geo.box(*bounds);zone=self.district(yard.centroid.coords[0]);geo.prepare(yard)
            a,b,c,d=bounds
            # Park service equipment close to actual pallet stacks, not amid
            # the crane lane. Face its forks toward nearby pallet stacks.
            stacks=[p for p in self.original if p.get('model')=='palletStack' and yard.covers(geo.Point(p['point']))]
            placed=0
            for pallet in stacks:
                at=np.asarray(pallet['point'],float)
                for delta in ((3.4,0),(-3.4,0),(0,3.8),(0,-3.8),(5,0),(-5,0)):
                    p=at+delta
                    if yard.boundary.distance(geo.Point(p))>9:continue
                    v=at-p;v/=np.linalg.norm(v)
                    if self.add('dockForklift',p,_bearing(v),'industrial',zone,yard,clear=.35,relief=.12,spacing=19):
                        placed+=1;break
                if placed>=3:break
            # A *joined* three-section boundary run, not a closed random gate
            # across a service route. Retain the rest of the yard entry open.
            for end in (b+10,d-10,b+17,d-17):
                centers=[np.array([a+2.1,end+i*4.12]) for i in (-1,0,1)]
                outlines=[self.envelope('dockFence',p,math.pi/2) for p in centers]
                hull=geo.union_all(outlines).buffer(.12,quad_segs=2)
                if not self.free(hull,yard) or not all(self.flat(p,.12) for p in outlines):continue
                assert all(self.add('dockFence',p,math.pi/2,'industrial',zone,yard,clear=.02,relief=.12) for p in centers)
                break

    def commercial(self):
        from city.decorations import serves_shop
        shops=geo.STRtree([p for p,t in self.place.survey.uses if t.get('shop') or t.get('amenity') in ('restaurant','cafe','fast_food')])
        if not len(shops.geometries):return
        for row in self.plan['roads']:
            profile=self.plan['profiles'][row['profile']];half=profile['width']/2
            line=geo.LineString(row['points'])
            for sign,width in ((-1,profile['sidewalks'][0]),(1,profile['sidewalks'][1])):
                if width<4.8:continue
                for d in np.arange(22,line.length-12,54):
                    center=np.asarray(line.interpolate(d).coords[0]);u=axis(line,d);out=right(u)*sign
                    if abs(axis(line,d-2)@axis(line,d+2))<.96:continue
                    if not serves_shop(center,u,out,half,width,shops,self.place.road):continue
                    at=center+out*(half+.93);zone=self.district(at)
                    if zone not in ('Original core','Ocean Downtown','Ocean Heights','West Market','Seaside Quarter'):continue
                    lane=_box(at+out*1.65,u,out,(1.4,.9))
                    self.add('vendorCart',at,_bearing(out),'commercial',zone,self.place.walk,clear=.10,relief=.13,spacing=90,behind=lane)


def populate_public_spaces(plan,place,green,district,*,elevation=None):
    public=PublicSpaces(plan,place,green,district,elevation=elevation)
    public.parks();public.beach();public.dock();public.commercial();public.headlands()
    return dict(public.stats)
