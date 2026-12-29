"""Street elevations in a local frame. X runs along the wall, Z into the building."""
from dataclasses import dataclass, field
from enum import IntEnum
import struct

import numpy as np
from shapely.geometry import Polygon

from city.buildings.doors import Door
from city.buildings.recess import Recess

class Style(IntEnum):
    TENEMENT = 0
    STUCCO = 1
    OFFICE = 2
    FACTORY = 3
    WEATHERED = 4
    MODERN = 5
    VILLA = 6
    HISTORIC = 7
    ART_DECO = 8
    GRAND_HOTEL = 9
    GOTHIC = 10
    CLASSICAL_CIVIC = 11
    MARKET_HALL = 12
    HERITAGE = 13
    MODERN_GLASS = 14
    SEASIDE_HOTEL = 15
    INDUSTRIAL_LANDMARK = 16
    INDUSTRIAL_STACK = 17
    INDUSTRIAL_SILO = 18
    MARITIME = 19
    MARITIME_LANTERN = 20
    CIVIC_CLOCK = 21


# These physically solid raised components cannot acquire synthetic window
# runs or a fabricated occupied staircase. They have their own opaque/fixed
# lantern/clock elevation generator. Their surveyed base building is unchanged.
SOLID_LANDMARK_STYLES = (Style.INDUSTRIAL_STACK,Style.INDUSTRIAL_SILO,Style.MARITIME_LANTERN,Style.CIVIC_CLOCK)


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
    domestic: bool = False

    @property
    def entrance(self):
        return self.entrances[0] if self.entrances else None

    def half_width(self,x,ideal):
        clearance = min((abs(y-x)/2 for y in self.entrances if y!=x),default=self.width)
        return min(ideal,clearance-.06,x-.06,self.width-x-.06)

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
        if self.domestic or len(self.entrances)!=1 or self.door_tags.get(self.entrance,{}).get("entrance")=="garage" or self.floors<2 or self.width<6.4 or self.depth<2 or self.style in (Style.FACTORY,Style.GOTHIC,*SOLID_LANDMARK_STYLES):
            return None
        # The lobby and rooftop enclosure share the lift and stair footprint.
        half = 1.65 if self.width>=12 and self.floors>=4 else 1.07
        if half+.6<=self.entrance<=self.width-half-.6:
            return self.entrance-half,self.entrance+half


# The survey resolves clearances against the exact polygon once. A run
# stores one depth per column, regardless of the number of storeys.


def bay_count(style,width):
    pitch = 4.8 if style in (Style.FACTORY,Style.INDUSTRIAL_LANDMARK,Style.MARKET_HALL) else 3.35
    return max(1,round(width/pitch)) if width>=2.1 else 0


def regular_run(p,l,r,ground=None):
    count = bay_count(p.style,r-l)
    # A narrow, exposed chamfer can take one real narrow window.
    if not count and p.secondary and p.style!=Style.FACTORY and r-l>=1.55:
        count=1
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


def architectural_runs(p,l,r,ground=None):
    """Measured photo bay range with explicit blank corner-pier margins.

    The standard VBP run already stores its horizontal bounds. The renderer
    fills the residual margins as masonry, and window hits use the same run.
    """
    if p.style not in (Style.ART_DECO,Style.GRAND_HOTEL,Style.CLASSICAL_CIVIC,Style.HERITAGE,Style.MODERN_GLASS,Style.SEASIDE_HOTEL,Style.MARITIME) or r-l<4:
        return regular_run(p,l,r,ground)
    margin=.48 if p.style in (Style.GRAND_HOTEL,Style.SEASIDE_HOTEL) else .36
    return regular_run(p,l+margin,r-margin,ground)


def entrance_layout(tags):
    # Shared with RegionalBuilding.Opening. The building use alone cannot
    # tell us whether this particular opening admits vehicles.
    if tags.get('entrance')=='garage' or tags.get('door')=='overhead':
        return 32
    return {'revolving':34,'no':35,'opening':35,'sliding':36}.get(tags.get('door'))


def street_plan(p,ground,*,lobby=False,home=None,porch=None):
    """Retain surveyed doors and the stair core in the existing plan format."""
    z = p.recess.depth
    lintel = p.street+min(p.storey-.24,2.85 if lobby else 2.55 if home and home.code==9 else 2.23 if home else 2.45)
    openings = []
    for center in sorted(p.entrances):
        tags = p.door_tags.get(center,{})
        layout = entrance_layout(tags)
        main = tags.get('entrance')=='main'
        if lobby:
            ideal = min(1.05,p.width*.30)
        elif layout==32:
            ideal = 2.4
        elif layout in (34,36):
            ideal = 1.15
        else:
            ideal = .84 if main or p.core else .66
        half = p.half_width(center,ideal)
        threshold = p.street-.15 if layout==32 else min(
            ground.height(p.point(center,z-.16),p.recess)+.15,lintel-2.05)
        if layout is None:
            use = tags.get('address_use')
            if use and not lobby:
                # Actual local front doors, not one double door everywhere.
                # Palette and width are tied to the building's use and scale.
                index = (p.seed ^ round(center*32)) % 5
                if home is not None:
                    door = home.doors[(p.seed ^ round(center*32)) % len(home.doors)]
                elif use=='industrial':
                    door = (Door.WORKSHOP,Door.PAINTED,Door.EBONY,Door.WORKSHOP,Door.PANEL)[index]
                elif use=='apartments':
                    door = (Door.OAK,Door.PANEL,Door.EBONY,Door.LATTICE,Door.BLUE)[index]
                else:
                    door = (Door.PAINTED,Door.PANEL,Door.LIGHTS,Door.OCHRE,Door.PATINA)[index]
                layout = 16+door
                half = min(p.half_width(center,door.width/2),half)
            elif lobby or (main and 2*half>=1.6):
                layout = 13  # Double entrance in the plan format.
            else:
                door = Door.SERVICE if tags.get('entrance')=='service' else Door.PANEL
                half = min(half,door.width/2)
                layout = 16+door
        openings.append(struct.pack('<fffBBBB',center-half,center+half,threshold,layout,0,0,0))
    return (struct.pack('<fffBBfH',*(p.core or (0,0)),lintel,p.recess,255 if porch else 0,0,len(openings))
            + b''.join(openings) + (porch.pack() if porch else b''))
