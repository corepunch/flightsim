# Building Harbor District

Start with the street and the sightlines a player will have from it. Decide
which doors they can enter, which windows they can see through, and where a
solid pier, curb or partition must interrupt the view. Resolve those decisions
once per lot. Use the same result for geometry, lighting, collision and both
levels of detail.

## What belongs where

| Decision | Owner | How to change it |
|---|---|---|
| Building dimensions, use and material family | [Building recipes](Tools/cook-building-plan.py) and [definitions](Data/buildings.json) | Edit the recipe for a reusable shape. Run the cooker and review both JSON files. |
| Address, orientation, seed, mural and tenant | [District](Data/district.json) | Keep the placement ID stable. The cooker preserves authored positions, rotations, seeds and placement art. |
| Streets, footprints, porches and arcs | [District definition](Swift/DistrictDefinition.swift) | Resolve local sides before rotating a placement. Sides 0 through 3 face +Z, +X, −Z and −X. |
| Storeys, bays and partitions | [Building plan](Swift/BuildingPlan.swift) | Derive the roof, setback, floor breaks and openings together. Collect all four elevations before pairing rooms. |
| Photographed fronts | [Facade catalog](Data/Facades/facades.json) and [cooker](Tools/cook-facades.py) | Bind a crop by placement, side and vertical span. Measure the holes and solid doors. Preserve the crop's proportions. |
| Doors, furniture and collision | [Ground floor](Swift/Interiors.swift) and [renderer](Swift/RoomRenderer.swift) | Place each fixture in the entrance frame. Draw it from the same record that the movement system uses. |
| Shell, trim and surface finish | [City scenery](Swift/CityScenery.swift) | Cut walls around the openings. Batch the fixed surfaces, then attach shared glass, interior and sign nodes. |

The current district has 59 placements from 46 definitions. One generator
handles an older brick office, a hotel and an apartment on a bend. A measured
photo contributes opening coordinates to that generator. A regular wall
calculates the coordinates from its available width and its window pattern.
Both feed the same window builder. This keeps the returns, roofs and distant
views consistent when a new photo replaces one face.

## Choose the street character

Measure from the footprint edge closest to the city boundary. In this square
district the distance is `120 − max(abs(center) + footprint / 2)` in metres,
using the rotated footprint. A long wing can reach the waterfront even if
its centre sits well inland. This measure assumes the current shoreline.

| Location | Window and surface choices |
|---|---|
| Up to 40 m from the edge | Light weathering at 0.25 strength. The six signed businesses use generous upper windows and a 16 cm recess. Hotels use pale plaster. |
| Middle streets | Original material family and 1.0 wear. Terraces and styles 0 and 4 retain traditional detailing. Market Circle's bends keep their existing mix. |
| Beyond the parcel threshold | The threshold is 50, 55, 60 or 65 m from the placement seed. Historic walls use 1.55 wear, brick or rendered finishes, raised headers and projecting courses. Recesses are 26 or 28 cm. |

Inland, fit an integer number of bays to each straight or curved run. The two
historic patterns aim for 2.45 and 2.72 m spacing. Glass takes 41% or 45% of
the fitted pitch before jamb limits. One sash has a centre bar and rail,
the other has three small lights over one clear pane. Keep measured openings
and shop displays where the frontage calls for them. The seed also keeps a
block stable when the camera moves or the build order changes.

### A worked example on the north beach

Follow `r0c1.house-0-1` from its placement to the business with the same ID.
Its single sign side is 2. The entrance faces local −Z. The `redClaw` sign
selects the seafood artwork, striped awning and a pair of rows of dining
booths. Walk through the centre to check clearance. Compare the neighbouring
`r0c1.house-0-2` office and its desks, then look across the road to check
that both names remain readable.

| Beach | Hotel | Restaurant | Agency |
|---|---|---|---|
| North | Hotel Maris | Red Claw Seafood | Tideway Realty |
| West | Palm Court Hotel | — | — |
| South | — | Luna Pizza | Bay Real Estate |

To add another tenant, give it a stable ID and use in
`HarborBusinessDefinition.Sign`. Register its artwork in the explicit row
list in `WaterfrontSigns`. Keep the walkable side free of murals. Crop the
individual signs before mipmapping so smaller versions cannot borrow colour
from an adjacent row. Add the board to the shared entrance node so it rotates
with the door and survives a detail change. The [master and prompt](Art/Waterfront/README.md)
describe the six existing designs. These shops provide scenery and walkable
interiors. Transactions and hotel booking would need separate gameplay.

## A window is a sightline

1. **Keep the hole.** Build the masonry up to the jambs. Give the reveal,
   sash and sill depth. Let the exterior own the outer face and terminate
   the interior slab at the lining. Two surfaces in the same plane cause
   the bright flickering stripe once visible between floors.
2. **Choose the interior by visibility.** A walkable ground floor already
   has walls and furniture. A clear display or a partly covered window
   needs depth behind the clear glass. Fully closed curtains,
   blinds or obscure panels can replace the hidden shell. This decision is
   per room, including upstairs. See [the selection rules and evidence](FACADE_WORKFLOW.md#window-selection).
3. **Project a calibrated view.** The [room shader](Swift/WindowRooms.swift)
   reads a 4-column × 8-row atlas with 512 × 256 cells. Each view must show
   the rear wall, both side walls, floor and ceiling. Measure the front and
   rear corners per cell and update both calibration arrays if the art changes.
   The meeting lines must stay continuous when the player walks past. A flat
   furniture photo will slide or stretch at oblique angles.
4. **Preserve corner views.** Pair end windows on matching floors. Keep
   the masonry at the turn and put an opening on each side. Both windows
   look into one room. Put decorative doors on solid partitions. Partly
   drawn upper corner coverings leave at least 40% of each pane clear.
5. **Reflect the street.** One shared glass material samples a static,
   six-face district capture. Opacity increases at grazing angles. The
   sky exposure stored at each end of a pane attenuates reflected radiance
   toward dark wall bounce in an alley. Moving vehicles and the exact
   opposite building are outside the scope of this approximation.

## Follow a bend without folding the rooms

Market Circle at (48, 48) tests the junction, planted island, approach lanes,
curbs, pedestrians, fronts and collision together. The office and terrace
follow the road inward. Two warehouses round outward. The street network
still uses a grid. Arbitrary parcel polygons and road splines remain open work.

Split a run at the change of direction and reserve 40 cm on either side
for masonry. Fit the windows independently, even on a glazed ground floor.
Keep the entrance straight. For each room, make the back wall parallel to
the chord across its frontage. A shared partition bisects the two inward
normals. This shares the angular change evenly and leaves the back walls
straight. Resolve partitions even behind closed blinds.

[RoundedFacade](Swift/RoundedFacade.swift) cuts the exterior, glass and
details along common angular boundaries. Follow arc length for the UVs.
Check the inner and outer bends from above, from the sidewalk and through
both windows. See [curved frontages](FACADE_WORKFLOW.md#curved-frontages)
for the collision approximation and the exact aircraft clearance test.

## Keep tiled textures at 128 texels per metre

Use the decoded image size on each axis. A 256 × 256 tile covers 2 × 2 m,
512 × 512 covers 4 × 4 m and 1024 × 1024 covers 8 × 8 m. A rectangular
512 × 256 tile covers 4 × 2 m. Doubling both dimensions gives four times
the area at the same density. To keep bricks the same size, a wider tile
should contain more bricks.

[SurfaceTile](Swift/CityScenery.swift) converts mesh coordinates in metres
to repeats. For primitives with normalized UVs, supply the physical span of
each axis. Use the circumference and height for cylinder sides and the
diameter for caps. Apply the rule once to the base image. Room projections,
fitted facade photos, signs, masks and model atlases keep their authored UVs.
Mipmaps leave the physical repeat unchanged.

## Separate surface wear, ambient visibility and direct light

| Symptom | First place to check |
|---|---|
| Tiny bricks, uneven sharpness or a seam under a window | Check the decoded dimensions and the UV scale on both axes. Use surface positions across cuts and unfold the sill around the front lip. |
| A building looks freshly painted | Use the existing concrete photo samples at different scales for streaks, mineral deposits and base dirt. Concentrate runoff under sill ends. Reserve separate stamps for discrete features like street repairs. |
| The ground darkens but the alley wall stays bright | Check the receiver normal and the wall field. Ground samples 32 directions within 8 m. A wall integrates 15 directions facing outward, reusing skyline hits up each column. The owner must be excluded. |
| A dark alley has bright blue mirrors | Check both endpoint exposures on the glass. Dimming the whole sky or increasing opacity also changes open streets and hides interiors. |
| A sill, cornice or fixture seems to float | Check the local occluder boxes, the sill underside and the vertex spacing near contacts. The contact calculation takes the strongest blocker in each direction so coincident solids do not double the shade. |
| A bright strip appears on the horizon | Check [fog and camera openness](Swift/CityRenderer.swift) together with the sky and sea. The current muted fog starts at 70–115 m and ends at 340–502 m as the camera rises or approaches the coast. |

Static ambient visibility is baked into the geometry at assembly. The mesh
needs enough vertices to represent the gradient. Keep the sunlight and the
moving actors' geometry shadows independent. Compare the same alley with
sunlight disabled and check an exposed face of the same building as a control.
See [ground and wall AO](STREETS.md#static-vertex-ao) and
[local contact shading](FACADES.md#surface-scale-and-contact-shading).

## Streets, sand and dressing

Give each shared span and junction a single owner. Use world-space metres
for the road so the grain matches at intersections. Grade the common asphalt
with photo detail. Follow the lanes with wheel wear, fade it at crossings,
curve it around the island and follow the gutters with dirt. Seed patch and
drain placement per span. Keep paint and repairs out of collision.

The 2.7 m alpha fade on connecting road arms uses a second UV channel.
It joins asphalt treatments. At the coast the sand mesh meets the edge of
the city at height zero. [Coast.bed](Swift/Coast.swift) also drives walking
and water depth. Elevation darkens wet sand. A feathered sand overlay on
pavement would be a further refinement. Check the join at a straight edge
and a city corner before changing the height or the texture.

Group [street props](Tools/STREET_PROPS.md) by purpose. Keep bins and
seating near stops, loading equipment beside service fronts and the
paths through doorways clear. Check [foliage](Tools/FOLIAGE.md) at street
height and from above to catch a disappearing crown or a blocked crossing.

## What to take from references

Mesh counts in a package do not identify an artist or a license. Submeshes,
repeated pieces and distance variants can all inflate a count. Record the
original source, author, license, file and crop before bringing an asset into
the project. Keep observations about composition separate from the asset
registers in [Facades](FACADES.md) and [Streets](STREETS.md). The room sheet
and sign artwork have their own provenance. Keep the generated masters
outside the shipped data when a runtime copy is available.

The same principle applies to [vehicles](VEHICLES.md) and
[characters](CHARACTERS.md). Judge the sedan's silhouette and panel joins
before adding paint and reflections. Fit heads to the shared rig, paint to
the actual UV layout and check profiles and moving joints. The character
guide records the motion sources separately from the meshes and portraits.

## Verify a change

Run these checks from the repository root. The camera check is a separate
renderer review and takes longer than the default headless tests.

```sh
./Tools/run-unit-checks.sh
bash Games/HarborDistrict/Tests/check.sh
python3 Games/HarborDistrict/Tools/cook-building-plan.py --check
python3 Games/HarborDistrict/Tests/check-architecture.py
python3 Games/HarborDistrict/Tests/check-facade-catalog.py
bash Games/HarborDistrict/Tests/check-camera-render.sh
make macos GAME=HarborDistrict
```

For visual review, use the same camera and light before and after the edit.
Check the affected lot and a second example. Approach inside 38 m, then
back beyond 46 m. The two thresholds prevent rapid switching. Recesses,
glass, coverings, room orientation and shade should hold as the fine trim
changes. Walk through the nearest door, look across the alley, then view
the roof and bend from above. Verify the cooked files in the built bundle.
