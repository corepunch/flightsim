"""Purposeful park planting on the accepted public realm, never a lawn-wide grid.

The already accepted buildings, roads, access paths and street furniture do
not move. Existing curb and path trees stay at their authored transforms; only
previous lawn-grid placements are replaced or varied. One independent random
stream per park means editing one grove cannot shuffle another neighborhood.
"""
from collections import Counter
from dataclasses import dataclass
import math
import random

import numpy as np
import shapely as geo
from shapely.affinity import rotate, scale as rescale, translate
from shapely.ops import nearest_points

from city.decorations import catalog, prop_outline
from city.streets.driveways import service_lanes

# Measured union of the actual Scener HPR5 near/far crowns, rounded outward.
# The ground collision for trunks matches CityMap.FixtureHalf; the circle is
# the conservative circumscribed envelope of the native 25cm half-box.
TREE_RADIUS=(1.95,2.06,2.27)
TREE_LEAF=(2.20,2.65,2.35)
PALM_RADIUS=(4.15,4.86,4.25)
PALM_LEAF=(3.63,4.11,4.67)
TRUNK=math.sqrt(2)*.25
BUSH_HALF=((.65,.65),(.75,.75),(.65,.62))
BUSH_HEIGHT=(.74,.64,.89)
PLAY={'parkSwing','parkSlide','parkRoundabout'}
FOCI={'parkPergola','parkFountain','parkSwing'}


def key(point):return tuple(map(float,point))


def old_variant(p):
    x,z=p
    return (round(32*x)*73856093 ^ round(32*z)*19349663)%3


def tree_trait(traits,p):return traits.get(key(p),(0.,1.,old_variant(p)))


def trunk(p,scale=1.):return geo.Point(p).buffer(TRUNK*scale,quad_segs=8)


def foliage_outline(item):
    """Use exactly the same conservative oriented low obstacle as CityMap."""
    if item['kind']=='palm':return trunk(item['point'],item['scale'])
    if item['kind']!='bush':raise ValueError(f'Not a landscape fixture: {item}')
    w,d=np.array(BUSH_HALF[item['variant']])*item['scale']
    return translate(rotate(geo.box(-w,-d,w,d),-math.degrees(item['yaw']),origin=(0,0)),*item['point'])


def family(zone):
    if zone in ('West Port','South Port','Dock Head'):return 'port'
    if zone in ('Ocean Heights','Ocean Downtown','Seaside Quarter','Beachfront'):return 'coastal'
    if zone in ('Beverly Ridge','West Gardens'):return 'manicured'
    if zone in ('Mill Courts','West Market'):return 'working'
    return 'city'


def district_name(zones,p):
    candidates=[(shape.area,name) for name,shape in zones if shape.covers(p)]
    return min(candidates)[1] if candidates else 'Original core'


@dataclass(frozen=True)
class Plant:
    point: tuple
    kind: str
    variant: int
    scale: float
    yaw: float
    radius: float
    crown_height: float

    @property
    def crown(self):return geo.Point(self.point).buffer(self.radius,quad_segs=6)

    @property
    def solid(self):return foliage_outline(self.fixture('','')) if self.kind=='bush' else trunk(self.point,self.scale)

    def fixture(self,zone,group):
        # Palm code zero retains the previous reader's old implicit variant;
        # 1..3 explicitly select a real model for new or varied park palms.
        return dict(kind=self.kind,model=self.kind,point=list(self.point),yaw=self.yaw,scale=self.scale,
                    variant=self.variant+1 if self.kind=='palm' else self.variant,
                    district=zone,domain='landscape',group=group)


def plant_at(at,kind,rng,style,size=None):
    variant=rng.randrange(3)
    if kind=='bush':
        size=rng.uniform(.82,1.12) if size is None else size
        radius=math.hypot(*BUSH_HALF[variant])*size
        return Plant(key(at),kind,variant,size,rng.uniform(-math.pi,math.pi),radius,0.)
    limits={'manicured':(1.05,1.65),'working':(.76,1.22),'city':(.87,1.46),'coastal':(.87,1.35),'port':(.79,1.13)}
    size=rng.uniform(*limits[style]) if size is None else size
    if kind=='palm':
        size=min(1.15,size);radius=PALM_RADIUS[variant]*size;leaf=PALM_LEAF[variant]*size
    else:radius=TREE_RADIUS[variant]*size;leaf=TREE_LEAF[variant]*size
    return Plant(key(at),kind,variant,size,rng.uniform(-math.pi,math.pi),radius,leaf)


class Landscape:
    def __init__(self,plan,survey,road,walk,bays,trees,grass,fixtures,metro,elevation):
        self.plan,self.survey,self.road,self.walk,self.grass=plan,survey,road,walk,grass
        geo.prepare(road);geo.prepare(walk);geo.prepare(grass)
        self.zones=[(name,geo.box(*d['bounds'])) for name,d in plan.get('autoDistricts',{}).items()]
        self.props=fixtures;self.records=catalog();self.elevation=elevation
        self.traits={};self.plants=[];self.new=[];self.wear=[];self.park_rows=[]
        self.rejections=Counter();self.old_trees=geo.STRtree([geo.Point(p) for p in trees]);self.old_points=tuple(map(key,trees))
        footprints=list(survey.footprints.geometries)
        self.canopy_block=geo.STRtree([p.buffer(.5,quad_segs=2) for p in footprints])
        self.access=geo.STRtree([*getattr(survey,'entrance_paths',[]),*[p.buffer(1.5) for p in survey.doors.geometries],
            *getattr(survey,'private_driveways',[]),*[b.footprint(.8,front=-10) for b in bays],
            *[p.buffer(w+.5,cap_style='flat') for p,w in service_lanes(survey)],
            *[geo.LineString(points).buffer(1.35) for points in plan.get('missionAnchors',{}).get('walks',{}).values()],
            *[geo.Point(row['position']).buffer(6.) for row in plan.get('missionAnchors',{}).get('parked',{}).values()]])
        self.prop_rows=[(p,prop_outline(p,self.records)) for p in fixtures]
        self.solid_block=geo.STRtree([*[p.buffer(.45) for _,p,_ in survey.controls],
            *[p.buffer(1.1 if t.get('amenity')=='bench' else .5) for p,t in survey.uses],
            *[p.buffer(.6) for p,_ in survey.obstacles],*[g for g,_ in survey.shelters],
            *[g.buffer(2.4 if row.get('model') in PLAY else .7,quad_segs=4) for row,g in self.prop_rows]])
        reserve=getattr(getattr(survey,'transport',None),'ground_reserve',geo.Polygon())
        track,half,_=metro
        barriers=[reserve,track.buffer(half+8)]
        # Keep crowns out of every potentially connected same-side wire run,
        # not just the poles themselves. Final cable packing may omit a pole.
        poles=[p for p in fixtures if p.get('model')=='utilityPole']
        for p in poles:barriers.append(geo.Point(p['point']).buffer(3.0))
        for i,a in enumerate(poles):
            for b in poles[i+1:]:
                delta=np.asarray(b['point'])-a['point'];length=np.linalg.norm(delta)
                if not 18<=length<=58:continue
                if any(abs(delta@np.array([math.sin(row['yaw']),math.cos(row['yaw'])])/length)<.985 for row in (a,b)):continue
                if math.cos(a['yaw']-b['yaw'])<.985:continue
                barriers.append(geo.LineString([a['point'],b['point']]).buffer(1.2,cap_style='flat'))
        self.structures=geo.STRtree([g for g in barriers if not g.is_empty])
        self.occupied_palms=[(geo.Point(p['point']),max(PALM_RADIUS)*p.get('scale',1)) for p in fixtures if p['kind']=='palm']
        self.play_props=[(row,g) for row,g in self.prop_rows if row.get('model') in PLAY]

    def reject(self,reason):
        self.rejections[reason]+=1;return False

    def fit(self,p,area,others,*,ignore=None,open_lawn=None):
        point=geo.Point(p.point);solid=p.solid
        if not area.covers(solid.buffer(.32,quad_segs=3)):return self.reject('outside lawn')
        if open_lawn is not None and not open_lawn.is_empty and open_lawn.intersects(solid.buffer(.7)):
            return self.reject('open recreation reserve')
        if self.road.dwithin(solid,.6) or self.walk.dwithin(solid,.55):return self.reject('paved circulation')
        if self.access.query(solid.buffer(.32),predicate='intersects').size:return self.reject('address or service access')
        if self.solid_block.query(solid,predicate='intersects').size:return self.reject('fixture or play clearance')
        if p.kind=='bush':
            if self.canopy_block.query(solid,predicate='intersects').size or self.structures.query(solid,predicate='intersects').size:return self.reject('solid structure')
            # A rooted low shrub should sit on the grade at all four corners.
            samples=geo.get_coordinates(solid.exterior)
            if np.ptp(self.elevation(samples))>.25:return self.reject('shrub slope')
        else:
            crown=p.crown
            if self.road.dwithin(crown,.45) or self.canopy_block.query(crown,predicate='intersects').size or self.structures.query(crown,predicate='intersects').size:
                return self.reject('canopy setback to road, building, rail or cable')
            if p.crown_height<2.4 and self.walk.intersects(crown):return self.reject('low canopy over path')
        # Keep trunks physically apart. Crown edges may mingle in a real
        # grove; the central recreation lawn and path remain unobstructed.
        for k in self.old_trees.query(point,predicate='dwithin',distance=p.radius+4.):
            pos=self.old_points[k]
            if pos==ignore:continue
            distance=point.distance(self.old_trees.geometries[k])
            if p.kind=='bush':limit=TRUNK+p.radius+.18
            else:limit=max(2.35,.67*(p.radius+TREE_RADIUS[old_variant(pos)]))
            if distance<limit:return self.reject('existing tree clearance')
        for at,radius in self.occupied_palms:
            limit=(p.radius+.37 if p.kind=='bush' else .73*(p.radius+radius))
            if point.distance(at)<limit:return self.reject('existing palm clearance')
        for other in others:
            dist=math.dist(p.point,other.point)
            if p.kind=='bush' and other.kind=='bush':
                if solid.distance(other.solid)<.08:return self.reject('shrub bed spacing')
            elif p.kind=='bush' or other.kind=='bush':
                shrub,tree=(p,other) if p.kind=='bush' else (other,p)
                if dist<shrub.radius+TRUNK*tree.scale+.12:return self.reject('trunk and shrub clearance')
            elif dist<max(2.35,.68*(p.radius+other.radius)):return self.reject('grove spacing')
        return True

    def grove(self,anchor,tangent,style,area,reserve,rng,other,kind='tree',count=5):
        """An irregular knot around a local focal tree, not a row of grid points."""
        along=np.asarray(tangent,float);normal=np.array([-along[1],along[0]])
        phase=rng.uniform(0,2*math.pi);result=[]
        radius=6.0 if style=='manicured' else 5.2
        if kind=='palm':radius=8.0
        positions=[np.asarray(anchor)]
        # Two concentric passes allow an actual clear shoulder to choose its
        # own arrangement; never keep an isolated failed first tree.
        for r in (radius,radius*1.42):
            for i in range(7):
                a=phase+2*math.pi*i/7+rng.uniform(-.13,.13)
                positions.append(np.asarray(anchor)+along*(math.cos(a)*r*rng.uniform(.85,1.12))+normal*(math.sin(a)*r*.76))
        for at in positions:
            item=plant_at(at,kind,rng,style)
            if self.fit(item,area,other+result,open_lawn=reserve):result.append(item)
            if len(result)>=count:break
        return result if len(result)>=3 else []

    def bed(self,anchor,tangent,style,area,reserve,rng,other,count):
        """Low shrub islands at a grove or public feature, with a coherent bed."""
        at=np.asarray(anchor);u=np.asarray(tangent);v=np.array([-u[1],u[0]])
        models=[plant_at((0,0),'bush',rng,style,size=rng.uniform(.78,1.04)) for _ in range(count)]
        widths=[]
        for p in models:
            c,s=math.cos(p.yaw),math.sin(p.yaw);w,d=np.asarray(BUSH_HALF[p.variant])*p.scale
            widths.append(abs(u@np.array([c,-s]))*w+abs(u@np.array([s,c]))*d)
        stations=[0.]
        for a,b in zip(widths,widths[1:]):stations.append(stations[-1]+a+b+.16)
        middle=(stations[-1]+stations[0]+widths[-1]-widths[0])*.5
        candidates=[];runs=[]
        for model,station in zip(models,stations):
            along=station-middle;point=at+u*along+v*(.11*abs(along)+rng.uniform(-.05,.05))
            p=Plant(key(point),model.kind,model.variant,model.scale,model.yaw,model.radius,0.)
            if self.fit(p,area,other+candidates,open_lawn=reserve):candidates.append(p)
            else:
                if candidates:runs.append(candidates)
                candidates=[]
        if candidates:runs.append(candidates)
        # Never connect a soil bed across a rejected obstacle/footway.
        best=max(runs,key=len,default=[])
        return best if len(best)>=3 else []

    def garden(self,site,other):
        """Plant a short bounded bed in the actual private frontage, or leave it open.

        The house's accepted edge is the frontage. Respect parcel bounds, shared
        door/driveway/pavement/mission exclusions and the actual native shrub box.
        Every decision has its own position seed; no remote vegetation is shuffled.
        """
        role=site.use
        if role not in ('villa','bungalow','cottage','shack'):return []
        a,b=np.asarray(site.shape.exterior.coords[:2]);length=np.linalg.norm(b-a)
        if length<5.5:return []
        tangent=(b-a)/length;out=np.array([tangent[1],-tangent[0]])
        rng=random.Random(f"{self.plan['seed']}:private-garden-v1:{a[0]:.4f}:{a[1]:.4f}:{b[0]:.4f}:{b[1]:.4f}")
        # Do not homogenize houses. A bare working yard is a valid yard; some
        # detached villas retain open lawns in front rather than a full hedge.
        prob={'villa':.83,'bungalow':.60,'cottage':.37,'shack':.18}[role]
        if rng.random()>=prob:return []
        style='manicured' if role=='villa' else 'working' if role in ('cottage','shack') else 'city'
        area=site.parcel.intersection(self.grass).difference(site.shape)
        geo.prepare(area)
        if area.area<10:return []
        sides=[.22,.78];rng.shuffle(sides)
        result=[];beds=[];candidate_count=4 if role=='villa' else 3
        # Scope the comparison set to nearby private planting only. Every
        # accepted plant is geographically separated from other fitted houses.
        local=[p for p in other if geo.Point(p.point).distance(site.parcel)<3.]
        for frac in sides[:2 if role=='villa' else 1]:
            at=a+tangent*(length*frac)
            if role in ('villa','bungalow'):
                for offset in ((3.4,2.4,4.5,1.9) if role=='villa' else (1.55,1.65,1.80,1.42)):
                    group=self.bed(at+out*offset,tangent,style,area,None,rng,local+result,candidate_count)
                    if group:
                        result.extend(group);beds.append(group);break
            else:
                # A cottage/shack gets an irregular single or paired shrub,
                # not the groomed estate row. Try flank just inside plot.
                for edge in (at,a if frac<.5 else b):
                    for offset in (.90,.95,.85,1.02):
                        item=plant_at(edge+out*offset,'bush',rng,style,size=rng.uniform(.50,.55))
                        item=Plant(item.point,item.kind,item.variant,item.scale,math.atan2(-tangent[1],tangent[0]),item.radius,0.)
                        if self.fit(item,area,local+result):
                            result.append(item);beds.append([item]);break
                    if result:break
        for bed in beds:
            if len(bed)==1:soil=geo.Point(bed[0].point).buffer(bed[0].radius*.83,quad_segs=5)
            else:soil=geo.LineString([p.point for p in bed]).buffer(max(p.radius for p in bed)*.83,quad_segs=5)
            self.wear.append(soil.intersection(area))
        label=f"garden:{a[0]:.4f}:{a[1]:.4f}"
        for p in result:self.plants.append(p.fixture(site.district,label))
        return result

    def park(self,index,park):
        rng=random.Random(f"{self.plan['seed']}:park-landscape-v2:{index}:{park.bounds}")
        area=park.intersection(self.grass);geo.prepare(area)
        center=np.array(park.centroid.coords[0]);zone=district_name(self.zones,park.centroid);style=family(zone)
        bounds=park.bounds;w,d=bounds[2]-bounds[0],bounds[3]-bounds[1]
        # A genuine open lawn occupies about a third of the original park.
        # Larger parks get wide sub-lawn pockets between discrete groves.
        reserve=rescale(geo.Point(center).buffer(1,quad_segs=12),w*.34,d*.32,origin=tuple(center)).intersection(area)
        if not area.area>600:return
        cap={'manicured':(1900,8,7),'city':(2200,7,6),'coastal':(2300,7,5),'working':(3000,6,5),'port':(4200,5,4)}[style]
        desired=min(cap[1],max(2,round(area.area/cap[0])))
        path=self.walk.intersection(park);used=[];accepted=[];groves=[];beds=[];anchors=[]
        # At a real pergola/fountain, shelter the side opposite the approach;
        # focal landscaping belongs at accessible gathering areas.
        foci=[(row,g) for row,g in self.prop_rows if row.get('model') in FOCI and park.covers(geo.Point(row['point']))]
        if not path.is_empty:
            for row,g in foci:
                if row.get('model')=='parkSwing':continue
                p=np.array(row['point']);q=np.array(nearest_points(geo.Point(p),path)[1].coords[0]);v=p-q
                if np.linalg.norm(v)<.2:continue
                v/=np.linalg.norm(v);u=np.array([-v[1],v[0]])
                for sign in (-1,1):anchors.append((p+v*7+u*sign*7,u,'focal'))
        # Continuous park boundary groups, staggered rather than uniform
        # scattered rows. Edge offsets differ from one neighborhood to next.
        rim=park.exterior if park.geom_type=='Polygon' else park.convex_hull.exterior
        stations=max(10,round(rim.length/20))
        perimeter=[]
        for i in range(stations):
            along=(i+rng.uniform(.24,.76))*rim.length/stations
            p=np.array(rim.interpolate(along).coords[0]);v=center-p
            if np.linalg.norm(v)<.1:continue
            v/=np.linalg.norm(v);u=np.array([-v[1],v[0]])
            for offset in (9.5,14.,19.):
                perimeter.append((p+v*offset,u,'edge'))
        rng.shuffle(perimeter);anchors.extend(perimeter)
        for n in range(desired):
            # Prefer real gathering points for the first group; later groups
            # stay separated, yielding both shaded clusters and open lawn.
            options=[row for row in anchors if all(np.linalg.norm(row[0]-x)>13 for x in used)]
            if not options:break
            if used:options.sort(key=lambda row:min(np.linalg.norm(row[0]-x) for x in used),reverse=True)
            successful=False
            for at,tangent,role in options:
                kind='palm' if style=='coastal' and (n==0 or (n%3==2)) else 'tree'
                count=cap[2] if kind=='tree' else min(cap[2],4)
                group=self.grove(at,tangent,style,area,reserve,rng,accepted,kind,count)
                if not group:continue
                accepted.extend(group);used.append(at);groves.append(dict(center=key(at),kind=kind,trees=len(group),role=role))
                # One shrub island flanks the grove rather than filling the
                # lawn centre. In richer districts a second neat crescent.
                normal=np.array([-tangent[1],tangent[0]])
                for j,offset in enumerate((5.5,-5.5) if style in ('manicured','coastal') else (5.5,)):
                    bed=[]
                    for shift in (0.,2.2,-2.2):
                        target=at+normal*offset+tangent*shift
                        bed=self.bed(target,tangent,style,area,reserve,rng,accepted,5 if style=='manicured' else 4)
                        if bed:break
                    if bed:
                        accepted.extend(bed);beds.append(len(bed));self.wear.append(geo.LineString([b.point for b in bed]).buffer(max(b.radius for b in bed)*.88,quad_segs=5).intersection(area))
                successful=True;break
            if not successful:break
        # Small paired/focal beds near the seating/pergola make even a large
        # landscape legible at walking-camera height. No shrubs meet the entry.
        if not path.is_empty:
            for row,g in foci:
                if row.get('model')=='parkSwing':continue
                p=np.asarray(row['point']);q=np.asarray(nearest_points(geo.Point(p),path)[1].coords[0]);v=p-q
                if np.linalg.norm(v)<.2:continue
                v/=np.linalg.norm(v);u=np.array([-v[1],v[0]])
                for sign in (-1,1):
                    for shift in (4.8,6.1,7.2):
                        at=p+u*shift*sign+v*2.7
                        bed=self.bed(at,v,style,area,reserve,rng,accepted,3 if style!='manicured' else 4)
                        if not bed:continue
                        accepted.extend(bed);beds.append(len(bed));self.wear.append(geo.LineString([x.point for x in bed]).buffer(max(x.radius for x in bed)*.82,quad_segs=5).intersection(area));break
        if not beds:
            for at,tangent,role in anchors:
                for shift in (-4.2,0.,4.2):
                    bed=self.bed(at+tangent*shift,tangent,style,area,reserve,rng,accepted,3)
                    if not bed:continue
                    accepted.extend(bed);beds.append(len(bed));self.wear.append(geo.LineString([b.point for b in bed]).buffer(max(b.radius for b in bed)*.88,quad_segs=5).intersection(area));break
                if beds:break
        # Preserve the actual verified play fixtures and their safety apron.
        # Soil under moving equipment and a short real foot link to existing
        # walks reflect use, not a fabricated straight paved path.
        for row,hull in self.play_props:
            p=geo.Point(row['point'])
            if not park.covers(p):continue
            foot=hull.buffer(.82 if row.get('model')=='parkSwing' else .52,quad_segs=6).intersection(area)
            if not foot.is_empty:self.wear.append(foot)
            if not path.is_empty and hull.distance(path)<=4.0:
                a,b=nearest_points(hull,path)
                walklink=geo.LineString([a,b]).buffer(.90,quad_segs=5).intersection(area)
                if not any(walklink.intersects(x.solid) for x in accepted) and not self.access.query(walklink,predicate='intersects').size:self.wear.append(walklink)
        for p in accepted:
            if p.kind=='tree':self.new.append(list(p.point));self.traits[p.point]=(p.yaw,p.scale,p.variant)
            else:self.plants.append(p.fixture(zone,f'park-{index}'))
        self.park_rows.append(dict(index=index,district=zone,style=style,area=round(area.area,1),open=round(reserve.area,1),
            trees=sum(p.kind=='tree' for p in accepted),palms=sum(p.kind=='palm' for p in accepted),shrubs=sum(p.kind=='bush' for p in accepted),
            groves=groves,beds=beds))


def populate(plan,survey,road,walk,bays,trees,grass,fixtures,metro,elevation,grid_trees):
    """Replace only previously grid-grown park trees; retain verified prop coordinates."""
    settings=plan.get('urbanDesign',{})
    parks=list(getattr(survey,'public_parks',())) if settings.get('parks',True) else []
    private=bool(settings.get('privateGardens',False))
    if not parks and not private:return {},[],geo.Polygon(),{}
    park_index=geo.STRtree(parks)
    grid=set(map(key,grid_trees));removed=[p for p in trees if key(p) in grid and park_index.query(geo.Point(p),predicate='intersects').size]
    removed_keys=set(map(key,removed));trees[:]=[p for p in trees if key(p) not in removed_keys]
    layout=Landscape(plan,survey,road,walk,bays,trees,grass,fixtures,metro,elevation)
    # Modest variation in existing garden/lawn sites outside parks. Never
    # move an accepted site or alter the authored curb/path tree inventory.
    for pos in (trees if parks else []):
        k=key(pos)
        if k not in grid:continue
        rng=random.Random(f"{plan['seed']}:garden-tree:{k[0]:.4f}:{k[1]:.4f}")
        zone=district_name(layout.zones,geo.Point(pos));style=family(zone)
        item=plant_at(pos,'tree',rng,style,size=rng.uniform(.78,1.24))
        if layout.fit(item,grass,[],ignore=k):layout.traits[k]=(item.yaw,item.scale,item.variant)
    for i,park in enumerate(parks):
        if not park.is_empty:layout.park(i,park)
    gardens=[];garden_counts=Counter();before_gardens=len(layout.plants)
    park_plants=[]
    for row in layout.plants:
        kind=row['kind'];variant=row['variant']-1 if kind=='palm' else row['variant'];size=row['scale']
        radius=PALM_RADIUS[variant]*size if kind=='palm' else math.hypot(*BUSH_HALF[variant])*size
        park_plants.append(Plant(key(row['point']),kind,variant,size,row['yaw'],radius,PALM_LEAF[variant]*size if kind=='palm' else 0.))
    for point in layout.new:
        yaw,size,variant=layout.traits[key(point)]
        park_plants.append(Plant(key(point),'tree',variant,size,yaw,TREE_RADIUS[variant]*size,TREE_LEAF[variant]*size))
    for site in (getattr(survey,'infill_sites',[]) if private else []):
        planted=layout.garden(site,park_plants+gardens)
        if planted:garden_counts[site.use]+=1;gardens.extend(planted)
    trees.extend(layout.new)
    wear=geo.union_all(layout.wear).intersection(grass).difference(road.union(walk)) if layout.wear else geo.Polygon()
    stats=dict(removedGridTrees=len(removed),newParkTrees=len(layout.new),
        variedGardenTrees=len(layout.traits)-len(layout.new),parkFixtures=before_gardens,wearArea=round(wear.area,1),
        parks=layout.park_rows,rejected=dict(layout.rejections))
    if private:stats.update(privateGardenFixtures=len(gardens),privateGardenLots=dict(garden_counts))
    return layout.traits,layout.plants,wear,stats
