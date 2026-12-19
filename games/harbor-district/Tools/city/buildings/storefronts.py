"""Street joinery. The extrusion and the distant atlas share one elevation."""
from __future__ import annotations
from dataclasses import dataclass
from enum import IntEnum

from city.terrain.mesh import CANOPY, TRIM, TRACK as STEEL

GREEN = 50
WORK_ROOMS = (2,3,6,7,10,11,14,15)


class Layout(IntEnum):
    # Display layouts occupy complete atlas rows. The last row holds
    # the three door leaves, which do not need room variants.
    HOME = 0
    TRANSOM = 1
    NARROW_TRANSOM = 2
    PLATE = 3
    SIDELIGHTS = 4
    SASH = 5
    CAFE = 6
    GRID = 9
    SINGLE = 12
    DOUBLE = 13
    SIDE_DOOR = 14

    @property
    def material(self):
        if self in (Layout.HOME,Layout.SASH,Layout.SIDE_DOOR):
            return TRIM
        if self in (Layout.CAFE,Layout.SINGLE):
            return GREEN
        if self==Layout.SIDELIGHTS:
            return CANOPY
        return STEEL

    @property
    def door(self):
        return self in (Layout.SINGLE,Layout.DOUBLE,Layout.SIDE_DOOR)


@dataclass(frozen=True)
class Shopfront:
    display: Layout
    sill: float
    jamb: float
    entrance: Layout | None
    canopy: tuple[int,float] | None = None

    @staticmethod
    def choose(seed,modern,traditional):
        # Keep a shop's bays together.
        if modern:
            options = (SHOWROOM,BRICK,BOUTIQUE,STUDIO)
        elif traditional:
            options = (CAFE,STUDIO,BRICK,BAKERY)
        else:
            options = (BRICK,SHOWROOM,BOUTIQUE,CAFE,STUDIO,BAKERY)
        return options[(seed>>8)%len(options)]

    def door(self,width):
        if self.entrance==Layout.DOUBLE and width<1.6:
            return Layout.SIDE_DOOR if width>=1.25 else Layout.SINGLE
        if self.entrance==Layout.SIDE_DOOR and width<1.25:
            return Layout.SINGLE
        return self.entrance


BRICK = Shopfront(Layout.TRANSOM,.38,.24,Layout.DOUBLE)
SHOWROOM = Shopfront(Layout.PLATE,.18,.11,Layout.DOUBLE,(STEEL,.48))
BOUTIQUE = Shopfront(Layout.SIDELIGHTS,.32,.17,Layout.SIDE_DOOR,(CANOPY,.68))
CAFE = Shopfront(Layout.CAFE,.46,.13,Layout.SINGLE,(GREEN,.92))
STUDIO = Shopfront(Layout.GRID,.54,.19,None)
BAKERY = Shopfront(Layout.SASH,.68,.22,Layout.SIDE_DOOR,(TRIM,.62))


@dataclass(frozen=True)
class Bar:
    left: float
    right: float
    bottom: float
    top: float
    vertical: bool


@dataclass(frozen=True)
class StreetFrame:
    width: float
    height: float
    layout: Layout

    @property
    def size_class(self):
        # A wider grid needs its own distant silhouette.
        if self.layout in (Layout.CAFE,Layout.GRID):
            return 0 if self.width<2.1 else 1 if self.width<3.2 else 2
        return 0

    def cell(self,room):
        if self.layout==Layout.HOME:
            return room
        if self.layout.door:
            return 32+11*len(WORK_ROOMS)+(self.layout-Layout.SINGLE)
        row = self.layout-1+self.size_class
        return 32+row*len(WORK_ROOMS)+WORK_ROOMS.index(room)

    @property
    def meeting(self):
        if self.layout==Layout.DOUBLE:
            return self.width/2
        if self.layout==Layout.SIDE_DOOR:
            return self.width-.95
        return self.width

    def bars(self):
        w,h,k = self.width,self.height,self.layout
        def stile(x,width=.064,bottom=0):
            return Bar(x-width/2,x+width/2,bottom,h,True)
        def rail(y,size=.065):
            return Bar(0,w,y,y+size,False)
        if k==Layout.HOME:
            yield stile(w/2)
            return
        if k in (Layout.TRANSOM,Layout.NARROW_TRANSOM):
            panes = 3 if k==Layout.TRANSOM else 2
            for i in range(1,panes):
                yield stile(w*i/panes)
            yield rail(h-.38)
            return

        # A visible perimeter secures the glass inside a plain masonry opening.
        jamb = .075 if k.door else .045
        yield Bar(0,jamb,0,h,True)
        yield Bar(w-jamb,w,0,h,True)
        yield rail(h-jamb,jamb)
        yield rail(0,.18 if k.door else jamb)
        if k.door:
            if k!=Layout.SINGLE:
                yield stile(self.meeting,.09)
            yield rail(h-.33,.08)
        elif k==Layout.SIDELIGHTS:
            side = min(.43,w*.22)
            yield stile(side,.055)
            yield stile(w-side,.055)
        elif k==Layout.CAFE:
            yield rail(h-.44)
            lights = (3,5,7)[self.size_class]
            for i in range(1,lights):
                yield stile(w*i/lights,.038,h-.41)
        elif k==Layout.GRID:
            panes = (2,3,5)[self.size_class]
            for i in range(1,panes):
                yield stile(w*i/panes,.042)
            for i in (1,2):
                yield rail(h*i/3,.042)
        elif k==Layout.SASH:
            yield stile(w/2,.085)
            yield rail(h*.47,.082)
