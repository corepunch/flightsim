"""Fit the cladding and entrances of an authored building."""
import struct

import numpy as np
from shapely import union_all
from shapely.geometry import LineString, Point, Polygon

from city.buildings.architecture import Style, entrance_layout, street_plan
from city.buildings.houses import house, sheltered_door
from city.buildings.premises import Premises, Profile, SurveyBuildings, shop_label, storefront
from city.survey import STOREY_HEIGHT, Survey
from city.buildings.roofs import roof, finish


def retail_front(tags):
    # A building type supplies a frontage, never a point to project onto
    # the nearest wall. Specific use and part tags override the outline.
    part = tags.get('building:part')
    use = part if part and part!='yes' else tags.get('building:use',tags.get('building'))
    if use not in ('retail','shop','supermarket','kiosk') or tags.get('hotel_sign'):
        return False
    return storefront(tags,retail=True)


class DistrictBuildings(SurveyBuildings):
    def faces_path(self,a,b,out):
        # A cross-block walk can pass the back of a whole row. Require the
        # same path across the middle half of the wall, clear of other wings.
        mid = Point((a+b)*.5)
        for path,width in self.survey.paths:
            reach = width/2+14
            if not path.dwithin(mid,reach):
                continue
            left,right = a+.25*(b-a),a+.75*(b-a)
            rays = [LineString([p+out*.15,p+out*reach]) for p in (left,right)]
            hits = [ray.intersection(path) for ray in rays]
            if any(hit.is_empty or hit.geom_type!='Point' for hit in hits):
                continue
            if hits[0].distance(hits[1])>1.2*np.linalg.norm(right-left):
                continue
            gap = Polygon([rays[0].coords[0],rays[1].coords[0],hits[1].coords[0],hits[0].coords[0]])
            if not any(index.query(gap,predicate='intersects').size
                       for index in (self.survey.footprints,self.ground.roads)):
                return True
        return False

    def public_fronts(self,plan,selected,edges):
        # A street return has a continuous walk out to the curb at both
        # ends. A yard beside the main street must not become a shop.
        def faces_street(p,out):
            start = Point(p+out*.05)
            ray = LineString([start,p+out*10])
            roads,walks = self.ground.roads,self.ground.walks
            for k in roads.query(ray,predicate='intersects'):
                gap = start.distance(ray.intersection(roads.geometries[k]))
                if gap<.5:
                    continue
                walk = LineString([start,p+out*gap])
                for i in walks.query(walk,predicate='intersects'):
                    walk = walk.difference(walks.geometries[i])
                if walk.length<.05:
                    return True
            return False

        start,end,_,_ = edges[selected]
        result = set()
        for j,(a,b,_,external) in enumerate(edges):
            if j==selected or not external or j in plan.side_entrances:
                continue
            width = np.linalg.norm(b-a)
            if width<2.8:
                continue
            u = (b-a)/width
            out = np.array([u[1],-u[0]])
            if self.faces_path(a,b,out):
                result.add(j)
                continue
            turn = plan.along@out
            if not ((turn>.20 and np.linalg.norm(a-end)<.04) or
                    (turn<-.20 and np.linalg.norm(b-start)<.04)):
                continue
            if all(faces_street(a+f*(b-a),out) for f in (.25,.75)):
                result.add(j)
        return result

    def style(self,poly,tags,seed):
        landmark=tags.get('landmark_style')
        if landmark:
            style={'art-deco':Style.ART_DECO,'grand-hotel':Style.GRAND_HOTEL,'gothic':Style.GOTHIC}[landmark]
            return style,bool(tags['shops'] or 'hotel_sign' in tags or retail_front(tags))
        home = house(tags)
        if home:
            return home.style,False
        style,_ = super().style(poly,tags,seed)
        profile = self.profile(tags)
        if profile and profile[0]!=Profile.PAINT:
            style = Style.OFFICE if profile[0]==Profile.METAL else Style.TENEMENT
        return style,bool(tags['shops'] or 'hotel_sign' in tags or retail_front(tags))

    @staticmethod
    def street_businesses(plan,selected,edges,tags):
        groups = SurveyBuildings.street_businesses(plan,selected,edges,tags)
        # A shop may have several doors. Keep them on their own wall and
        # only supply a generic display when that wall has no tenant.
        for j in (selected,*plan.side_entrances):
            if groups.get(j) or (j==selected and 'hotel_sign' in tags):
                continue
            doors = [(x,t) for x,t in plan.side_tags.get(j,{}).items()
                     if t.get('entrance')=='shop' and storefront(t,retail=True)]
            if doors:
                a,b,_,_ = edges[j]
                width = np.linalg.norm(b-a)
                x,entry = min(doors,key=lambda d:abs(d[0]-width/2))
                groups[j] = [(Point(a+(b-a)*(x/width)),entry)]
        return groups

    @staticmethod
    def premises(plan,tags):
        if plan and plan.shop and not plan.secondary and not tags['shops'] and retail_front(tags):
            return [(1.,Premises.SHOP,shop_label(tags))]
        return SurveyBuildings.premises(plan,tags)

    def entrance(self,plan,tags):
        # Keep the wider entrance to a single public office lobby.
        # Keep the surveyed layout for service, revolving and garage doors.
        home = house(tags)
        if home:
            porch = sheltered_door(plan,home,self.ground,self.survey.footprints,self.solid)
            self.counts['residential porches'] += bool(porch)
            return street_plan(plan,self.ground,home=home,porch=porch)
        entry = plan.door_tags.get(plan.entrance,{})
        if (not plan.shop and plan.style in (Style.OFFICE,Style.MODERN,Style.ART_DECO,Style.GRAND_HOTEL) and
                len(plan.entrances)==1 and plan.width>=6 and not Survey.garage(tags) and
                entry.get('entrance')!='service' and entrance_layout(entry) is None):
            return street_plan(plan,self.ground,lobby=True)
        return super().entrance(plan,tags)

    def volume(self,i,poly,h,minimum,y):
        tags,bottom,top = super().volume(i,poly,h,minimum,y)
        home = house(tags)
        if home:
            tags.setdefault('roof:material',home.roof)
        mesh = roof(poly,tags,STOREY_HEIGHT)
        # Building height includes the roof. Never move a surveyed tip upwards
        # or put the eaves below the base of a raised part.
        if len(mesh):
            rise = float(mesh[:,:,1].max())
            if top-rise>=bottom+2:
                top -= rise
            else:
                mesh = np.empty((0,3,3))
        if tags.get('platted') and tags.get('roof:shape')!='flat' and not len(mesh):
            # The authored height includes an attic allowance. If its roof
            # cannot be triangulated, keep the full actual floor grid and
            # the correct eaves rather than stretching an extra blank band.
            top = max(bottom+2.7,top-float(tags.get('roof:height',0)))
        tags['roof_mesh'] = mesh
        return tags,bottom,top

    def architecture(self,tags,plan,use):
        mesh = tags['roof_mesh']
        material = finish(tags)
        if not len(mesh) and not material:
            return b'',0
        data = struct.pack('<BHB',material,len(mesh),0)+mesh.astype('<f4').tobytes()
        return data,mesh[:,:,1].max() if len(mesh) else 0

    def faces_open_street(self,a,b):
        """True when the outward side of the wall reaches a road before another building."""
        width = float(np.linalg.norm(b-a))
        if width < 1.55:
            return False
        out = np.array([(b-a)[1], -(b-a)[0]])/width
        mid = (a+b)*.5
        start = Point(mid+out*.2)
        ray = LineString([start, mid+out*16])
        roads = self.ground.roads
        best = None
        for k in roads.query(ray, predicate='intersects'):
            hit = ray.intersection(roads.geometries[k])
            if hit.is_empty:
                continue
            gap = start.distance(hit)
            if best is None or gap < best:
                best = gap
        if best is None or best > 14:
            return False
        clearance = LineString([start, mid+out*max(.3, best-.05)])
        return not self.survey.footprints.query(clearance, predicate='intersects').size

    def exposed_corner_return(self,plan,tags,a,b,width):
        """An exposed return visible from its own adjoining public street.

        A wall perpendicular to the main frontage can have a wide open
        side yard and a clear diagonal view from the street, although the
        existing normal ray sees only the lawn. This is visibility, not
        an address or a public-access claim through private land.
        """
        if not getattr(self.survey,'exposed_side_windows',False):
            return False
        if plan.floors<2 or width<5.5 or plan.domestic or plan.secondary or plan.recess or not plan.entrances:
            return False
        part=tags.get('building:part')
        kind=part if part and part!='yes' else tags.get('building:use') or tags.get('building')
        if plan.style in (Style.FACTORY,Style.VILLA) or kind in ('industrial','warehouse','factory','hangar','shed','garage'):
            return False
        if not (plan.shop or kind in ('apartments','condominium','residential','office','commercial','retail')):
            return False
        if plan.door_tags.get(plan.entrance,{}).get('entrance')=='garage':
            return False
        along=(b-a)/width
        out=np.array([along[1],-along[0]])
        front=np.array([plan.along[1],-plan.along[0]])
        corners=(plan.left,plan.left+plan.along*plan.width)
        # Only a genuine main corner return, never an inward wing edge.
        if abs(along@plan.along)>.55 or min(np.linalg.norm(x-y) for x in (a,b) for y in corners)>.08:
            return False
        # Both a party wall and a narrow alley fail the continuous exterior
        # apron, even if a single diagonal line can reach a public street.
        left,right=a+along*.32,b-along*.32
        apron=Polygon([left+out*.18,right+out*.18,right+out*8,left+out*8])
        if self.survey.footprints.query(apron,predicate='intersects').size:
            return False
        reveal=Polygon([left-out*.03,right-out*.03,right-out*.32,left-out*.32])
        if not plan.footprint.covers(reveal):
            return False
        direction=out+front
        direction/=np.linalg.norm(direction)
        for fraction in (.2,.5,.8):
            at=a+(b-a)*fraction
            start=Point(at+out*.18)
            ray=LineString([start,at+direction*26])
            distances=[]
            for index in self.drives.query(ray,predicate='intersects'):
                hit=ray.intersection(self.drives.geometries[index])
                if not hit.is_empty:
                    distances.append(start.distance(hit))
            if not distances or min(distances)<1:
                return False
            sight=LineString([start,ray.interpolate(min(distances))])
            if self.survey.footprints.query(sight,predicate='intersects').size:
                return False
            # At the actual street axis the preceding line must cross real
            # paved sidewalk, not merely an isolated apron or private lawn.
            for index,minimum in ((self.ground.walks,.7),(self.ground.roads,1)):
                patches=[index.geometries[i].intersection(sight) for i in index.query(sight,predicate='intersects')]
                if not patches or union_all(patches).length<minimum:
                    return False
        return True

    def side_windows(self,plan,tags,a,b,width):
        if house(tags):
            if width>=2.3:
                return True
            if width<1.55 or not self.faces_open_street(a,b):
                return False
            # A narrow return on the *road* side of a projecting wing can take a
            # single sash. Test its actual reveal before cutting a concave corner.
            u=(b-a)/width
            inside=np.array([-u[1],u[0]])
            l,r=a+u*.32,b-u*.32
            return plan.footprint.covers(Polygon([l+inside*.03,r+inside*.03,r+inside*.22,l+inside*.22]))
        if self.profile(tags):
            return width>=2.3
        if width < (3 if plan.style==Style.FACTORY else 1.55):
            return False
        out = np.array([(b-a)[1], -(b-a)[0]])/width
        # A wall you can see from the street or a path gets windows. The side
        # of a party wall, and a wall that only faces the next building
        # across a service slot, stays masonry.
        if self.faces_path(a,b,out) or self.faces_open_street(a,b):
            return True
        if super().side_windows(plan,tags,a,b,width):
            return True
        if self.exposed_corner_return(plan,tags,a,b,width):
            self.counts['exposed side returns'] += 1
            return True
        return False

    def blank_wall(self,a,b,tags):
        """Exposed industrial flanks beyond a wide real working forecourt.

        Only an already blank exterior wall may receive a service-wall
        finish. Three clear outward rays must meet actual roadway here;
        party walls, recesses behind another wing and remote stock walls
        remain unchanged. The service flag is opaque art, not an entrance.
        """
        kind=tags.get('building:use',tags.get('building'))
        part=tags.get('building:part')
        industrial={'industrial','warehouse','factory','hangar','shed'}
        span=b-a;width=float(np.linalg.norm(span))
        if (kind not in industrial and part not in industrial) or width<12:
            return super().blank_wall(a,b,tags)
        out=np.array([span[1],-span[0]])/width
        for fraction in (.18,.5,.82):
            at=a+span*fraction;start=Point(at+out*.18)
            ray=LineString([start,at+out*32])
            hits=[]
            for k in self.ground.roads.query(ray,predicate='intersects'):
                hit=ray.intersection(self.ground.roads.geometries[k])
                if not hit.is_empty:hits.append(start.distance(hit))
            if not hits or min(hits)<.6 or min(hits)>30:return super().blank_wall(a,b,tags)
            clearance=LineString([start,at+out*(min(hits)+.15)])
            if self.survey.footprints.query(clearance,predicate='intersects').size:return super().blank_wall(a,b,tags)
        return 4  # existing LCBuildingWall.serviceWall; no opening record follows

    def facade(self,tags,plan):
        return self.facade_record(tags,self.premises(plan,tags))
