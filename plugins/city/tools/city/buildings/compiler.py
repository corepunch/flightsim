"""Compile district building volumes into matching facade and collision plans."""
from collections import defaultdict
from dataclasses import replace
import struct

import numpy as np
import shapely as geo
from shapely.geometry.polygon import orient

from city.buildings.architecture import Style, Elevation, bay_count, entrance_layout, architectural_runs, street_plan, SOLID_LANDMARK_STYLES
from city.buildings.doors import Door
from city.buildings.garages import Bay, open_walls
from city.buildings.houses import house
from city.buildings.recess import Recess
from city.buildings.roofs import roof
from city.survey import BRIDGE_CLEARANCE, STOREY_HEIGHT, Survey, number
from city.terrain.lighting import Skyline
from city.terrain.finishes import WALK_SLAB, WALK_PAVERS, WALK_ASPHALT
from city.terrain.mesh import FLOOR, WALK, parts, rings, simple_rings, pack, lot_axes


ENCLOSED, RETAIL, SHELTER, FUEL, GARAGE = range(5)
HOTEL, SKYBRIDGE, APARTMENTS = 6, 7, 8
SHOPS = {'shop','restaurant','fast_food','beer','hairdresser','bank','pharmacy','bakery','clothing','cafe','food'}
OFFICES = {'office','doctors','college','school','hospital','town_hall','dentist','public','civic','government','university'}


def is_restroom(tags):
    # Only a use on the footprint describes the entire building. A toilet
    # point inside a hotel or shop describes an amenity of that business.
    return any(tags.get(k)=='toilets' for k in ('building','building:part','building:use','amenity'))


def solid_front(tags):
    if is_restroom(tags):
        return 'toilets'
    kind = tags.get('building')
    return kind if kind in ('garage','garages','shed') else None


def is_hotel(tags):
    # A specific part (such as a parking deck) overrides the parent use.
    part = tags.get('building:part')
    if part and part!='yes':
        return part=='hotel'
    if tags.get('building:use'):
        return tags['building:use']=='hotel'
    return tags.get('tourism')=='hotel' or tags.get('building')=='hotel'


def building_seed(poly):
    x,z = poly.centroid.coords[0]
    return (round(x*32)*73856093 ^ round(z*32)*19349663) & 0x7fffffff


class EntranceGround:
    """Use the same raised walks and road priority as the ground mesh."""
    def __init__(self,city,patches):
        raised = {WALK,WALK_SLAB,WALK_PAVERS,WALK_ASPHALT}
        self.walks = geo.STRtree([p for p,k in patches if k in raised])
        self.roads = geo.STRtree([p for p,k in patches if k not in raised])
        self.city = city

    def height(self,point,arcade):
        sample = geo.Point(point)
        raised = (arcade or len(self.walks.query(sample,predicate='intersects'))) and not len(
            self.roads.query(sample,predicate='intersects'))
        return float(self.city.elevation(point)) + (FLOOR if raised else 0)


class NearbyRoofs:
    """Match a long run of opposite roofline, even across a narrow service alley."""
    def __init__(self, roofs):
        self.tree = geo.STRtree([shape for shape,_ in roofs])
        self.heights = [height for _,height in roofs]

    def facing(self,a,b,base,top):
        delta = b-a
        width = np.linalg.norm(delta)
        if width<4.6:
            return None
        # The winding of both exterior and courtyard rings puts air on the right.
        offset = np.array([delta[1],-delta[0]])*(2.5/width)
        probe = geo.LineString([a+offset,b+offset])
        covered = []
        for i in self.tree.query(probe):
            height = self.heights[i]
            if base<=height<=top-2.7 and self.tree.geometries[i].intersection(probe).length>=width*.8:
                covered.append(height)
        return max(covered,default=None)


def lot_elevations(tags,h,minimum,y):
    """The surveyed ground and roof datum shared by ordinary and raised lots."""
    base=float(y.min()+minimum)
    return base,float(max(tags.get('roof_elevation',y.max()+h),base+2))


class BuildingCompiler:
    storey = STOREY_HEIGHT

    def __init__(self,city,layers,roads,survey,paving,*,bays=()):
        self.city,self.survey = city,survey
        uses = [(p,k) for p,k in layers['poi'] if k in SHOPS|OFFICES and p.geom_type=='Point']
        for point,tags in survey.uses:
            uses.append((point,'shop' if 'shop' in tags else 'office' if 'office' in tags else tags.get('amenity')))
        self.points = geo.STRtree([p for p,k in uses])
        self.uses = [k for p,k in uses]
        self.tenants = geo.STRtree([p for p,t in survey.uses])
        self.street = geo.STRtree([g for g,k in roads if k not in ('track','rail')])
        self.drives = geo.STRtree([g for g,k in roads if k not in ('path','track','rail')])
        self.industry = geo.STRtree([p for p,k in layers['landuse'] if k in ('industrial','railway')])
        self.ground = EntranceGround(city,paving)
        self.edges,self.structures,self.tags = {},[],[]
        self.counts = defaultdict(int)
        self.solids = 0
        self.arcades = []
        self.skyline = []
        self.roofs,self.roof_checks = [],[]
        self.overhead = geo.STRtree([])
        self.covered = [(line,Recess.ARCADE if t['covered']=='arcade' else Recess.INSET)
                        for _,line,t in survey.ways if t.get('highway')=='footway'
                        and t.get('covered') in ('arcade','yes') and t.get('layer','0')=='0'
                        and t.get('bridge','no')=='no' and t.get('indoor','no')=='no'
                        and t.get('tunnel','no')=='no']
        self.cells = defaultdict(bytearray)
        self.probes = []
        self.shades = []
        self.openings = geo.union_all([bay.footprint() for bay in bays])
        geo.prepare(self.openings)
        # Enclose every bay even where the surrounding footprint ends.
        for bay in bays:
            shell = bay.footprint(.18,front=-.24)
            self.solid(shell,-1,Bay.lintel)
            self.solid(shell,Bay.lintel,Bay.lintel+.22)

    def volume(self,i,poly,h,minimum,y):
        landmark=getattr(self.survey,'landmark_parts',{}).get(poly.wkb)
        if landmark:
            return dict(landmark.tags),landmark.bottom,landmark.top
        carport=getattr(self.survey,'carport_catalog',{}).get(poly.wkb)
        if carport:
            # This validated open roof has its own surveyed ground/elevation
            # record. Do not feed it into the enclosed two-metre storey clamp.
            return dict(building='carport',**{'roof:shape':'flat','roof:height':carport.crest-carport.soffit,
                                             'roof:material':'zinc'}),carport.soffit,carport.crest
        tags = self.survey.building(poly)
        landmark_style=getattr(self.survey,'landmark_base_styles',{}).get(poly.wkb)
        if landmark_style:
            tags={**tags,'landmark_style':landmark_style}
        if (tags.get('building') in (None,'yes','commercial','retail') and 'tourism' not in tags
                and any(is_hotel(self.survey.uses[j][1]) for j in self.tenants.query(poly,predicate='contains'))):
            tags = {**tags,'tourism':'hotel'}
        # Keep a surveyed roof at the same elevation across a sloping lot.
        return tags,*lot_elevations(tags,h,minimum,y)

    def register(self,i,poly,h,minimum):
        y = self.city.elevation(np.concatenate(list(rings(poly))))
        tags,base,top = self.volume(i,poly,h,minimum,y)
        loops = list(rings(poly))
        self.tags.append(tags)
        if tags.get('skybridge'):
            # The adjoining building walls continue under the crossing.
            self.structures.append((top-STOREY_HEIGHT,top,loops))
            return
        if self.survey.open_roof(tags):
            # A shared edge with an open shelter is still an exterior
            # wall of the adjacent shop, including below the canopy.
            bottom = top-min(.65,max(.2,number(tags.get('roof:height'),.45)))
            self.structures.append((bottom,top,loops))
            return
        for loop in loops:
            for a,b in zip(loop,np.roll(loop,-1,axis=0)):
                key = (minimum,tuple(a),tuple(b))
                if key in self.edges:
                    raise ValueError('Duplicate oriented wall')
                self.edges[key] = i
        self.structures.append((base if minimum else base-1,top,loops))

    def wall_neighbors(self,loops,minimum):
        for loop in loops:
            for a,b in zip(loop,np.roll(loop,-1,axis=0)):
                yield a,b,self.edges.get((minimum,tuple(b),tuple(a)))

    def snap_skybridge(self,i,buildings):
        # Use the actual entrance elevation and floor spacing of each bank.
        # Only exterior walls compete for the entrance in frontage().
        target,_,loops = self.structures[i]
        banks = {j for _,_,j in self.wall_neighbors(loops,0) if j is not None}
        if len(banks)!=2:
            return
        plans = []
        for j in sorted(banks):
            poly,h,minimum = buildings[j]
            bottom,top,walls = self.structures[j]
            tags = self.tags[j]
            if Survey.garage(tags):
                return
            edges = [(a,b,bottom,True) for a,b,k in self.wall_neighbors(walls,minimum) if k is None]
            seed = building_seed(poly)
            style,shop = self.style(poly,tags,seed)
            _,plan = self.frontage(poly,edges,tags,seed,bottom,top,style,shop,h)
            if not plan:
                return
            plans.append((bool(tags.get('height_from_levels')),top,j,plan))

        # Preserve surveyed roofs. A podium inferred from a storey count
        # can absorb a small difference between the two landing heights.
        (_,_,_,anchor),(estimated,_,j,other) = sorted(plans)
        clear = self.city.elevation(np.concatenate(loops)).max()+BRIDGE_CLEARANCE
        levels = [anchor.street+n*anchor.storey for n in range(1,anchor.floors)]
        candidates = [y for y in levels if y>=clear and y+2.69<=other.top]
        if not candidates or other.floors<2:
            return
        deck = min(candidates,key=lambda y:abs(y-target))
        landing = min(range(1,other.floors),key=lambda n:abs(other.street+n*other.storey-deck))
        roof = other.top
        if estimated:
            adjusted = other.street+(deck-other.street)*other.floors/landing
            if abs(adjusted-roof)<=.5 and adjusted-deck>=2.69:
                self.set_heights(j,other.bottom,adjusted,buildings)
                roof = adjusted
        self.set_heights(i,deck,min(deck+anchor.storey,roof),buildings)

    def set_heights(self,i,bottom,top,buildings):
        # The skyline and ground lighting use relative roof heights.
        _,old,loops = self.structures[i]
        self.structures[i] = bottom,top,loops
        poly,h,minimum = buildings[i]
        buildings[i] = poly,h+(top-old),minimum

    def solid(self,polygon,bottom,top):
        if bottom<Bay.lintel and self.openings.intersects(polygon):
            if top>Bay.lintel:
                self.solid(polygon,Bay.lintel,top)
                top = Bay.lintel
            polygon = polygon.difference(self.openings)
        for part in parts(polygon):
            if part.area<.001:
                continue
            loops = list(rings(part))
            self.city.collision.extend(struct.pack('<ffH',bottom,top,len(loops)))
            for loop in loops:
                self.city.collision.extend(struct.pack('<H',len(loop))+loop.tobytes())
            self.solids += 1

    def collision(self,poly,bottom,top,plan):
        if not plan or not plan.recess:
            self.solid(poly,bottom,top)
            return
        self.arcades.append(plan)
        lintel = plan.street+plan.storey
        self.solid(poly,lintel,top)
        recess = plan.rectangle(.4,plan.width-.4,-.01,plan.recess.depth)
        self.solid(poly.difference(recess),bottom,lintel)
        for x in plan.columns:
            w,d = plan.column_half,plan.column_depth
            self.solid(plan.rectangle(x-w,x+w,d-w,d+w),bottom,lintel)

    def supports(self,poly,soffit,fuel):
        carport=getattr(self.survey,'carport_catalog',{}).get(poly.wkb)
        if carport:
            from city.carports import POST_HALF,rectangle
            u=np.asarray(carport.along);v=np.array([-u[1],u[0]])
            posts=[]
            for point in carport.posts:
                p=np.asarray(point);y=float(self.city.elevation(p))
                posts.append(struct.pack('<7f',*u,*p,y,POST_HALF,POST_HALF))
                self.solid(rectangle(p,u,v,POST_HALF,POST_HALF),y-.3,soffit)
            return struct.pack('<H',len(posts))+b''.join(posts)
        roads = self.drives.query(poly,predicate='intersects')
        free = poly
        if len(roads):
            free = poly.difference(geo.union_all([self.drives.geometries[i].buffer(1.65) for i in roads]))
        posts = []
        for island in parts(free):
            if island.area<(.25 if not fuel else 2):
                continue
            a,u,v,length,width = lot_axes(island)
            nx = max(1,round(length/8))
            nz = max(1,round(width/(11 if fuel else 7)))
            centers = [a+u*length*(i+.5)/nx+v*width*(j+.5)/nz for i in range(nx) for j in range(nz)]
            centers = [p for p in centers if island.contains(geo.Point(p))]
            if not centers:
                centers = [np.array(island.representative_point().coords[0])]
            for p in centers:
                y = float(self.city.elevation(p))
                # Both the renderer and collision use these same half extents.
                clearance = geo.Point(p).distance(island.boundary)
                dx,dz = (1.45,.58) if fuel else (.18,.18)
                size = min(1,clearance/np.hypot(dx,dz))
                if size<.35:
                    continue
                dx,dz = dx*size,dz*size
                foot = geo.Polygon([p+u*x+v*z for x,z in [(-dx,-dz),(dx,-dz),(dx,dz),(-dx,dz)]])
                posts.append(struct.pack('<7f',*u,*p,y,dx,dz))
                self.solid(foot,y-.3,soffit)
        return struct.pack('<H',len(posts))+b''.join(posts)

    def style(self,poly,tags,seed):
        # A shop across a shared wall is not a tenant of this building.
        points = self.points.query(poly,predicate='contains')
        kinds = {self.uses[i] for i in points}
        kinds.update([tags.get('building'),tags.get('building:use'),tags.get('amenity')])
        retail = bool(kinds & (SHOPS | {'retail','supermarket','kiosk'})) or 'shop' in tags
        if is_hotel(tags):
            return Style.MODERN,retail
        year = number(tags.get('start_date',tags.get('construction_date')))
        material = tags.get('building:material')
        if kinds & {'warehouse','industrial','factory','garage','garages','hangar','shed'} or (
                not retail and len(self.industry.query(poly.centroid,predicate='within'))):
            return Style.FACTORY,False
        if tags.get('historic') or 0<year<1920 or kinds & {'religious','church','chapel','cathedral'}:
            return Style.HISTORIC,retail
        if 'office' in tags or kinds & OFFICES or ('commercial' in kinds and not retail):
            return Style.OFFICE,retail
        if year>=2000 or material=='glass':
            return Style.MODERN,retail
        if year and year<1970:
            return Style.WEATHERED,retail
        if kinds & {'house','detached','bungalow','villa','semidetached_house'}:
            return Style.VILLA,retail
        if kinds & {'residential','apartments','terrace','condominium'}:
            multifamily = kinds & {'apartments','terrace','condominium'} or number(tags.get('building:levels'))>3
            return (Style.TENEMENT if multifamily or material=='brick' else Style.VILLA),retail
        if material=='brick':
            return Style.TENEMENT,retail
        return Style.STUCCO,retail

    def frontage_edges(self,edges):
        # A door is often a vertex of a straight wall. Join only exposed
        # runs at that vertex, leaving the footprint and party walls intact.
        def joinable(left,right):
            start,end,base,external = left
            a,b,other,outside = right
            return (external and outside and base==other and np.array_equal(a,end) and
                    len(self.survey.doors.query(geo.Point(a),predicate='dwithin',distance=.04)) and
                    geo.Point(a).distance(geo.LineString([start,b]))<=.08)

        runs = []
        for edge in edges:
            if runs and joinable(runs[-1],edge):
                edge = (runs.pop()[0],*edge[1:])
            runs.append(edge)
        if len(runs)>1 and joinable(runs[-1],runs[0]):
            runs[0] = (runs.pop()[0],*runs[0][1:])
        return runs

    def frontage_score(self,tags,width,gap,toward):
        return gap+15*(toward<gap*.3)-min(width,22)*.33

    def frontage(self,poly,edges,tags,seed,bottom,top,style,shop,h):
        candidates = []
        solid = solid_front(tags)
        # Allow 8 cm of wall straightening plus one parcel grid cell.
        doors = self.survey.doors
        matched = {}
        for index,(a,b,base,external) in enumerate(edges):
            width = float(np.linalg.norm(b-a))
            if not external or width<.9:
                continue
            u = (b-a).astype(float)/width
            mid = geo.Point((a+b)*.5)
            road = self.street.geometries[self.street.nearest(mid)]
            q = road.interpolate(road.project(mid))
            gap = mid.distance(q)
            toward = np.dot(np.array(q.coords[0])-mid.coords[0],[u[1],-u[0]])
            score = self.frontage_score(tags,width,gap,toward)
            edge = geo.LineString((a,b))
            entries = []
            for j in doors.query(edge,predicate='dwithin',distance=.12):
                door = doors.geometries[j]
                x = edge.project(door)
                if .45<=x<=width-.45:
                    entries.append((door.coords[0] not in self.survey.main_doors,edge.distance(door),x,j))
            centers = []
            matched[index] = {}
            for _,_,x,j in sorted(entries):
                if all(abs(x-prev)>=.9 for prev in centers):
                    centers.append(x)
                    if getattr(self.survey,'door_tags',None):
                        matched[index][x] = self.survey.door_tags[j]
            if not centers and width<(1.9 if solid in ('shed','toilets') else 2.8):
                continue
            rank = (not centers,min(entries)[0] if entries else True,score)
            candidates.append((rank,index,a,u,width,tuple(centers)))
        if not candidates:
            return None,None
        _,index,a,u,width,entries = min(candidates,key=lambda row:row[0])
        y = float(self.city.elevation(a+u*width*.5))
        if top-y<(2.35 if solid else 2.7):
            return None,None
        levels = number(tags.get('building:levels'))
        floors = round(levels or h/(5.8 if style==Style.FACTORY else STOREY_HEIGHT))
        floors = min(max(1,floors),max(1,int((top-y)/2.69)))
        plan = Elevation(a.astype(float),u,width,bottom,y,top,floors,style,seed,shop,entries,0,poly)
        plan.domestic = bool(house(tags))
        plan.door_tags = matched[index]
        plan.side_tags = matched
        plan.side_entrances = {j:doors for _,j,_,_,_,doors in candidates if j!=index and doors}
        if solid=='toilets' or tags.get('building')=='static_caravan':
            plan.floors = 1
        # A solid door does not determine the height of a storage building.
        if not entries and (solid or style==Style.FACTORY):
            plan.secondary = True
            return None,plan
        if solid or tags.get('building')=='static_caravan':
            return index,plan
        # Recesses must stay inside narrow lots and out of courtyard voids.
        for depth in (3.,2.,1.2):
            if poly.covers(plan.rectangle(.20,width-.20,.03,depth)):
                plan.depth = depth
                break
        plan.recess = Recess.covered_walk(plan,self.covered)
        return index,plan

    def side_windows(self,plan,tags,a,b,width):
        if width<(7 if plan.style==Style.FACTORY else 2.3):
            return False
        # A tower end can fit a complete facade even when it is much
        # shorter than the main frontage. The street storey is separate.
        if is_hotel(tags) or (plan.floors>=5 and bay_count(plan.style,width)>=4):
            return True
        # A nearby cross street need not turn a short end into a glazed
        # facade. On raised parts the longest wall stands in for the front.
        return width>=plan.width*.9 or abs(((b-a)/width)@plan.along)>.88

    def blank_wall(self,a,b,tags):
        return 0

    @staticmethod
    def street_businesses(plan,selected,edges,tags):
        return {}

    def public_fronts(self,plan,selected,edges):
        return set()

    def frontage_finish(self,plan,tags):
        return None

    def solid_entrance(self,plan,kind):
        bays = []
        lintel = plan.street+min(plan.storey-.18,2.45)
        for x in sorted(plan.entrances):
            entry = plan.door_tags.get(x,{})
            layout = entrance_layout(entry)
            if layout is None:
                door = Door.WORKSHOP if kind=='shed' else Door.SERVICE if entry.get('entrance')=='service' else Door.PANEL
                layout = 16+door
            half = plan.half_width(x,2.6 if layout==32 else 1.15 if layout in (34,36) else .66)
            sill = plan.street-.15 if layout==32 else self.ground.height(plan.point(x,-.16),plan.recess)+.15
            bays.append(struct.pack('<fffBBBB',x-half,x+half,sill,layout,0,0,0))
        front = struct.pack('<fffBBfH',0,0,lintel,plan.recess,0,0,len(bays))
        return front+b''.join(bays)

    def entrance(self,plan,tags):
        entry = plan.door_tags.get(plan.entrance,{})
        lobby = (is_hotel(tags) and not plan.shop and len(plan.entrances)==1 and
                 entry.get('entrance')!='service' and entrance_layout(entry) is None)
        return street_plan(plan,self.ground,lobby=lobby)

    def architecture(self,tags,plan,use):
        return b'',0

    def facade(self,tags,plan):
        return b''

    def lots(self,poly,walls,tags,bottom,top,h,seed):
        # Aim for at least five bays per address. Prefer the street with the main
        # entrance when several sides of a block are long enough.
        outside = [(a,b,bottom,True) for a,b,neighbor in walls if neighbor is None]
        fronts = [edge for edge in self.frontage_edges(outside) if np.linalg.norm(edge[1]-edge[0])>=36]
        if not fronts or self.openings.intersects(poly):
            return []
        style,shop = self.style(poly,tags,seed)
        _,front = self.frontage(poly,fronts,tags,seed,bottom,top,style,shop,h)
        if not front or front.floors<2:
            return []
        # Cut at full precision so the new roof and collision edges meet
        # the same points as the clipped walls, including on oblique lots.
        poly = geo.set_precision(poly,0)
        coords = geo.get_coordinates(poly)-front.left
        along = coords@front.along
        depth = coords@front.inward
        doors = self.survey.doors
        entries = doors.query(poly.boundary,predicate='dwithin',distance=.12)
        centers = (geo.get_coordinates(doors.geometries[entries])-front.left)@front.along
        blocked = [(x-2.5,x+2.5) for x in centers]+[(x-.25,x+.25) for x in along]
        # The closest clear position is the ideal division or the edge of
        # a protected interval. Leave room for every remaining frontage.
        gaps = []
        start = 0
        for l,r in sorted(blocked):
            if l>start:
                gaps.append((start,l))
            start = max(start,r)
        for count in range(3 if front.width>=54 else 2,1,-1):
            cuts = []
            for n in range(1,count):
                ideal = front.width*n/count
                low = (cuts[-1] if cuts else 0)+15
                high = front.width-(count-n)*15
                choices = [max(l,low,min(ideal,r,high)) for l,r in gaps if l<=high and r>=low]
                if not choices:
                    break
                cuts.append(min(choices,key=lambda x:abs(x-ideal)))
            if len(cuts)!=count-1:
                continue
            bounds = [along.min()-1,*cuts,along.max()+1]
            lots = [poly.intersection(front.rectangle(l,r,depth.min()-1,depth.max()+1))
                    for l,r in zip(bounds,bounds[1:])]
            if any(lot.geom_type!='Polygon' or lot.area<60 for lot in lots):
                continue
            # Clip matched walls without losing neighbours across the original boundary.
            sides = [[] for lot in lots]
            for a,b,neighbor in walls:
                lo,hi = (np.array([a,b])-front.left)@front.along
                points = [a]
                for x in cuts if lo<hi else reversed(cuts):
                    if min(lo,hi)<x<max(lo,hi):
                        points.append((a+(b-a)*((x-lo)/(hi-lo))).astype('<f4'))
                points.append(b)
                for start,end in zip(points,points[1:]):
                    mid = ((start+end)*.5-front.left)@front.along
                    sides[np.searchsorted(cuts,mid)].append((start,end,neighbor))
            return list(zip(lots,sides))
        return []

    def build(self,i,poly,h,minimum):
        bottom,top,loops = self.structures[i]
        tags = self.tags[i]
        seed = building_seed(poly)
        walls = list(self.wall_neighbors(loops,minimum))
        lots = []
        # A street row already defines individual addresses, including wide halls.
        if not (minimum or tags.get('platted') or tags.get('authored_address') or tags.get('skybridge') or self.survey.open_roof(tags) or
                solid_front(tags) or Survey.garage(tags)):
            lots = self.lots(poly,walls,tags,bottom,top,h,seed)
        if not lots:
            self.build_lot(poly,h,minimum,bottom,top,walls,tags,seed)
            return
        self.counts[f'{len(lots)}-way splits'] += 1
        shops = [[] for lot in lots]
        for point,tenant in tags.get('shops',()):
            owner = min(range(len(lots)),key=lambda j:lots[j][0].distance(point))
            shops[owner].append((point,tenant))
        # Keep one original roofline. Step adjacent lots in whole storeys
        # without raising a podium into an existing tower or bridge.
        steps = [(j+(seed>>8))%len(lots) for j in range(len(lots))]
        for j,(lot,_) in enumerate(lots):
            if len(self.overhead.query(lot,predicate='intersects')):
                steps[j] = 0
        for j,(lot,sides) in enumerate(lots):
            local = dict(tags,shops=shops[j])
            rise = steps[j]*self.storey
            levels = number(tags.get('building:levels'))
            if levels:
                local['building:levels'] = levels+steps[j]
            # Only the taller lot owns the exposed portion of a party wall.
            returns = []
            for k,(other,_) in enumerate(lots):
                if steps[k]>=steps[j]:
                    continue
                shared = orient(lot).boundary.intersection(other.boundary)
                for line in geo.get_parts(shared):
                    points = np.asarray(line.coords,dtype='<f4')
                    for a,b in zip(points,points[1:]):
                        if not np.array_equal(a,b):
                            returns.append((a,b,top+steps[k]*self.storey,top+rise))
            if len(tags.get('roof_mesh',())):
                local['roof_mesh'] = roof(lot,tags,self.storey)
            # The façade selector mixes the seed. A step of two still moves
            # the next lot onto another photo.
            self.build_lot(lot,h+rise,minimum,bottom,top+rise,sides,local,seed+2*j,
                           returns=returns,inset=steps[j]%2==1)

    def build_lot(self,poly,h,minimum,bottom,top,walls,tags,seed,*,returns=(),inset=False):
        self.skyline.append((poly,h,minimum))
        x,z = poly.centroid.coords[0]
        key = self.city.cell((x,z))
        data = self.cells[key]
        shelter = self.survey.open_roof(tags)
        solid_kind = solid_front(tags)
        if shelter:
            style,shop = Style.MODERN,False
            station = tags if tags.get('amenity')=='fuel' else None
            use = FUEL if station else SHELTER
            self.counts['fuel' if use==FUEL else 'shelter'] += 1
        elif tags.get('skybridge'):
            style,shop,use = Style.OFFICE,False,SKYBRIDGE
            self.counts['skybridges'] += 1
        elif Survey.garage(tags):
            style,shop,use = Style.MODERN,False,GARAGE
            self.counts['parking structures'] += 1
        elif solid_kind:
            style = Style.STUCCO if solid_kind=='toilets' else Style.FACTORY
            shop,use = False,ENCLOSED
            self.counts[solid_kind] += 1
        else:
            style,shop = self.style(poly,tags,seed)
            use = HOTEL if is_hotel(tags) else RETAIL if shop else ENCLOSED
        self.counts[style.name] += 1
        self.counts['mapped'] += bool(tags)
        edges,solid = [],list(returns)
        for a,b,neighbor in walls:
            if shelter:
                solid.append((a,b,bottom,top))
                continue
            base = bottom
            if neighbor is not None:
                other,crest = self.structures[neighbor][:2]
                if min(other,top)-base>=.01:
                    solid.append((a,b,base,min(other,top)))
                base = max(base,crest)
            if top-base>=.01:
                edges.append((a,b,base,neighbor is None))
        if not minimum and not shelter:
            edges = self.frontage_edges(edges)
        if self.openings.intersects(poly):
            edges,solid = open_walls(edges,solid,top,self.openings)
        raised = minimum or use==SKYBRIDGE
        selected,plan = (None,None) if raised or shelter else self.frontage(poly,edges,tags,seed,bottom,top,style,shop,h)
        if use==GARAGE:
            # Access lanes have already cut their openings. The remaining
            # walls can also have independent mapped pedestrian entrances.
            solid_kind = 'parking'
            if not plan or not plan.entrances:
                selected,plan = None,None
            else:
                plan.depth,plan.recess = 0,Recess.FLUSH
        if not plan and not shelter and use!=GARAGE and edges and (raised or any(not e[3] for e in edges)):
            # A tower surrounded by its podium has no street entrance.
            # Keep its floor grid so each wall can start above its neighbour.
            street = bottom if raised else bottom+1
            levels = number(tags.get('building:levels'))-number(tags.get('building:min_level'))
            floors = max(1,min(round(levels if levels>0 else (top-street)/STOREY_HEIGHT),int((top-street)/2.69)))
            a,b,_,_ = max(edges,key=lambda edge:np.linalg.norm(edge[1]-edge[0]))
            width = float(np.linalg.norm(b-a))
            plan = Elevation(a.astype(float),(b-a).astype(float)/width,width,bottom,street,top,
                             floors,style,seed,False,(),0,poly,secondary=True)
        # Reuse the walkable setback, including its floor and collision.
        # Leave mapped doors, covered paths and shallow lots in place.
        if (inset and selected is not None and not plan.entrances and not plan.recess
                and plan.width>9 and plan.depth>=Recess.INSET.depth):
            plan.recess = Recess.INSET
        businesses,returns = {},set()
        if selected is not None and (not solid_kind or use==GARAGE):
            businesses = self.street_businesses(plan,selected,edges,tags)
            if not solid_kind and plan.style!=Style.FACTORY and not plan.recess:
                returns = self.public_fronts(plan,selected,edges)
        if businesses:
            tags = dict(tags,shops=businesses.get(selected,[]))
            plan.shop = bool(tags['shops'] or 'hotel_sign' in tags)
            if use==ENCLOSED and any(businesses.values()):
                use = RETAIL
                shop = True
        self.counts['retail'] += shop
        extra,rise = self.architecture(tags,plan,use)
        facade = self.facade(tags,plan)
        self.collision(poly,bottom,top+rise,plan)
        if plan and plan.core:
            l,r = plan.core
            self.solid(plan.rectangle(l,r,.28,1.92),top,top+(1.65 if r-l>3 else .85))
        # Split courtyards into simple outlines. The runtime triangulates each
        # roof with the same winding and contour rules as the pavement.
        contours = [next(rings(part)) for part in simple_rings(poly)]
        street = float(self.city.elevation([x,z])) if shelter else plan.street if plan else bottom
        floors = plan.floors if plan else 1
        if use==GARAGE:
            street = bottom if minimum else bottom+1
            levels = number(tags.get('parking:levels')) or (number(tags.get('building:levels'))-number(tags.get('building:min_level')))
            floors = max(1,min(round(levels or (top-street)/3.2),int((top-street)/2.3)))
            if plan:
                plan.street,plan.floors = street,floors
        # Preserve the residential use of an enclosed block independently
        # of its architectural style. A brick or older office can share it.
        if use==ENCLOSED and not solid_kind:
            part = tags.get('building:part')
            kind = part if part and part!='yes' else tags.get('building:use') or tags.get('building')
            home = house(tags)
            if home:
                use = home.code
            elif kind in ('apartments','condominium','residential'):
                use = APARTMENTS
        art = tags.get('district_art',0)
        data.extend(struct.pack('<fffIBBBBHH',bottom,top,street,seed,
                                style,floors,plan.upkeep if plan else 0,
                                use | (32 if extra else 0) | (64 if facade else 0) | (128 if art else 0),
                                len(contours),len(edges)+len(solid)))
        if art:
            data.append(art)
        data.extend(extra)
        data.extend(facade)
        for ring in contours:
            data.extend(struct.pack('<H',len(ring)))
            data.extend(ring.tobytes())
        if use==FUEL:
            colour = station.get('colour','').lower()
            data.append({'orange':1,'blue':2,'red':3}.get(colour,0))
        if shelter:
            data.extend(self.supports(poly,bottom,use==FUEL))
        at_grade = not raised and not shelter and use!=GARAGE
        if at_grade:
            self.roofs.append((poly,top+rise))

        domestic = bool(house(tags)) and use == house(tags).code
        def wall(a,b,base,crest,kind):
            u,v = (b-a)/np.linalg.norm(b-a)
            data.extend(struct.pack('<6fB',*a,*b,base,crest,kind))
            if at_grade and kind in (0,1,2,3,8,9) and crest==top:
                self.roof_checks.append((key,len(data)-1,a,b,base,crest))
            self.shades.append((key,len(data)))
            data.extend(bytes(4))
            if domestic:
                # Signed terrain elevations at the ends of the wall. Keep the
                # regular floor grid while fitting ground-floor openings on hills.
                data.extend(struct.pack('<ff',*self.city.elevation(np.array([a,b]))))
            for x,z,y in ((*a,base),(*b,base),(*a,crest),(*b,crest)):
                self.probes.append((x,y,z,v,0,-u))
        for a,b,base,crest in solid:
            wall(a,b,base,crest,0)
        # A return can fit the lot polygon yet look straight into the public
        # arcade or the stair core. Keep these out of its ground-floor bays.
        available = poly
        if plan and (plan.recess or plan.shop):
            # Reserve the shop rooms behind the public walkway as well.
            depth = plan.recess.depth+2.65
            available = available.difference(plan.rectangle(-.01,plan.width+.01,-.01,depth))
        elif plan and plan.core:
            available = available.difference(plan.rectangle(*plan.core,0,1.92))
        for j,(a,b,base,external) in enumerate(edges):
            width = float(np.linalg.norm(b-a))
            if j==selected or j in returns or (plan and j in plan.side_entrances):
                # A cut for a vehicle lane separates two independent shop fronts.
                local = tags
                if j!=selected:
                    local = dict(tags,shops=businesses.get(j,[]))
                    local.pop('hotel_sign',None)
                front = plan if j==selected else replace(
                    plan,left=a.astype(float),along=(b-a).astype(float)/width,width=width,
                    entrances=plan.side_entrances.get(j,()),door_tags=plan.side_tags.get(j,{}),depth=0,
                    shop=bool(local['shops']),recess=Recess.FLUSH,
                    footprint=available,side_entrances={})
                opaque = solid_kind is not None and use!=GARAGE
                tenants = self.premises(front,local) if j!=selected and front.shop else []
                finish = self.frontage_finish(front,tags) if j==selected and not opaque else None
                # Unassigned public faces share a shop only at an adjoining corner.
                storefront = tenants or j in returns
                wall(a,b,base,top,9 if storefront else 8 if j!=selected else 3 if finish else 1)
                if storefront:
                    data.append(len(tenants))
                    data.extend(self.shop_records(tenants))
                if finish:
                    data.extend(finish)
                data.extend(self.solid_entrance(front,solid_kind) if opaque else self.entrance(front,local))
                self.counts['frontage' if j==selected else 'side entrances'] += 1
                if opaque or use==GARAGE or style in (Style.GOTHIC,*SOLID_LANDMARK_STYLES):
                    data.extend(struct.pack('<ffH',0,width,0))
                else:
                    data.extend(architectural_runs(front,0,width))
            elif plan and not solid_kind and style not in (Style.GOTHIC,*SOLID_LANDMARK_STYLES) and (external or top-base>=plan.storey) and self.side_windows(plan,tags,a,b,width):
                wall(a,b,base,top,2)
                side = replace(plan,left=a.astype(float),along=(b-a).astype(float)/width,
                               width=width,bottom=base,depth=0,shop=False,secondary=True,
                               entrances=(),side_entrances={},recess=Recess.FLUSH)
                ground = replace(side,footprint=available) if available is not poly else None
                data.extend(architectural_runs(side,0,width,ground))
                self.counts['secondary elevations'] += 1
            else:
                wall(a,b,base,top,self.blank_wall(a,b,tags) if external and not minimum and use!=GARAGE else 0)

    def compile(self,output,buildings):
        for i,row in enumerate(buildings):
            self.register(i,*row)
        for i,tags in enumerate(self.tags):
            if tags.get('skybridge'):
                self.snap_skybridge(i,buildings)
        self.overhead = geo.STRtree([p for (p,_,minimum),tags in zip(buildings,self.tags)
                                     if minimum or tags.get('skybridge')])
        for i,row in enumerate(buildings):
            self.build(i,*row)
        # Terrain and façade ambient light share the final roof heights.
        buildings[:] = self.skyline
        light = Skyline(self.city.low,buildings)
        samples = light.samples(np.asarray(self.probes,dtype='<f4'),self.city)
        for (key,offset),shade in zip(self.shades,np.rint(samples[:,0]*255).astype('u1').reshape(-1,4)):
            self.cells[key][offset:offset+4] = shade.tobytes()
        # Only the finished lots know the heights of stepped roofs. Work
        # backwards after shading so inserting a datum preserves earlier offsets.
        roofs = NearbyRoofs(self.roofs)
        for key,offset,a,b,base,crest in reversed(self.roof_checks):
            height = roofs.facing(a,b,base,crest)
            if height is not None:
                cell = self.cells[key]
                cell[offset] |= 128
                cell[offset+5:offset+5] = struct.pack('<f',height)
                self.counts['walls facing lower roofs'] += 1
        print(dict(self.counts),flush=True)
        packets = [pack(self.cells[k]) if k in self.cells else b'' for k in range(int(np.prod(-self.city.low//50)))]
        with (output/'buildings.plan').open('wb') as f:
            f.write(struct.pack(f'<4sii{len(packets)}I',b'VBP6',*self.city.low,*map(len,packets)))
            f.writelines(packets)
        with (output/'buildings.bin').open('wb') as f:
            f.write(struct.pack('<4sI',b'BLD2',self.solids))
            f.write(self.city.collision)
