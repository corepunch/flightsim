# Harbor District façade workflow

Mercer is the reference for this workflow. The new building worked because we
used a photograph to supply the architecture and materials, then modeled only
the depth you can actually see. The earlier corner read as a kit of colored
boxes: oversized identical signs and awnings, unrelated window graphics, and
a strip of brick stretched across a 13 m wall.

## 1. Start with one believable building

- Pick a straightforward mass already supported by the city's block plan.
  Preserve the door addresses, passages, lot bounds, and collision. A visual
  window recess and a walkable doorway are different features and need
  different geometry and tests.
- Choose one identifiable CC0 photo family for each building. Prefer an
  evenly lit, nearly straight-on shot with known sash proportions, usable
  masonry, and no strong cast shadow. Record the original page, creator,
  license and exact source filename before cooking it. Every visible
  building surface, including fallback masonry and glazing, takes its
  texture from verified CC0 photography. Do not generate surface pixels
  in engine code. Cropping, rectifying, tiling and normalizing photographs
  offline are allowed. Use geometry for ordinary lettering and keep vertex
  AO separate from the material. Don't use image search's license
  filter as evidence by itself.
- Replace real signs and logos with minimal fictional lettering. Remove
  street furniture, people, cars and hard shadows from any crop used as
  a texture. Keep neighboring buildings different in masonry, floor rhythm,
  and window proportion, but give each building consistent materials around
  its corner. Don't repeat a full photograph wholesale on all four sides.

### Waterfront and inland streets

`Lot.era` uses the distance from the closest footprint edge to the city
boundary. Within 40 m the promenade has light weathering. Beyond a seeded
threshold of 50–65 m, historic blocks have deeper reveals, smaller sash
windows, raised headers, mineral stains and longer runoff below the sills.
Market Circle keeps its mixed architecture. Both detail levels use the same
plan. A measured photo elevation keeps its original openings.

The six waterfront businesses use [original sign graphics](Art/Waterfront/README.md)
on separate boards. The optional `sign` ID in `Data/district.json` selects
the artwork, canopy and furnishing layout. Use a single `signSides` entry
on the walkable frontage. The door, furniture and collision rotate together.
Check the board above the entrance from both sides of the street.

## 2. Lay out the images against the mesh

- Rectify each façade in the offline cooker. Fit the image to the finished
  elevation, not to an arbitrary square. Repeat close-cropped brick or
  stone by **meters** on long strip geometry and side returns. A single
  unit UV square on a long wall turns brick into streaks.
- Author the photo face in `Data/Facades/facades.json`. The current catalog
  binds it by `placementID` from `Data/district.json` and side (0 for +Z,
  1 for +X, 2 for −Z, 3 for −X in building-local space), with `upper`,
  `ground`, or `full` coverage. Use one entry per side. The placement yaw
  rotates these faces and business `signSides` in quarter turns. Window and sill
  coordinates are normalized `[left, top, right, bottom]` in the finished
  photo, not coordinates in the original download.
- Spend triangles where the view changes from an oblique angle: an inset
  window reveal, a thin sill, a physical header, a doorway, or a projecting
  cornice. Leave muntins, paint wear and tiny fittings in the photograph.
  Keep ordinary glass shallow (roughly 13–22 cm where the source calls for
  it); don't carve every opening to the depth of a door. Mercer keeps its
  existing recessed vestibule, not a new interior system.

## 3. Model a continuous projecting course

A belt cornice is not four boxes over a flat wall. Define one `upperProfile`
on **one** of the lot’s four `upper` entries in `Tools/cook-facades.py`.
The other three elevations supply their own photographs but share the same
geometry. For Mercer, the catalog contains:

```json
{
  "overhang": 0.36,
  "returnV": [0.073, 0.116],
  "courses": [
    {"top": 0.500, "bottom": 0.522, "projection": 0.255},
    {"top": 0.522, "bottom": 0.543, "projection": 0.145},
    {"top": 0.543, "bottom": 0.565, "projection": 0.072}
  ]
}
```

- **Overhang** is metres per side above the shop, not an edit to the
  playable lot. Mercer’s 13.20 m footprint becomes 13.92 m on floors 2–3.
  The roof follows the expanded wall. The underside closes back to the
  original wall at 3.40 m; the porch and paths do not change.
- **Courses** are ordered top-to-bottom, in normalized image Y. Find the
  original molding in each photo and place it on the new geometry itself.
  Here the band starts at pixel 272 of 544 (6.50 m above the city datum).
  Its three steps project from the upper wall, not cumulatively from each
  other. Shared edges turn into horizontal faces; each side widens by the
  projection at both ends, so the corners meet at a 45° miter.
- **returnV** picks a clear strip of the same photo for tops and undersides.
  Do not sample a sash or signage there. Keep windows and sills outside
  courses. The profiler requires four upper-only faces without fire escapes;
  missing or incompatible input falls back to normal walls for the whole lot.
- Both LODs keep the overhang and courses. Only individual window relief
  drops at distance. Vertex colors combine local occlusion under the lip and
  in window returns with directional sky visibility from neighboring lots.
  Only obstacles in front of each face count. The local window profile
  and ambient shading are separate from the sun, and require no extra
  texture, material pass, or per-frame bake.

## From lot to room

The [Building Nodes floor and panel model](https://durman.github.io/BuildingNodesDocs/data_structure.html)
is a useful reference for fitting repeated bays to a wall. Harbor builds
the geometry directly in Swift. No Blender installation is required.

1. Resolve dimensions, setback and entrance once in `BuildingPlan`.
2. Supply regular floor patterns or a list of measured rectangular holes.
   The cooker must list each opening, including mirrored courses and bays
   at street level. Mark solid inset doors separately.
3. Build the wall around each hole. Pass its bounds to `WindowShell.opening`
   for the reveal, frame, sill and reflective glass. Neither distance
   tier may fill that opening with a pane photograph.
4. Gather all four elevations before partitioning rooms. Align generated
   floors with measured windows where a full photograph meets a regular
   wall. Pair adjoining end windows on the same storey in a rectangular
   room. Use each pane's own width, height and position for its opening.
   Keep the interior doors on solid walls.
5. Check the daylight and ambient-only views. The exterior surfaces use CC0
   photographs. The approved room atlas exception and reflection capture
   are documented in [FACADES.md](FACADES.md#one-building-plan).

For geometry changes against the existing cooked photos, use
`python3 Games/HarborDistrict/Tools/cook-facades.py --layout-only Games/HarborDistrict/Data/Facades`.
The original photos are required for changes to image crops or composition.

## Curved frontages

Market Circle occupies the junction at (48, 48). Its 4.85 m planted island
and 4.8 m corner curb radii determine the driving and pedestrian approaches.
The street network still uses the original grid. The office and walk-in
terrace follow concentric arcs around the island. Two warehouses use
convex corner fillets. The terrace bend stops short of the door jamb.
Its ground floor has a hollow curved wall and a straight entry. Furniture
sits against the straight sections. Each floor fits separate window runs
on either side of the bend so the change of direction falls on masonry.

The generator resolves openings and paired views in flat wall coordinates.
[BuildingPlan](Swift/BuildingPlan.swift) then places the ends of each room
on its actual curve. Its back wall runs parallel to the chord between
the two ends. A shared partition follows the bisector of the two inward
normals. The floor and ceiling meet the curved glass along their front edge.
Doors follow the straight partitions. Where the curve approaches another
wing, the opposite room stops at the available depth.

[RoundedFacade](Swift/RoundedFacade.swift) cuts the triangles of the
shell, glass, walk-in floor and details on the same sixteen angular
sectors. It projects them through the lot's
`HarborCornerArc` and adjusts wall UVs to the arc length. Ground collision,
camera and district AO use 32 narrow strips per curved corner. Aircraft
clearance uses the circular equation directly. These two corner profiles
do not yet express arbitrary road splines or general polygonal lots.

## Window selection

Use one building plan. Decide what the player can see for each room before
choosing its rendering cost. Keep at least one visible interior on every
building. Both measured and regular bays use [WindowTreatment](Swift/WindowCoverings.swift).

| Sightline | Treatment |
| --- | --- |
| Playable interior | Keep the real room, furniture, entry and collision. Never put a second room behind its windows. |
| Large clear pane, shop, lobby or view through a corner | Keep a full interior at any height. Share adjacent views into the same room. |
| Partly open curtains or raised blinds | Keep depth behind the visible opening. Vary how much of the room can be seen. |
| Private room with an opaque covering | Keep the reveal, frame, sill and shaded glass. Put a recessed curtain, blind or frosted panel behind it. Omit hidden room geometry. |
| Distant view | Simplify small details while keeping the same opening, covering, reflected brightness and light state. |

Homes use drapes, office and commercial windows use blinds and warehouses
use obscured glass. Keep street displays and low corner views clear.
Upper corner rooms can have curtains or raised blinds. Use the same
covering on both faces and keep at least 40% of each pane open.
Other wide windows and lower floors
have a higher chance of showing a room.
The placement seed keeps the result stable when the camera moves.

For a future night pass, choose lighting per dwelling or office suite,
independently of visibility. A covered window may glow softly
at night. A clear room may be unlit. Test one occupied group in three on a
residential evening as a starting art direction, with fewer lit offices after
hours. A shop follows its opening hours. Attenuate reflected sky in alleys
independently of light coming from inside. Verify on foot, from a moving
vehicle and from above before optimizing by screen size.

### Reference evidence

GTA IV uses several treatments. The [Various Fixes model notes](https://github.com/valentyn-l/GTAIV.EFLC.Various.Fixes/blob/main/README.md)
document transparent, emissive and reflective window surfaces, including
reflections on a distant building. The [More Visible Interiors author](https://www.gtainside.com/gta4/mods/167832-more-visible-interiors)
documents existing rooms hidden by exterior windows and distinguishes
decorative rooms added by the mod. The [Middle Park East safehouse](https://www.grandtheftwiki.com/Middle_Park_East_Safehouse)
is an upper-floor counterexample to a street-level-only rule. These sources
do not establish a percentage of rooms by floor. The selection rules
above are specific to Harbor District.

## 4. Cook and check

```sh
python3 Games/HarborDistrict/Tools/cook-facades.py /path/to/cc0-photos Games/HarborDistrict/Data/Facades
python3 Games/HarborDistrict/Tests/check-facade-catalog.py
```

See [the façade credits](FACADES.md) for the current inputs. The game loads
the cooked images and catalog, not the originals or the cooker. Share the
same image between the close façade and the simplified far proxy. Preserve
the alpha/geometry silhouette of actual projections rather than adding
a second, painted copy of them.

Check the same building from both sidewalk approaches and across the
detail transition. Look for wrong-handed windows, a texture that stretches
around the corner, double signage, light leaks above display bays, or old
geometry showing through the new face. Check a door approach using normal
movement, not just photo mode. Compare at least one matched before/after
camera in the native renderer; a rectified texture sheet alone won't catch
any of these. Adjacent blocks should be added only after the street-level
read is good on the first one.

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
