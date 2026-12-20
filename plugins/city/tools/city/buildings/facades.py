"""Fit the cladding and entrances of an authored building."""
import struct

import numpy as np
from shapely.geometry import Point

from city.buildings.architecture import Style, entrance_layout, street_plan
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
    def style(self,poly,tags,seed):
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
        entry = plan.door_tags.get(plan.entrance,{})
        if (not plan.shop and plan.style in (Style.OFFICE,Style.MODERN) and
                len(plan.entrances)==1 and plan.width>=6 and not Survey.garage(tags) and
                entry.get('entrance')!='service' and entrance_layout(entry) is None):
            return street_plan(plan,self.ground,lobby=True)
        return super().entrance(plan,tags)

    def volume(self,i,poly,h,minimum,y):
        tags,bottom,top = super().volume(i,poly,h,minimum,y)
        mesh = roof(poly,tags,STOREY_HEIGHT)
        # Building height includes the roof. Never move a surveyed tip upwards
        # or put the eaves below the base of a raised part.
        if len(mesh):
            rise = float(mesh[:,:,1].max())
            if top-rise>=bottom+2:
                top -= rise
            else:
                mesh = np.empty((0,3,3))
        tags['roof_mesh'] = mesh
        return tags,bottom,top

    def architecture(self,tags,plan,use):
        mesh = tags['roof_mesh']
        material = finish(tags)
        if not len(mesh) and not material:
            return b'',0
        data = struct.pack('<BHB',material,len(mesh),0)+mesh.astype('<f4').tobytes()
        return data,mesh[:,:,1].max() if len(mesh) else 0

    def side_windows(self,plan,tags,a,b,width):
        if self.profile(tags):
            return width>=2.3
        return super().side_windows(plan,tags,a,b,width)

    def facade(self,tags,plan):
        return self.facade_record(tags,self.premises(plan,tags))
