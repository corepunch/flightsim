# Harbor District facade workflow

1. Inspect the footprint, adjacent buildings and street in the [district plan](STREETS.md).
   Shared wall boundaries determine whether a face can have windows.
2. Use [Elevation](../../plugins/city/tools/city/buildings/architecture.py) to classify usable runs,
   openings, arcades and room clearances. Keep these records in metres.
3. Keep each complete upper front in [Facades](../../plugins/buildings/textures).
   Record window bounds in [photo-records.json](../../plugins/buildings/art/building-sheets/photo-records.json), with V measured from the bottom.
   [LCPhotoRecordPlate](../../plugins/buildings/src/LCPlate.m) projects the same
   photo onto the wall and every recessed opening. Ship the photograph at 1024 px
   on its long edge. Keep its aspect ratio and normalized window bounds.
4. Keep the [Harbor District sheets](FACADES.md#harbor-district-building-sheets)
   for individual details such as dormers. Use [storefront photos](../../plugins/buildings/src/LCStorefrontPhoto.m) at
   street level, including unnamed bays. Keep doors, frames and lettering in
   the complete photograph. Record the glass rectangle and, where the
   photograph has a fascia, the marquee crop of that fascia.
   Check the same image and UV coverage at all three detail levels.
   Reserve repeating wall materials for blind walls and foundations.
5. From the game directory run `tests/check.sh assets` for texture changes.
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
