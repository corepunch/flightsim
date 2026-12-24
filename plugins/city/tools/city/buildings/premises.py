"""Ground-floor businesses and displays."""
from enum import IntEnum
import re
import struct

import numpy as np
from PIL import ImageColor

from city.survey import Survey
from city.buildings.architecture import entrance_layout, street_plan
from city.buildings.compiler import BuildingCompiler, is_hotel


DINING = {'cafe','bar','pub','restaurant','fast_food','ice_cream'}
COUNTERS = {'bank','pharmacy','post_office','cinema','theatre'}


class Profile(IntEnum):
    STANDARD = 0
    METAL = 1
    MASONRY = 2
    PAINT = 3


class Premises(IntEnum):
    SHOP = 0
    DINING = 1
    HOTEL = 2
    BAKERY = 3
    SERVICES = 4


def storefront(tags,*,retail=False):
    if '0' not in str(tags.get('level',tags.get('addr:floor','0'))).split(';'):
        return False
    return (tags.get('shop','yes' if retail else 'no') not in ('no','vacant','closed','empty')
            or tags.get('amenity') in DINING|COUNTERS or tags.get('office')=='estate_agent')


def premises(tags):
    if tags.get('amenity') in DINING:
        return Premises.DINING
    if tags.get('shop') in ('bakery','pastry','confectionery','chocolate'):
        return Premises.BAKERY
    if tags.get('amenity') in COUNTERS or tags.get('office')=='estate_agent':
        return Premises.SERVICES
    return Premises.SHOP


def shop_label(tags):
    # Only category words belong on the fictional city's signs. Never
    # export an arbitrary tag value, even for an unfamiliar shop type.
    labels = {'convenience':'Market','copyshop':'Copy Center','mobile_phone':'Mobile',
              'department_store':'Department Store','mall':'Shopping Center','chemist':'Pharmacy',
              'newsagent':'Newsstand','variety_store':'Variety Store','gift':'Gifts'}
    if tags.get('shop') in labels:
        return labels[tags['shop']]
    if tags.get('amenity') in DINING:
        cuisines = tags.get('cuisine','').split(';')
        if len(cuisines)==1 and cuisines[0] in ('pizza','burger','sushi','coffee','sandwich'):
            return cuisines[0].title()
    for key in ('amenity','shop'):
        category = tags.get(key)
        if category in DINING | COUNTERS | {
                'bakery','books','camera','clothes','shoes','beauty','hairdresser','jewelry',
                'florist','optician','pastry','confectionery','chocolate','supermarket','deli',
                'furniture','electronics','laundry','dry_cleaning','tailor','bicycle','sports',
                'video','hardware','alcohol','second_hand','pawnbroker','greengrocer','money_transfer',
                'coffee','watches','cosmetics','fabric','music','stationery','repair','tobacco'}:
            return category.replace('_',' ').title()
    return 'Real Estate' if tags.get('office')=='estate_agent' else 'Shop'


def same_address(tenant,entry):
    return (tenant.get('addr:housenumber') and tenant['addr:housenumber']==entry.get('addr:housenumber')
            and (not tenant.get('addr:street') or entry.get('addr:street')==tenant['addr:street']))


HOTEL_FRONTS = ('hotel:arcade','hotel:court','hotel:marble','hotel:canopy')


def lodging_identity(placed,center,seed,radius=120.0):
    """Reuse distant chain identities, separating neighbors across cell edges."""
    x,y=center
    start=(int(seed) ^ (int(seed)>>13))%len(HOTEL_FRONTS)
    candidates=HOTEL_FRONTS[start:]+HOTEL_FRONTS[:start]
    def clearance(name):
        return min([radius*radius]+[(x-a)**2+(y-b)**2 for (a,b),n in placed if n==name])
    return max(candidates,key=clearance)


class SurveyBuildings(BuildingCompiler):
    def build_lot(self,poly,h,minimum,bottom,top,walls,tags,seed,**kwargs):
        if not minimum and tags.get('hotel_sign')=='Hotel':
            # Final parcels, after splitting surveyed volumes, in stable cook
            # order: both faces of one corner lease inherit one identity.
            if not hasattr(self,'lodging_fronts'):
                self.lodging_fronts=[]
            center=tuple(poly.centroid.coords[0][:2])
            name=lodging_identity(self.lodging_fronts,center,seed)
            self.lodging_fronts.append((center,name))
            tags=dict(tags,hotel_sign=name)
        return super().build_lot(poly,h,minimum,bottom,top,walls,tags,seed,**kwargs)

    @staticmethod
    def profile(tags):
        if Survey.garage(tags):
            return None
        material = tags.get('building:material')
        color = tags.get('building:colour','')
        if color.lower() in ImageColor.colormap:
            color = ImageColor.colormap[color.lower()]
        if not re.fullmatch(r'#[0-9A-Fa-f]{6}',color):
            return None
        if material=='metal':
            return Profile.METAL,bytes.fromhex(color[1:])
        if material in ('brick','masonry'):
            return Profile.MASONRY,bytes.fromhex(color[1:])
        return Profile.PAINT,bytes.fromhex(color[1:])

    def facade_record(self,tags,fronts):
        profile = self.profile(tags)
        if not (profile or fronts):
            return b''
        kind,color = profile or (Profile.STANDARD,b'')
        # VBP6 reserves a byte for the length of the former building label.
        return struct.pack('<B3sBB',kind,color,0,len(fronts))+self.shop_records(fronts)

    def volume(self,i,poly,h,minimum,y):
        source,base,top = super().volume(i,poly,h,minimum,y)
        occupants = [] if minimum else [self.survey.uses[j] for j in sorted(
            self.tenants.query(poly,predicate='contains'))]
        shops = [(p,t) for p,t in occupants if storefront(t)]
        if not minimum and not shops and storefront(source):
            # A retail polygon may contain several building volumes.
            for j in self.survey.footprints.query(poly,predicate='intersects'):
                if storefront(self.survey.tags[j]):
                    point = self.survey.footprints.geometries[j].representative_point()
                    if poly.contains(point):
                        shops.append((point,self.survey.tags[j]))
        tags = dict(source,shops=shops)
        if not minimum and is_hotel(source):
            tags['hotel_sign'] = 'Hotel'
        self.counts['buildings'] += bool(source)
        return tags,base,top

    @staticmethod
    def street_businesses(plan,selected,edges,tags):
        if not tags.get('shops'):
            return {}
        # Match the address first. Otherwise project inside a continuous
        # exterior segment. A garage opening or corner ends the segment.
        walls = {}
        for j,(a,b,base,external) in enumerate(edges):
            width = np.linalg.norm(b-a)
            if external and (j==selected or j in plan.side_entrances or width>=2.8):
                walls[j] = a,(b-a)/width,width
        groups = {selected:[]}
        for point,tenant in tags.get('shops',()):
            choices = []
            for j,(a,u,width) in walls.items():
                delta = np.subtract(point.coords[0],a)
                x = delta@u
                match = any(same_address(tenant,entry) for entry in plan.side_tags.get(j,{}).values())
                foot = np.clip(x,0,width)
                choices.append((not match,float(np.linalg.norm(delta-u*foot)),j,foot==x))
            choices.sort()
            if not choices or len(choices)>1 and choices[0][:2]==choices[1][:2]:
                continue
            unmatched,_,j,inside = choices[0]
            if unmatched and not inside:
                continue
            groups.setdefault(j,[]).append((point,tenant))
            if j!=selected:
                plan.side_entrances.setdefault(j,())
                plan.side_tags.setdefault(j,{})
        return groups

    def entrance(self,plan,tags):
        entry = plan.door_tags.get(plan.entrance,{})
        if (plan.shop and len(plan.entrances)==1 and entry.get('entrance')!='service' and
                entrance_layout(entry) is None and
                [kind for _,kind,_ in self.premises(plan,tags)]==[Premises.HOTEL]):
            return street_plan(plan,self.ground,lobby=True)
        return super().entrance(plan,tags)

    @staticmethod
    def premises(plan,tags):
        if not plan or plan.secondary or not plan.shop:
            return []
        fronts = []
        anchor = plan.entrance if plan.entrance is not None else plan.width/2
        for point,t in tags['shops']:
            offset = (np.array(point.coords[0])-plan.left)@plan.along
            matches = [x for x,entry in getattr(plan,'door_tags',{}).items() if same_address(t,entry)]
            if len(matches)==1:
                offset = matches[0]
            name = shop_label(t)
            fronts.append((abs(offset-anchor),offset,premises(t),name))
        # The points locate tenants. Divide the frontage in street order.
        # Leave space for the hotel lobby on a mixed-use frontage.
        limit = max(1,int(plan.width/2.5))
        if 'hotel_sign' in tags:
            fronts = sorted(fronts)[:limit-1]
            fronts.append((0,anchor,Premises.HOTEL,tags['hotel_sign']))
        else:
            fronts = sorted(fronts)[:limit]
        fronts.sort(key=lambda row:row[1])
        # Keep projected midpoints where possible. Coincident points and
        # projections at a corner still need room for a door and its jambs.
        minimum = min(2.5,plan.width/len(fronts)) if fronts else 0
        start = 0
        rows = []
        for i,(_,x,kind,name) in enumerate(fronts):
            end = (x+fronts[i+1][1])/2 if i+1<len(fronts) else plan.width
            start = min(plan.width-minimum*(len(fronts)-i-1),max(start+minimum,end))
            rows.append((float(start/plan.width),kind,name))
        return rows

    def shop_records(self,fronts):
        self.counts['shop bays'] += len(fronts)
        self.counts['named tenants'] += sum(bool(name) for _,_,name in fronts)
        data = bytearray()
        for end,kind,name in fronts:
            text = name[:60].encode('utf-8')
            data.extend(struct.pack('<BBf',kind,len(text),end)+text)
        return data
