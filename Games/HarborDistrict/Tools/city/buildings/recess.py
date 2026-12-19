"""Street-level setbacks shared by the wall, floor lighting and collision cooks."""
from enum import IntEnum

import numpy as np
import shapely as geo


class Recess(IntEnum):
    FLUSH = 0
    ARCADE = 1
    INSET = 2

    @property
    def depth(self):
        return (0,2.6,1.15)[self]

    @classmethod
    def covered_walk(cls,plan,walks):
        # A roof over a path outside the footprint does not cut the building.
        if plan.secondary or plan.floors<2 or plan.width<=9 or plan.storey<2.8:
            return cls.FLUSH
        for line,kind in walks:
            if plan.depth<kind.depth or line.length<plan.width-.5:
                continue
            inside = plan.rectangle(.2,plan.width-.2,.03,kind.depth).intersection(line)
            for span in geo.get_parts(inside):
                if span.length>=plan.width-.5:
                    along = (geo.get_coordinates(span)-plan.left)@plan.along
                    if np.ptp(along)>=plan.width-.5:
                        return kind
        return cls.FLUSH
