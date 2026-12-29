# Harbor vehicle art

Each car draws a paint and a wheel face from its ID and style using the process seed.
It keeps both through streaming, entering the car and LOD changes. Require both cooked LODs, the material strip
and the reflection probe; do not silently substitute another model. The wheel
pivots also determine wheelbase and steering. Shadowing comes from the actual
vehicle geometry under the scene light, not projected tire or underbody blobs.
No Gran Turismo or Grand Theft Auto assets are used.

## Bus models

The teal 01 shuttle is 6.8 m long. The red 02 city bus is 8.2 m long and
has a rooftop air conditioner. [TrafficTests](tests/TrafficTests.m)
exercises the buses on a closed course. Neither city schedules bus service.

[HarborTransit](cgame/HTransit.m) rounds the turns and projects each sign
onto the route. Drivers brake by distance along the route, line up the front
door with the pole and wait five seconds. The door opens and closes during
that pause. A traffic delay elsewhere leaves the next stop unchanged.

The coaches share the [wheel openings and inset seals](tools/vehicles/panelcar/box.py)
with the cars. The [bus recipe](tools/vehicles/panelcar/bus.py) cuts the curbside skirt
short of the step well and hangs the boarding door and its glass from one
hinge. The roof rolls 32 cm on all four sides and rises another 75 mm to
the centre. Both levels keep the route digits, seats, floor and skirts.

| Bus | Body near | Body far | With wheels near | With wheels far |
|---|---:|---:|---:|---:|
| 01 | 1,720 | 666 | 2,520 | 858 |
| 02 | 2,132 | 798 | 2,932 | 990 |

## Elevated rail coach

The [rail coach recipe](tools/vehicles/panelcar/rail.py) uses the same corner
rolls, inset window seals, material batches, and baked vertex shading as the
buses. The 14.36 m body has a curved roof, a split cab windshield, glazed
double doors, seats, roof equipment and two rail bogies. Both levels share
the 512 × 512 [finish atlas](data/vehicles/rail/loop-coach.png). The
authoring chart remains 1024 × 512, archived separately; the runtime cook
reduces only horizontal density to about 35 texels per metre along the side
and keeps the full vertical siding and stripe calibration. The normalized UV
layout, all mesh topology/LOD budgets and physical contact geometry are
unchanged. The atlas combines the CC0 [Metal Plate 02 photograph](FACADES.md#exterior-sources)
with fitted siding, underframe details and original Lakefront Transit graphics.
Upholstery, trim and the reflection strip reuse the road fleet's maps.

Each bogie pivots according to both axle positions on the rendered rails.
The treads use the rail heads as their zero height.

To reproduce the bounded runtime art from the exact externally archived
Harbor oversized-originals ZIP, run the archived-master replay recipe
with Pillow 11.3.0 (it checks both source-master hashes and all sixteen
original livery cells):

```sh
python3 games/harbor-district/tools/vehicles/derive-runtime-raster-budget.py   /path/to/Harbor-Oversized-Originals.zip games/harbor-district/data/vehicles
```

The full vehicle cook includes the coach. To rebuild just its 2,080-triangle
near mesh, 1,088-triangle far mesh and finish, run

```sh
python3 -B games/harbor-district/tools/vehicles/cook-vehicles.py games/harbor-district/data/vehicles/rail --rail
```

The [district check](../../plugins/city/tests/SurveyReview.m) with `--drive` measures wheel contact
and verifies the live coach asset and starter drive without writing images.

## Vehicle geometry and materials

The [half-box recipe](tools/vehicles/vehicle-source/BoxCars.md) builds the sedan
and ten [lineup profiles](tools/vehicles/vehicle-source/Lineup.json) in metres.
The detailed shell includes floor, liners, bumpers, glass and seals and
uses at most 1,500 triangles. The cabin, engine, attached equipment and
rotating wheels are counted separately.

[Export](tools/vehicles/panelcar/box_asset.py) cuts the doors from the curved
shoulder down to the arch lips and fixed rocker. It mirrors the half
shell once, welds normals across material cuts and packs the moving
panels into index ranges. The hood pivots at the cowl. Cab-over vans and
buses have a fixed nose. The renderer hides the engine while the hood
is shut. Both levels share the hinges and wheel centres. Gameplay reads
the fitted seat, front door pivot and collision bounds from the fleet data.

The cabin budget is 130 triangles up close and 90 at distance. Keep the
front cushion edges used to verify seated contact. Each headrest uses six
triangles with a tapered top at both distances. The roof and window meshes
also drive [owner-local cabin fitting](tools/characters/basepack/fit_vehicle_cast.py).
After a change to the roof, doors or seats, recheck both the stock eligible
occupants and any local roster before playing it.

### Build and review

Run these commands from the repository root.

```sh
bash games/harbor-district/tools/vehicles/cook-vehicles.sh
python3 -B games/harbor-district/tools/vehicles/prove-box-cars.py
python3 -B games/harbor-district/tests/check-panel-sedan.py
bash games/harbor-district/tests/check-vehicles.sh
```

The [cooker](tools/vehicles/cook-vehicles.py) takes an output directory. With
`--lineup`, pass the Lineup directory itself to build the ten profiles
and both buses. With `--profile path/to/example.json`, supply one
`BodyStyle` object to build a single car named after the file.
The output uses the version 4 vehicle mesh with a required finish record
for cars. Rebuild custom profiles created before the atlas change.

Run the manual macOS reviewer and open `build/HarborLineup/index.html`.

```sh
bash games/harbor-district/tests/review-vehicles.sh
```

- **Lineup** shows the original sedan and ten additional bodies in matching paint,
  with the same wheels, lights and cameras. Start with the side view.
- **Compare** pairs bodies or detail levels. To compare a revision, render
  the reference into `build/HarborLineup/Before` using the same manual
  renderer before changing the model. The page detects its `review.json`
  and offers **Before vs now** for the available views.
- **Geometry** pairs near and far wireframes, clay or normals. Check the
  front and rear bumper normals, the glass and the wheel close-up. Click
  any image to inspect it at full resolution.
- **Finishes** isolates catalogue paint and wheels, all sixteen liveries
  and four stages of wear. Each folder records the assignments in
  `finishes.json`. The renderer also accepts `--shuffle` for a random mix.

The reviewer also accepts `--buses`. Select **Buses** under **Finishes**
for the two transit bodies. Use **Open door** for the entry steps and
**Underside** to see how the shared floor map fits the wheel cutouts.

### Impact marks

The [damage word](ARCHITECTURE.md#car-damage) drives both the mesh and the
finish. To inspect one word on the traffic sedan, use the existing reviewer.
It renders the front and rear at both distances. The examples below show
a centered front impact and a driver-side front corner hit.

```sh
game=games/harbor-district
out=build/HarborChecks/Impact
mkdir -p "$out"
bash "$game/tests/build-review.sh" "$out" VehicleLineup
"$out/review" "$game/data/vehicles/lineup" "$out/front" --damage 5
"$out/review" "$game/data/vehicles/lineup" "$out/hood-off" --damage 7
"$out/review" "$game/data/vehicles/lineup" "$out/corner" --damage 40
```

[The atlas cooker](tools/vehicles/cook-panel-car-atlas.py) builds one 256 × 128 RGB
mask, `shared/impact.png`, from [deterministic strokes](tools/vehicles/panelcar/damage.py).
Red supplies the cracks. Each windshield spans half of a 256 × 256 tinted
glass texture, about 1.5 × 0.7 metres on the sedan. Both detail levels use
the undeformed glass bounds. Green marks dark rubs and blue exposes primer.

When the damage word changes, the renderer stamps the rubs and primer into
a private copy of the panel detail texture. The 256 × 512 map gives each
side the full resolution of the mirrored 256 × 256 factory map. A door
scrape stays on the struck side. A centered hit spans both halves of the
hood. Weathering, lighting and clear coat apply to the finished surface.
Both detail levels and loose panels share the result. Repainting retains
the marks. Restoring a zero word returns to the shared factory materials.

### Shared vehicle maps

Run `python3 -B games/harbor-district/tools/vehicles/panel_car_wheels.py` to redraw
the ten 128 × 128 wheel faces under `data/vehicles/shared/wheels`. Each
face spans the whole 68 cm sedan tire using 124 pixels across the diameter.
A 15 × 16 pixel strip in the corner repeats once per tread segment. Both
detail levels share a single texture with linear mip filtering and one
geometry section per wheel. [Circular sampling](tools/vehicles/panelcar/circles.py)
limits the gap between a chord and the true circle to 5.5 mm near and
17 mm far. Wheel openings apply the same tolerance between fixed trim
intersections. Rolling wheels and spares use the smallest even count that
fits the tire radius. Centre a tread segment over the contact patch at rest.
Near wheels use 18 or 20 segments at ten triangles each.
The rubber slopes from 73% to 62% of tire radius and ends at the metal
cover, 34 mm inside the sidewall. The slope samples only dark rubber.
Distant wheels use 10 or 12 segments at four triangles each with a flat face.

The two original ImageGen maps in `data/vehicles/shared` are sampled directly
by all paint variants and both detail levels. Use the same materials on
other car models. Each image spans its surface once, without tiling.

- `engine-bay.jpg` is 256 × 256 across the fitted engine tray. The ribbed
  cover follows the raised centre and the radiator faces the nose.
- `underbody.jpg` is 128 × 256 across each floor pan. The muffler is at
  the top of the image. The floor continues around the wheel wells
  without extra exhaust or frame geometry.

### Source photographs

The compact inputs in `tools/vehicles/vehicle-source/panel-materials` use the following
[CC0](https://creativecommons.org/publicdomain/zero/1.0/) sources.

| Input | Source | Use |
|---|---|---|
| `leather.jpg` | [Fabric Leather 01](https://polyhaven.com/a/fabric_leather_01) by Rob Tuytel | Stitched seat panels and inner doors |

The shared 128 × 128 leather photograph is retained in every cabin.
Factory trim is selected by model (warm Regent/Estero, charcoal Marlin/
Sirocco, neutral Pico/Coral, grey Muelle/Bahia, olive Cayo/Sierra) using the
interior material's color multiplier. The stock traffic sedan and buses
keep the original photograph untreated. This affects the textured seat
panels and inner doors in both LODs, with no change to UVs, shell paint,
articulation, glass transmission, geometry budgets or texture set.
Do not infer an appearance from a car's paint or civilian identity:
repainting the body must not change its interior.

The clear coat samples a world-space cubemap using the reflected view
direction. A Fresnel term increases the contribution at grazing angles,
with less reflection close to the road. Six 64 × 64 faces capture a
soft skyline from Sergej Majboroda’s CC0
[Wide Street 01](https://polyhaven.com/a/wide_street_01). This is a fixed
daylight environment. It does not reflect passing traffic or local landmarks.
Rebuild it with `python3 tools/vehicles/cook-panel-car-reflection.py wide_street_01.jpg data/vehicles/harbor-car-reflection.jpg`
using Poly Haven’s tonemapped 8K JPG.

Use `art.mount(on: root, paint: 0x407786, disc: 3)` to choose a color and wheel design (0–9) and
`art.repaint(mounted, to: 0x8B303A)` to repaint it at runtime.
Repainting changes only the selected vehicle’s paint on both LODs and preserves the fascia, interior, glass and wheel textures.
Paint variants share geometry buffers. Both detail levels can reuse the same
paint material for each lamp state. The lamp cache holds weak references
so removing the last vehicle using a finish releases its variants.

### Verification

From the repository root, run `bash games/harbor-district/tests/check-vehicles.sh`.
Pass built `data/vehicles` directories as additional arguments to check exact
inventory and bytes. The headless test verifies the ten discs and moves the camera to 5 m and 50 m from
each spawn and checks the visible geometry, tint, transparent glass, interior,
vertex shading, wheel pivots and absence of legacy blob shadows. The shell switches to far
beyond 30 m and back at 26 m; wheels switch at 28 m. Apple TV performance
is not measured on hardware.

## Technique references

- [GT4 reverse-engineered model notes](https://nenkai.github.io/gt-modding-hub/ps2/models/)
  and [GT4 folder map](https://nenkai.github.io/gt-modding-hub/ps2/gt4/file_structure/)
  distinguish race and showroom meshes, and separate wheels, tires and
  reflection passes. Useful design reference, not evidence that Polyphony
  created its cars with orthographic photography.
- [Projective texture mapping from sparse views](https://www.pauldebevec.com/Research/VDTM/)
  is a precedent for projecting images onto known geometry. Harbor uses
  offline UVs rather than a view-dependent runtime shader.
- [GTA III model viewer by X-Seti](https://github.com/X-Seti/Model-Viewer)
  documents the independent wheel model and shared vehicle texture dictionary
  handling in its loader. The game is a visual floor, not a polygon-count spec.

### Door details and side graphics

The [detail cooker](tools/vehicles/panelcar/box_detail.py) follows each door,
hood and deck edge in the fitted mesh. Each car has two clamped
256 × 256 maps. The grayscale shade map holds occlusion, bevels and
highlights. The transparent detail map holds handles, lamps, side
markers and bumper metal. The `finish` record names both files and
stores the bottom of the rocker in metres. The driver and passenger
sides share the UV layout.

The shader applies paint and signs first, then door details, then road
film and rust. Each finish shares the mesh and maps. Repainting never
requires rebaking a texture.

Run this from the repository root to pack the two
[ImageGen source sheets](tools/vehicles/vehicle-source/logos/Prompts.md) into
`shared/Logos-0.png` and `shared/Logos-1.png` (two 512 × 512 pages).

```sh
make -f games/harbor-district/tests/Checks.mk build/HarborChecks/cook-vehicle-logos && build/HarborChecks/cook-vehicle-logos
```

Sixteen 256 × 128 cells sit in two columns and four rows per page.
Page 0 retains indices 0–7 and page 1 indices 8–15; the source pixels and
livery identifiers are unchanged. VehicleArt crops each cell before building mip levels. A sedan
door carries a 66 cm sign and the solid cargo panel carries a fitted print
centred between the cab door and rear pillar below the roof. Passenger
vans use the lower door panel to leave the side glass clear.
The optional `sideGraphic` field gives longitudinal centre, height and
width in metres. The side coordinates travel with the original panel
vertices and reverse on the opposite side to keep lettering legible.

Each `VehicleArt.Livery` selects a fixed paint color and an atlas cell.
Police cars use black decks and fenders, a white cabin, a 42 cm door
graphic and a fixed red roof beacon. The body index at `cabinStart`
separates the two finishes on the welded skin. Both retain their paint
when a door or the hood opens.
Pass `livery: .taxi` to `mount` for a yellow cab. A later repaint only
affects unmarked cars. The studio renderer accepts `--fleet` to show all
sixteen assignments on a selection of bodies. It writes the model, color,
wheel and cell index to `finishes.json`.

### Road wear

`VehicleArt.Wear` selects clean, dusty, worn or rusty paint. Each group
of eight ambient styles has five private and three service cars. One
private and one service car have rust on the wheel arches and lower edges. The session seed selects the company, paint
and wheels. Police, taxi, hotel and airport shuttle liveries stay clean.
The two mission cars are unmarked, one dusty and one worn. Pass `--wear`
to the lineup renderer for a four-way comparison on the same van.

The material takes its grain from the existing 256 px runtime tile
[Concrete Wall 006](FACADES.md), sampled in panel metres. The wheel
centres, tire size and sill height govern spray and corrosion. A worn
body has weaker highlights and reflections, with additional attenuation
under grit. Signs fade and chip with age under the road film. New signs
retain their original ink. Road wear and signs share the paint pass. The police variant draws the
white cabin separately and adds the beacon above the roof crown.

### Bus destination boards

The two low-poly coach models use four fitted destination sign faces (eight
triangles shared by both body LODs). Native display text is cached per real
service label and next-stop street. All three original circuits and all
20 scheduled stop references are unchanged; old generic baked amber digits
are removed. The native review inspects the actual six coaches, both near/far
LODs and opening doors. Passenger boarding is a separate opt-in experiment.
