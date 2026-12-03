"""What the camera adds to the painted ground, and the palette its pictures share.

Stored tiles are indexed, 256 colours for the whole map as in the reference.
Water has its own entries, flagged half transparent in the atlas, so the
renderer can tell water texels from land by their alpha, as the PS2 terrain
blend does. Colours are matched texel by texel with no error diffusion, which
would carry one tile's contents into the next and stop equal tiles from
being stored once.
"""

import numpy as np
from PIL import Image

from .grid import PATCH, Canvas
from .noise import stream

LAND, WET = 239, 16     # palette entries for land and for water
EMPTY = 255             # the entry that fills unused atlas slots
FOCUS = 0.3             # blur of the optics, texels
GRAIN, CHROMA = 2.0, 0.7


def develop(world, colour):
    """Reduce the painted canvas to texels, soften it and add sensor grain.

    The blur rounds differently in another precision, so the picture is always
    single precision: equal ground must come out as equal texels.
    """
    picture = Canvas(1).blur(world.canvas.reduce(colour.astype(np.float32)), FOCUS)
    rng = stream(world.seed, "grain")
    picture += GRAIN * rng.standard_normal((PATCH, PATCH, 1), dtype=np.float32)
    picture += CHROMA * rng.standard_normal((PATCH, PATCH, 3), dtype=np.float32)
    return np.uint8(np.clip(np.rint(picture), 0, 255))


def _quantized(colours, count):
    """A palette for a list of colours.

    Maximum coverage spends entries on rare colours, roofs, soil and paint,
    which median cut leaves up to fifty levels off; the common greens lose
    almost nothing by it.
    """
    width = 256
    colours = colours[:len(colours) // width * width].reshape(-1, width, 3)
    reduced = Image.fromarray(colours).quantize(count, method=Image.Quantize.MAXCOVERAGE, kmeans=2,
                                                dither=Image.Dither.NONE)
    used = int(np.asarray(reduced).max()) + 1
    return np.array(reduced.getpalette()[:3 * used], np.uint8).reshape(-1, 3)


def _nearest(picture, colours):
    """The index of the closest palette colour for every texel."""
    holder = Image.new("P", (1, 1))
    padded = np.concatenate((colours, np.repeat(colours[-1:], 256 - len(colours), axis=0)))
    holder.putpalette(padded.ravel().tolist())
    index = np.asarray(Image.fromarray(picture).quantize(palette=holder, dither=Image.Dither.NONE))
    return np.minimum(index, len(colours) - 1)


class Palette:
    def __init__(self, pictures, waters):
        """Fit the palette to every patch of the map at once."""
        land = np.concatenate([picture[~water][::7] for picture, water in zip(pictures, waters)])
        wet = np.concatenate([picture[water][::7] for picture, water in zip(pictures, waters)])
        self.land = _quantized(land, LAND)
        self.wet = _quantized(wet, WET) if len(wet) >= 256 else np.zeros((0, 3), np.uint8)

    def index(self, picture, water):
        index = _nearest(picture, self.land)
        if water.any() and len(self.wet):
            index = np.where(water, LAND + _nearest(picture, self.wet), index)
        return index.astype(np.uint8)

    @property
    def colours(self):
        table = np.zeros((256, 3), np.uint8)
        table[:len(self.land)] = self.land
        table[LAND:LAND + len(self.wet)] = self.wet
        return table

    @property
    def alpha(self):
        """Opaque land, half-transparent water and clear unused entries."""
        table = np.zeros(256, np.uint8)
        table[:len(self.land)] = 255
        table[LAND:LAND + len(self.wet)] = 128
        return table
