"""Entrance photographs in atlas order."""
from enum import IntEnum

TILE = (256,512)
GUTTER = 8
GRID = 4


class Door(IntEnum):
    OAK = 0
    PANEL = 1
    EBONY = 2
    PAINTED = 3
    Z_BRACE = 4
    LIGHTS = 5
    LATTICE = 6
    IRONWORK = 7
    BLUE = 8
    OCHRE = 9
    CRIMSON = 10
    PATINA = 11
    TEAL = 12
    WHITE = 13
    SERVICE = 14
    WORKSHOP = 15

    @property
    def width(self):
        if self in (Door.BLUE,Door.CRIMSON,Door.PATINA):
            return 1.65
        if self in (Door.LATTICE,Door.OCHRE,Door.WORKSHOP):
            return 1.43
        return 1.1

    def uv(self):
        x,y = (GUTTER/n for n in TILE)
        return (1-2*x)/GRID,(1-2*y)/GRID,((self%GRID+x)/GRID,(self//GRID+y)/GRID)
