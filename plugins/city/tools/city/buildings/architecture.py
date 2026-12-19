"""Street elevations in a local frame. X runs along the wall, Z into the building."""
from dataclasses import dataclass, field
from enum import IntEnum
import struct

import numpy as np
from PIL import Image, ImageDraw
from shapely.geometry import Polygon

from city.buildings.doors import Door
from city.buildings.recess import Recess
from city.buildings.storefronts import GREEN, WORK_ROOMS, Layout, Shopfront, StreetFrame
from city.terrain.mesh import TRIM, CANOPY, TRACK as STEEL

class Style(IntEnum):
    TENEMENT = 0
    STUCCO = 1
    OFFICE = 2
    FACTORY = 3
    WEATHERED = 4
    MODERN = 5
    VILLA = 6
    HISTORIC = 7

    @property
    def window_inset(self):
        return (.24,.21,.11,.14,.29,.15,.25,.28)[self]


@dataclass
class Elevation:
    left: np.ndarray
    along: np.ndarray
    width: float
    bottom: float
    street: float
    top: float
    floors: int
    style: Style
    seed: int
    shop: bool
    entrances: tuple[float,...]
    depth: float
    footprint: Polygon
    secondary: bool = False
    recess: Recess = Recess.FLUSH
    side_entrances: dict[int,tuple[float,...]] = field(default_factory=dict)
    door_tags: dict[float,dict] = field(default_factory=dict)
    side_tags: dict[int,dict] = field(default_factory=dict)
    upkeep: int = 0

    @property
    def entrance(self):
        return self.entrances[0] if self.entrances else None

    def half_width(self,x,ideal):
        clearance = min((abs(y-x)/2 for y in self.entrances if y!=x),default=self.width)
        return min(ideal,clearance-.06,x-.06,self.width-x-.06)

    def doorway(self,center,shop,width):
        entry = self.door_tags.get(center,{})
        if entry.get('entrance')=='service':
            return Door.SERVICE
        if entry.get('entrance')=='main' and width>=1.6:
            return Layout.DOUBLE
        if shop:
            return shop.door(width) or Door.PANEL
        if self.style in (Style.MODERN,Style.OFFICE):
            return Layout.SIDE_DOOR if width>=1.25 else Layout.SINGLE
        return Door.PANEL

    @property
    def inward(self):
        return np.array([-self.along[1], self.along[0]])

    def point(self,x,z):
        return self.left+self.along*x+self.inward*z

    def rectangle(self,l,r,front,back):
        return Polygon([self.point(x,z) for x,z in [(l,front),(r,front),(r,back),(l,back)]])

    def room_depth(self,l,r,z):
        # A tapered lot can fit a deep bay even if the full frontage cannot.
        # In a recess the first metres belong to the public walkway.
        for depth in (2.65,1.8,1.1,.55,.3):
            if z+depth<=self.depth or self.footprint.covers(self.rectangle(l,r,z+.03,z+depth)):
                return depth
        return 0

    @property
    def storey(self):
        return (self.top-self.street)/self.floors

    column_half = .27
    column_depth = .015

    @property
    def columns(self):
        if self.recess!=Recess.ARCADE:
            return []
        count = max(2,round((self.width-2)/4))
        return [1.05+i*(self.width-2.1)/count for i in range(count+1)]

    @property
    def core(self):
        if len(self.entrances)!=1 or self.door_tags.get(self.entrance,{}).get("entrance")=="garage" or self.floors<2 or self.width<6.4 or self.depth<2 or self.style==Style.FACTORY:
            return None
        # The lobby and rooftop enclosure share the lift and stair footprint.
        half = 1.65 if self.width>=12 and self.floors>=4 else 1.07
        if half+.6<=self.entrance<=self.width-half-.6:
            return self.entrance-half,self.entrance+half


class WindowAtlas:
    """One distant tile per glazing and frame layout, with gutters for mipmaps."""
    columns, rows, size, gutter = 8, 16, 32, 3
    colors = {STEEL:(36,32,28), TRIM:(173,167,150), CANOPY:(124,56,41), GREEN:(36,78,67)}

    def __init__(self):
        self.layouts = {}

    def tile(self,slot,frame):
        # Home cells share slots; each commercial layout gets its own row.
        cell = frame.cell(slot)
        if cell>=self.rows*self.columns:
            raise ValueError('Frame layout outside the street window atlas')
        ideal = 1.65 if frame.layout.door or frame.layout in (Layout.HOME,Layout.NARROW_TRANSOM) else 2.6
        score = (abs(frame.width-ideal),frame.width,frame.height)
        if cell not in self.layouts or score<self.layouts[cell][0]:
            self.layouts[cell] = score,frame
        return cell

    def bake(self,panes,output):
        # Reserve home cells even when a plan has no ground-floor displays.
        for slot in range(32):
            if slot not in self.layouts:
                self.tile(slot,StreetFrame(1.65,1.65,Layout.HOME))
        sheet = Image.new('RGB',(2*self.columns*self.size,2*self.rows*self.size))
        with Image.open(panes) as glazing:
            assert glazing.size == (512,512)
            for cell,(_,frame) in self.layouts.items():
                # Match the street material's wrapped 8 by 8 pane index.
                pane = cell%64
                x,y = pane%8*64,pane//8*64
                tile = glazing.crop((x+3,y+3,x+61,y+61)).point(lambda c:c*.35)
                for wear in range(4):
                    self.paint(sheet,cell,frame,tile.copy(),wear)
        sheet.resize((256,512),Image.Resampling.BOX).save(output,quality=94,subsampling=0)

    def paint(self,sheet,cell,frame,tile,wear):
        draw = ImageDraw.Draw(tile)
        def point(u,v):
            return round(u*tile.width/frame.width),round((1-v/frame.height)*tile.height)
        # Shared home cells serve different opening widths. Only the near
        # geometry knows whether the sash can take a centre stile.
        for bar in (() if frame.layout==Layout.HOME else frame.bars()):
            draw.rectangle([point(bar.left,bar.top),point(bar.right,bar.bottom)],
                           fill=self.colors[frame.layout.material])
        small = tile.resize((self.size-2*self.gutter,)*2,Image.Resampling.LANCZOS)
        padded = np.pad(np.asarray(small),((self.gutter,)*2,(self.gutter,)*2,(0,0)),mode='edge')
        x = cell%self.columns + (wear%2)*self.columns
        y = cell//self.columns + (wear//2)*self.rows
        sheet.paste(Image.fromarray(padded),(x*self.size,y*self.size))


# The survey resolves clearances against the exact polygon once. A run
# stores one depth per column, regardless of the number of storeys.


def bay_count(style,width):
    pitch = 4.8 if style==Style.FACTORY else 3.35
    return max(1,round(width/pitch)) if width>=2.1 else 0


def regular_run(p,l,r,ground=None):
    count = bay_count(p.style,r-l)
    data = bytearray(struct.pack('<ffH',l,r,count))
    for j in range(count):
        pitch = (r-l)/count
        # Runtime textures can span almost the entire bay. Reserve clearance
        # for the widest opening, including at a tapered footprint corner.
        a = l+(j+.03)*pitch
        b = l+(j+.97)*pitch
        data.append(round(p.room_depth(a,b,0)*80))
        if p.secondary:
            data.append(round(ground.room_depth(a,b,0)*80) if ground else data[-1])
    return data


def entrance_layout(tags):
    # Shared with RegionalBuilding.Opening. The building use alone cannot
    # tell us whether this particular opening admits vehicles.
    if tags.get('entrance')=='garage' or tags.get('door')=='overhead':
        return 32
    return {'revolving':34,'no':35,'opening':35,'sliding':36}.get(tags.get('door'))


def shop_entries(p,joinery,boundaries,gaps,customers):
    """Fit missing customer doors in clear wall, leaving surveyed openings intact."""
    start = 0
    for finish,fraction in zip(joinery,boundaries):
        left,right = start,fraction*p.width
        start = right
        if any(left<=x<right for x in customers):
            continue
        # The outer edge of the arcade is a separate row of piers.
        # Keep a clear approach to the door between adjacent columns.
        clear = [(max(a,left),min(b,right)) for a,b in gaps if a<right and b>left]
        for x in p.columns:
            clear = [(a,b) for l,r in clear
                     for a,b in ((l,min(r,x-p.column_half)),(max(l,x+p.column_half),r)) if b>a]
        mid = (left+right)/2
        fits = []
        for a,b in clear:
            room = b-a-.32
            if room<.9:
                continue
            wide = right-left>=7 and room>=1.8
            layout = finish.door(room) or Layout.SINGLE
            if wide and finish.display in (Layout.CAFE,Layout.SIDELIGHTS):
                layout = Layout.DOUBLE
            width = min(room,{Layout.SINGLE:1.16,Layout.DOUBLE:2.02,Layout.SIDE_DOOR:1.7}[layout])
            margin = width/2+.16
            center = max(a+margin,min(mid,b-margin))
            # A narrow shop can still have a display alongside a single leaf.
            if 1.85<b-a-width<3.7:
                center = a+margin if mid<=(a+b)/2 else b-margin
            fits.append((abs(center-mid),center,width,layout))
        if fits:
            _,center,width,layout = min(fits)
            yield center-width/2,center+width/2,layout


def street_plan(p,ground,atlas,*,joinery=(),boundaries=(),shop_doors=None,parking=False):
    z = p.recess.depth
    l,r = (.4,p.width-.4) if z else (0,p.width)
    blank = (p.style==Style.FACTORY or parking) and not joinery
    shop = (Shopfront.choose(p.seed,p.style in (Style.OFFICE,Style.MODERN),
                             p.style in (Style.HISTORIC,Style.WEATHERED))
            if not blank and not joinery else None)
    def finish_at(x):
        if not joinery:
            return shop
        return next((kind for end,kind in zip(boundaries,joinery) if x<=p.width*end),joinery[-1])

    lintel = min(p.street+p.storey-.24,p.street+2.45)
    openings = []
    def opening(x,y,low,index,layout):
        # The transom photograph has masonry on all four sides.
        u,v,w,h = x,y,low,lintel
        if layout==Layout.TRANSOM:
            u,v = x+(y-x)*.11,x+(y-x)*.89
            w,h = lintel-(lintel-low)*.96,lintel-(lintel-low)*.22
            if v-u<=2.1:
                layout = Layout.NARROW_TRANSOM
        slot = WORK_ROOMS[(p.seed+index)%len(WORK_ROOMS)]
        cell = atlas.tile(slot,StreetFrame(v-u,h-w,layout))
        openings.append(struct.pack('<fffBBBB',x,y,low,layout,slot,cell,round(p.room_depth(u,v,z)*80)))
    customers = []
    gaps = []
    for center in sorted(p.entrances):
        tags = p.door_tags.get(center,{})
        special = entrance_layout(tags)
        main = tags.get('entrance')=='main'
        half = p.half_width(center,2.4 if special==32 else 1.15 if special in (34,36) else .84 if main or p.core else .66)
        threshold = p.street-.15 if special==32 else min(ground.height(p.point(center,z-.16),p.recess)+.15,lintel-2.05)
        if special is None:
            finish = shop_doors.get(center) if shop_doors is not None else finish_at(center)
            door = p.doorway(center,finish,2*half)
            # An untyped entrance on a shop wall can share the glazing
            # without assigning it the nearest tenant's specific joinery.
            if joinery and door is Door.PANEL and not tags.get('door'):
                door = Layout.SINGLE
            if isinstance(door,Door):
                half = min(half,door.width/2)
                special = 16+door
        a,b = center-half,center+half
        if special is None:
            opening(a,b,threshold,-1,door)
        else:
            openings.append(struct.pack('<fffBBBB',a,b,threshold,special,0,0,0))
        if special != 32 and tags.get('entrance')!='service':
            customers.append(center)
        left,right = p.core or (a,b)
        gaps.append((l,left))
        l = right
    gaps.append((l,r))
    if joinery:
        if not boundaries:
            boundaries = [(i+1)/len(joinery) for i in range(len(joinery))]
        # Keep generated doors out of the survey and the upstairs stair core.
        # Both the near mesh and distant atlas consume these ordinary openings.
        entries = list(shop_entries(p,joinery,boundaries,gaps,customers))
        remaining = []
        for a,b,layout in entries:
            center = (a+b)/2
            threshold = min(ground.height(p.point(center,z-.16),p.recess)+.025,lintel-2.05)
            opening(a,b,threshold,-1,layout)
            while gaps[0][1]<=a:
                remaining.append(gaps.pop(0))
            before,after = gaps[0]
            remaining.append((before,a))
            gaps[0] = (b,after)
        gaps = remaining+gaps
    # Split the glazing at the boundary between two tenants. A shared
    # pane cannot show different displays on either side of that joint.
    spans = []
    for start,end in gaps:
        if end-start<=1.8 or blank:
            continue
        for fraction in boundaries[:-1]:
            joint = fraction*p.width
            if min(joint-start,end-joint)>=1.2:
                spans.append((start,joint))
                start = joint
        spans.append((start,end))
    displays = []
    for start,end in spans:
        finish = finish_at((start+end)/2)
        jamb = finish.jamb if finish else .24
        span = end-start-2*jamb
        bays = max(1,round(span/(2.85 if finish and finish.display==Layout.TRANSOM else 3.35)))
        pitch = span/bays
        for j in range(bays):
            x = start+jamb+j*pitch
            finish = finish_at(x+pitch/2)
            inset = 0 if finish else pitch*p.style.window_inset
            low = p.street+(finish.sill if finish else .96)
            displays.append((x+(.16 if finish and j else inset),x+pitch-inset,low,finish))
    for i,(x,y,low,finish) in enumerate(displays):
        opening(x,y,low,i,finish.display if finish else Layout.HOME)
    canopy,projection = shop.canopy if shop and not z and shop.canopy else (0,0)
    return (struct.pack('<fffBBfH',*(p.core or (0,0)),lintel,p.recess,canopy,projection,len(openings))
            + b''.join(sorted(openings,key=lambda record:struct.unpack_from('<f',record)[0])))
