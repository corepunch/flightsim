"""Satellite-style ground maps cut into reusable tiles.

A map is 16 × 16 patches of 16 × 16 tiles of 64 × 64 texels, the layout the
Ace Combat 04 ground uses (TERRAIN-REFERENCES.md). One base patch wraps onto
itself. Every other patch is the base with stamps, local edits that stay
clear of the patch's border tiles, so any patch can lie beside any other and
the tiles a stamp leaves alone are stored once.

    grid       the patch canvas and its wrapping operators
    noise      seeded noise fields and per-object hashes
    blocks     roads and the blocks of land between them
    fields     the brick pattern of parcels inside a block
    layers     relief, water, woodland and settlements of one patch
    paint      ground colour from those layers
    airfield   the drawn airfield
    photo      what the camera adds, and the shared palette
    patches    the patches of a map and where each one goes
    tiles      the atlas, the placement table and the heightmap
    compare    side-by-side sheets against a reference
"""
