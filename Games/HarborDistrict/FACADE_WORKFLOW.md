# Harbor District facade workflow

1. Inspect the footprint, adjacent buildings and street in the [district plan](STREETS.md).
   Shared wall boundaries determine whether a face can have windows.
2. Use [Elevation](Tools/city/buildings/architecture.py) to classify usable runs,
   openings, arcades and room clearances. Keep these records in metres.
3. For the [Harbor District sheets](FACADES.md#harbor-district-building-sheets),
   keep two complete bays across and four storeys down per source tile. Record
   the source intervals in [elevations.csv](Tools/Textures/elevations.csv).
   Check repeat bounds on both axes for clipped openings. Keep at least
   16 px above and below each opening in the calibrated 128 px cell.
4. Record the family and opening margins in [fits.csv](../../Plugins/Buildings/Art/BuildingSheets/fits.csv)
   through the [importer](Tools/Textures/import-building-sheets.py). Add the tile
   to the appropriate finish lists. For a carved elevation, record the
   matching uncarved photo in the `plain` column of [courses.csv](../../Plugins/Buildings/Art/BuildingSheets/courses.csv).
   Check all four bays of the packed texture. Verify [catalog.json](../../Plugins/Buildings/Textures/Architecture/catalog.json)
   shows at least 32 × 32 pixels of glass. Keep all building images directly
   in [architecture textures](../../Plugins/Buildings/Textures/Architecture). [ElevationBuilder.row](../../Plugins/Buildings/src/LCBuildingGenerator.swift)
   shares the cell with the glazing and [FacadeBand](../../Plugins/Buildings/src/LCOpenings.swift).
   Keep cuts in increasing wall-X order and use the same profile for the
   lining. Use [storefront photos](../../Plugins/Buildings/src/StorefrontPhoto.swift) at
   street level, including unnamed bays. Use `facadePanel` for the remaining
   wall. Map blind walls in metres with `blindUV` and `blindWallSlot`. Keep doors and passages
   separate. Check all three detail levels for aligned windows and unstretched blank walls.
5. From the game directory run `Tests/check.sh assets` for texture changes.
   Follow the [group selection rules](AGENTS.md#harbor-district-iteration)
   for geometry or plan changes. [Rebuild the district](STREETS.md#rebuild-the-district)
   only on explicit request. For a requested visual review check pane alignment
   on two blocks at close range and from down the street.

## The GTA III reference

The local PC disc is used read-only. IDE points to the model and texture
dictionary; IPL tells where the model is placed; DFF is the mesh and TXD
contains the images. These are separate from physical collision. This
lets us distinguish a painted sash, shop sign, or cast shadow from real
geometry. For instance, the inspected Portland tenement uses one two-triangle
wall and a repeated four-window tile to show 16 windows; its entrance
steps are geometry. See [the reference notes](FACADES.md) for measured
examples. Keep all extracted meshes and images out of the build.

### Additional stock samples, measured locally

| GTA III PC building | Near / far triangles | Reusable observation |
| --- | ---: | --- |
| Luigi's club, `luigiclubout` | 997 / 64 | A small neon strip repeats across the modeled frontage. The far club face uses a 64 × 64 composite; a separate model handles the interior. |
| Chinatown mixed-use, `chinaquadhouse` | 1,728 / 55 | Storefront composites do most of the work. A 128 × 128 window strip repeats three times across a 6 m, two-triangle wall section; the far proxy uses two 64 × 64 façade composites. |
| Joey's garage, `jogarageext` | 336 / unmeasured | Roof equipment and the shutter setback contribute real depth; a repeated 128 × 128 window strip gives rhythm cheaply. |

Counts are for each complete sampled mesh, not a single wall. File or
material names cannot establish where Rockstar originally obtained the
photography. The useful precedent is how the mesh and texture divide the
work, not the original pixels.
