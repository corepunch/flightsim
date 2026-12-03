"""Ground colour from a patch's layers, drawn back to front.

The colour tables are measurements of the reference's continuous overhead
image (TERRAIN-REFERENCES.md), given as quantiles: a parcel draws a number
between 0 and 1 and takes the tone found at that fraction of the reference's
farmland, so the mix of dark and pale fields matches without naming crops.
"""

import numpy as np

from .grid import smoothstep
from .noise import mix, uniform

FIELD = ((0.0, 0.02, 0.10, 0.22, 0.36, 0.48, 0.60, 0.72, 0.84, 0.93, 0.98, 1.0),
         ((40, 51, 35), (45, 56, 38), (57, 67, 46), (66, 75, 51), (73, 82, 55), (79, 87, 59), (85, 93, 63),
          (91, 99, 68), (99, 105, 74), (109, 114, 82), (126, 132, 101), (134, 138, 108)))
EARTH = ((0.0, 0.5, 1.0), ((104, 97, 68), (123, 113, 80), (146, 127, 96)))  # stubble and ploughed soil
GARDEN = ((0.0, 0.5, 0.8, 1.0), ((52, 64, 44), (86, 94, 64), (118, 118, 92), (146, 142, 120)))
# Canopy brightness in standard deviations, from the reference's 5th, 50th and 95th percentiles.
FOREST = ((-2.6, -1.65, 0.0, 1.65, 2.6), ((10, 22, 12), (17, 31, 19), (47, 59, 42), (72, 82, 59), (86, 95, 68)))
HEDGE, TREE, TRACK = (50, 60, 40), (36, 48, 32), (140, 138, 114)
MAIN_ROAD, LANE, STREET, YARD = (152, 150, 130), (134, 132, 108), (146, 142, 120), (138, 134, 110)
ROOFS = np.array(((160, 124, 108), (146, 114, 100), (134, 132, 124), (168, 160, 144), (112, 104, 94)), np.float32)
WATER, SHALLOW, BANK = (24, 40, 41), (38, 55, 54), (92, 96, 72)

SUN = 260           # brightness change per unit of slope towards the sun
SHADOW = 0.42       # how much a cast shadow darkens the ground


def ramp(table, value):
    positions, colours = table
    colours = np.asarray(colours, np.float32)
    return np.stack([np.interp(value, positions, colours[:, channel]) for channel in range(3)],
                    axis=-1).astype(np.float32)


def blend(colour, over, cover):
    return colour + (np.asarray(over, np.float32) - colour) * cover[..., None]


def _spread(hashed):
    """A hash as a roughly normal number: the sum of three uniform ones, scaled to unit variance."""
    return 2 * (uniform(mix(hashed, 41)) + uniform(mix(hashed, 42)) + uniform(mix(hashed, 43)) - 1.5)


def _fields(world, layers):
    blocks, cells = world.blocks, layers.cells
    # Neighbours grow alike: a parcel's tone is part its own, part its strip's and part
    # its block's, then mapped back to a fraction so the overall mix of tones is kept.
    mood = 0.45 * _spread(cells.id) + 0.5 * _spread(cells.row) + 0.75 * _spread(layers.key)
    tone = 1 / (1 + np.exp(-1.7 * mood))
    colour = ramp(FIELD, tone)
    earth = uniform(mix(cells.id, 2)) < 0.04
    colour[earth] = ramp(EARTH, tone[earth])
    # Drill rows and tramlines: stripes along the field direction in over half the parcels.
    along = np.where(uniform(mix(cells.id, 3)) < 0.5, blocks.u, blocks.v)
    strength = np.where(uniform(mix(cells.id, 4)) < 0.4, 0, 1.2 + 4 * uniform(mix(cells.id, 5)))
    stripes = strength * np.sin(2 * np.pi * along / (2.2 + 2.6 * uniform(mix(cells.id, 6))))
    mottle = (2.2 * (0.4 + uniform(mix(cells.id, 7))) * world.fractal("mottle", 60, 1.0)
              + 1.2 * world.fractal("soil", 12, 0.8) + 2.2 * world.band("tilth", 2.6))
    return colour + (stripes + mottle)[..., None]


def _village(world, layers):
    """House plots: a garden or yard, a street along each strip, and most with a house."""
    blocks, plots = world.blocks, layers.plots
    colour = ramp(GARDEN, uniform(mix(plots.id, 1))) + 5 * world.band("gardens", 3.0)[..., None]
    street = plots.half_u - np.abs(plots.du) < 0.5
    colour[street] = STREET
    trees = (world.band("garden trees", 4.5) > 1.15) & ~street
    colour[trees] = TREE

    du = plots.du - (uniform(mix(plots.id, 3)) - 0.5) * 0.5 * plots.half_u
    dv = plots.dv - (uniform(mix(plots.id, 4)) - 0.5) * 0.5 * plots.half_v
    house = ((uniform(mix(plots.id, 2)) < 0.88)
             & (np.abs(du) < np.minimum(1.2 + 0.9 * uniform(mix(plots.id, 5)), plots.half_u - 1.2))
             & (np.abs(dv) < np.minimum(1.5 + 1.4 * uniform(mix(plots.id, 6)), plots.half_v - 1.2)))
    roof = ROOFS[(uniform(mix(plots.id, 7)) * len(ROOFS)).astype(int)] + 16 * (uniform(mix(plots.id, 8)) - 0.5)[..., None]
    # The roof's ridge runs along the strip; the half that faces the sun is the brighter one.
    faces_sun = (np.cos(blocks.angle) + np.sin(blocks.angle) < 0)[blocks.index]
    roof *= np.where((du > 0) == faces_sun, 1.1, 0.86)[..., None]
    colour[house] = roof[house]
    return colour, house | trees


def _farmyards(cells, colour, farmed):
    """A yard and two buildings in the middle of a few of the larger parcels."""
    farm = farmed & (uniform(mix(cells.id, 31)) < 0.035) & (cells.half_u > 9) & (cells.half_v > 9)
    yard = farm & (np.abs(cells.du) < 6.5) & (np.abs(cells.dv) < 5)
    barn = farm & (np.abs(cells.du + 2.6) < 2.6) & (np.abs(cells.dv + 1.2) < 1.6)
    house = farm & (np.abs(cells.du - 2.8) < 1.5) & (np.abs(cells.dv - 1.4) < 2.2)
    colour[yard] = YARD
    colour[barn] = ROOFS[(uniform(mix(cells.id, 32)) * len(ROOFS)).astype(int)][barn]
    colour[house] = ROOFS[(uniform(mix(cells.id, 33)) * len(ROOFS)).astype(int)][house]
    return barn | house


def render(world, layers):
    canvas, blocks, cells = world.canvas, world.blocks, layers.cells

    def line(distance, half_width):
        """How much of a sample a line covers, given the sample's distance from its centre."""
        return np.clip((half_width - distance) * canvas.scale + 0.5, 0, 1)

    # Fields run on under an airfield's grass, without the hedges, tracks and yards they had.
    farmed = layers.airfield.ground == 0 if layers.airfield is not None else np.ones(cells.id.shape, bool)
    colour = _fields(world, layers)
    raised = _farmyards(cells, colour, farmed)

    # A parcel ends at its own sides or at the block's border, whichever is nearer.
    verge = blocks.edge - blocks.road
    inset = np.minimum(cells.inset, verge)
    boundary = uniform(mix(cells.id, np.where(cells.inset < verge, cells.side, 4)))
    hedged, tracked = farmed & (boundary < 0.45), farmed & (boundary > 0.45) & (boundary < 0.6)
    # Every parcel ends in a furrow, a thin dark line, whatever else marks its sides.
    colour *= (1 - 0.05 * smoothstep(2, 0, inset) - 0.32 * line(inset, 0.4))[..., None]
    colour = blend(colour, TRACK, 0.85 * line(inset, 0.35) * tracked)
    colour = blend(colour, HEDGE, 0.9 * line(inset, 0.55) * hedged)
    # Trees stand along a hedge in runs with gaps, not at even spacing.
    trees = hedged & (inset < 2.4) & (world.band("hedge trees", 5.5) + 0.8 * world.fractal("hedgerows", 45, 1.2) > 0.5)
    colour[trees] = TREE + 5 * world.band("crowns", 2.8)[trees][:, None]
    raised |= trees

    homes, built = _village(world, layers)
    colour[layers.village] = homes[layers.village]
    raised = (raised & ~layers.village) | (built & layers.village)

    # Spurs and gullies too small for the height samples still catch the light on a hillside.
    spurs = np.minimum(layers.height / 0.25, 1) * np.abs(world.fractal("spurs", 130, 1.4))
    slope_x, slope_y = canvas.slope(layers.height - 0.035 * spurs + 0.008 * world.fractal("ground", 90, 1.5))
    shade = np.clip(SUN * (slope_x + slope_y) / np.sqrt(2), -1.5, 1.5)
    colour *= (1 + 0.08 * shade)[..., None]

    forest = layers.forest
    crown = world.band("crowns", 2.8)
    sunlit_edge = forest & ~canvas.shift(forest, 1.2, 1.2)
    canopy = (0.27 * crown + 0.25 * (crown - canvas.shift(crown, 0.9, 0.9)) + 0.12 * world.band("clumps", 9)
              + 0.3 * world.fractal("stands", 200, 1.6) + 1.0 * shade + 0.7 * sunlit_edge)
    colour[forest] = ramp(FOREST, canopy[forest])

    # Roads cross woods as faint tracks; only a main road stays clear of the canopy.
    surface = line(blocks.edge, blocks.road) * (blocks.road > 0) * farmed
    surface *= np.where(forest, np.where(blocks.main, 0.7, 0.2), 1)
    colour = blend(colour, np.where(blocks.main[..., None], MAIN_ROAD, LANE), 0.75 * surface)

    # The sun is in the north-west: woods throw a longer shadow than hedges and houses.
    tall = (raised & ~forest).astype(np.float32)
    wood = forest.astype(np.float32)
    cast = np.maximum.reduce([canvas.shift(tall, 0.8, 0.8), canvas.shift(tall, 1.6, 1.6),
                              canvas.shift(wood, 1.2, 1.2), canvas.shift(wood, 2.4, 2.4)])
    colour *= (1 - SHADOW * cast * (1 - np.maximum(tall, wood)))[..., None]

    if layers.basin is not None:
        depth = layers.basin
        colour = blend(colour, BANK, 0.6 * smoothstep(-0.012, 0, depth))
        water = blend(np.broadcast_to(np.float32(WATER), colour.shape), SHALLOW, 0.8 * smoothstep(0.04, 0, depth))
        water = water + 2.5 * world.fractal("water", 90, 1.2)[..., None]
        colour[layers.water] = water[layers.water]
    if layers.airfield is not None:
        colour = blend(colour, layers.airfield.colour, layers.airfield.cover)
    return colour
