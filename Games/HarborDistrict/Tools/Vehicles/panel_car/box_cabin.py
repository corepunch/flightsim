"""Fit the Harbor cabin fittings to the half-box shell in reference space."""
import math

from .box import belt_lift
from .interior import interior, van_footwell
from .layout import UPPER_SCALE, deck
from .mesh import Mesh


class Cabin(Mesh):
    def __init__(self, style, distant):
        super().__init__(style, distant)
        self.lift = belt_lift(style) / UPPER_SCALE
        self.cowl = set(deck(style.cuts[0], style.passenger and not distant))
        centers, width = style.wheels()
        self.inside = centers[1][0] - width/2 - .035
        if style.body == "van":
            van_footwell(self)
        interior(self, distant)

    def fit(self, p, low):
        x, y, z = p
        if p in self.cowl:
            # The dashboard lip must tuck below the lower windshield seal.
            x = max(-.79, min(.79, x))
            y = .946
        if self.panel:
            # The inner door card ends below the inset glass.
            y = min(y, .955)
        elif low:
            # Keep the footwell and the rear bulkhead inside the wheel liners.
            width = self.style.fit((1, y, z))[0]
            x = math.copysign(min(abs(x), self.inside/width), x)
        return x, y+self.lift, z

    def polygon(self, tile, p, toward, **kwargs):
        low = tile == "rubber" and min(y for _, y, _ in p) < .75
        super().polygon(tile, [self.fit(point, low) for point in p], toward, **kwargs)
