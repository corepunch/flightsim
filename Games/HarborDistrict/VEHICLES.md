# Harbor vehicle art

Parked cars and moving traffic use one shared sedan. Each car draws
a paint and a wheel face from its ID and style using the process seed.
It keeps both through streaming, entering the car and LOD changes. Require both cooked LODs, the material strip
and the reflection probe; do not silently substitute another model. The wheel
pivots also determine wheelbase and steering. Shadowing comes from the actual
vehicle geometry under the scene light, not projected tire or underbody blobs.
No Gran Turismo or Grand Theft Auto assets are used.

## Geometry-first workflow (current)

Start from dimensions and reference photos, not four full-vehicle texture
projections. Model the silhouette, arch openings, roof crown, roof pillars,
and a continuous skin from nose to trunk. Reuse shared model-space edges at
the roof and glass. Pane borders are part of the cabin structure; each actual
window is an independent inset, translucent surface. The cabin behind it
contains modeled seats, headrests, dashboard, wheel, floor and door cards.

The roof starts and ends on the glass rails. A fixed C-pillar bridges
the rear door and backlight on the sedan. The `rear_pillar` dimension
defaults to 22 cm. The last side window ends nearly upright, with
at most 45 mm of additional run at its foot. The fixed quarter glass
on short coupes retains at least 60% of the upper opening. Each arch cuts through the same
curved flank as the doors. The lip follows the wheel centre with 45 mm
of radial clearance on a 340 mm tire, scaling with tire size. The cabin
and hood rise independently of the wheel wells. The chrome bumper wraps into the fender with a raised
black insert. The same profile continues along the flanks, interrupted
by wheel openings and door seals. The hood, roof, fenders and other painted
panels have a solid, tintable finish. One mirrored texture supplies the grille,
badge, twin headlights and amber indicators. Both edges of the indicators
stay level with the headlights around the corners. A full-width rear texture contains both
banks of red lenses, reversing lamps, divider and recessed plate. Bake contact AO for each detail
level with its own shell, the tire volumes and an opaque floor.

Aim for about 1,000 triangles for the near shell and cabin, or 800
at distance. Count mirrors, pulls, roof equipment, running boards,
spare and all four rotating wheels separately. The complete near car
target is about 1,500 triangles. Cost grows with the fitted features.
Keep closed cars within 16 visible geometry sections. Sections count
SceneKit elements before any renderer batching or extra passes.

| Traffic sedan | Base | Equipment | Four wheels | Total | Sections |
|---|---:|---:|---:|---:|---:|
| Near | 1,005 | 56 | 520 | 1,581 | 13 |
| Far | 799 | 0 | 160 | 959 | 13 |

Opening the hood adds the engine tray (18 triangles near, 2 far).
The driver door accounts for 54 of the near body triangles. Opening
it splits six material batches. The police finish adds a separate
cabin section and a 30-triangle, two-section roof light.

Both detail levels have a closed exterior. Each bumper has its own
smoothing group so highlights stop at the seam below the lamps.
The blades still batch with other parts of the same material.
The molding ends intersect the actual wheel openings.
The curved sides use surface tangents so
wheel cutouts and trim cannot distort the door highlights. Elsewhere,
face angles weight the contributions to each normal. The cooker records the
exterior index count before adding cabin fittings and trim. The geometry
check verifies opposite edge pairs and connectivity through the floor,
wheel wells, door sills and glass.

Use `art.setOpening(0.8, for: .frontLeft, on: mounted)` to pose a panel.
Only the four doors and hood have hinges. Opening a panel separates its
indices from the shared draw batches without copying the vertex buffers.
Closing the last one restores the original batches. This is a model API.

For daylight the reference is the sunny Los Santos midday object tint and
shadow strength from the local PC edition’s lighting table. SceneKit sums
ambient sources even across light masks, so one sky fill supplies the
street and the vehicle materials apply the warmer object response. The
directional light casts shadows from the geometry. The paint and lamp
materials vary sky exposure with normal direction and height above the
sills. Contact AO baked into the vertices still shades seams and arches.

The road shader estimates how much sky the floor pan blocks at each
fragment from its apparent width and length. It uses the underbody mesh
bounds and the chassis transform including suspension travel. Increased
clearance softens the edges and fades the contact shade out at 1.3 m.
The closest four cars within 42 m contribute, fading at the range limit
or before a nearer car takes their place. Ordinary sun shadows continue
past this limit.

### What to look for

- Make the silhouette, wheelbase, roof arc and body shoulders read in
  clay before splitting anything. Use broad surfaces with smooth shared
  normals; preserve hard normals only at genuine creases and returns.
- Add panel splits only between real panels. At driving distance a door
  gap should read as a fine line. A recessed rubber seal joins each door
  to the body around the full perimeter. The centre pillar splits the
  gap between the two doors. The seals stay fixed when the doors open.
- Keep AO local and subtle near physical contacts. It must not replace
  headlights, reflectors, color variation, or light direction. Inspect
  broad moving highlights at front and rear three-quarter angles and in
  the chase camera, then repeat across the LOD switch.
- [Autodesk’s continuity guide](https://help.autodesk.com/cloudhelp/2026/ENU/Alias-Getting-Started/files/theory-builders/GUID-2FCE06EB-8EF7-4507-92F7-82A73A0DF378.html)
  and [zebra reflection diagnostic](https://help.autodesk.com/cloudhelp/2022/ENU/Alias-Reference/files/Menus/Object-Display-menu/ObjectDisplay-Diagnostic-Shading/GUID-10E80531-E391-4A1F-BF55-946E441204FF.html)
  explain how to catch surface breaks. Ali Ismail’s
  [Modeling Cars in Polygons](https://www.carbodydesign.com/article/59531-modeling-cars-in-polygons/)
  applies the same principle to polygonal mesh flow. These are guidelines,
  not claims about the proprietary San Andreas or GT4 modeling workflow.

### Build and repaint

```sh
python3 Games/HarborDistrict/Tools/cook-panel-sedan.py Games/HarborDistrict/Data/Vehicles
python3 Games/HarborDistrict/Tools/cook-panel-car-atlas.py \
  Games/HarborDistrict/Tools/VehicleSource/PanelMaterials \
  Games/HarborDistrict/Data/Vehicles/harbor-panel-sedan.jpg
python3 Games/HarborDistrict/Tests/check-panel-sedan.py
```

To cook one variant, pass a JSON profile to the cooker.
For example, save the following as `build/long-body.json` and run
`python3 Games/HarborDistrict/Tools/cook-panel-sedan.py build/Vehicles --profile build/long-body.json`.
This creates `build/Vehicles/long-body.json`. The game still loads
`harbor-panel-sedan.json`. Variants share the atlas, probe and mechanical maps.

```json
{"overhang":1.18,"roof_height":1.46,"backlight_run":0.51,"bumper_depth":0.095,"door_gap":0.008}
```

The [layout module](Tools/panel_car/layout.py) resolves the roof, cuts,
axles, sign and pivots once for both meshes. The shell uses separate
sampling for arches and upper panels so lip vertices stop at the shoulder.
The panels module builds the moving surfaces and glass. Trim and interior
add fittings before the mesh module welds and shades each assembly.

All dimensions are metres. See `BodyStyle` in the layout module for defaults and limits on
body width, overhang, roof, glass runs, lighting strips, bumpers, molding
and door gaps. A single `overhang` sets the distance from each axle to
its lamp plane. Each bumper projects by the same depth beyond that plane.
The spare tire on a 4×4 is outside this measurement. The hood and doors share the 9 mm default
gap. The outer fenders and seals stay fixed when the lid swings open.
Paired vertices on either side of a seal share a shading normal. The outer door
corners and glass follow quadratic curves with four segments up close and
two at distance. The default `door_corner_run` is 135 mm. On four-door
bodies the centre seam meets the roof rail in a T. Leave 105 mm of
fixed rocker beneath the door plus its gap. The mirrors attach to the
painted front door shoulder and swing with it. Each near door carries
a six-triangle pull about 50 mm from its latch edge with 30 mm of relief.

The body and interior above the arch crown scale vertically by 0.90
together. The rear apron rises by 93 mm while the main floor stays flat.
The windshield and backlight span 94% of the post spacing and reach
from 7.5% to 94% up the posts before the seals. Their lower edges follow
the deck crown. Three broad facets bow each pane out about 33 mm
along the centre. The roof keeps its own tangent at the header.
The dashboard shares the cowl vertices with the hood.

The rear seat is fitted to the inside plane of the rear window with
32 mm clearance for the headrests.

The 256 × 128 sedan sheet has four-pixel gutters. VehicleArt reads it
without resizing and crops both 248 × 40 strips before mip generation.
The front spans about 0.9 × 0.21 m from the badge to the corner and is
mirrored. The rear spans about 1.6 × 0.20 m once so the plate stays legible.
The 128 × 128 Shared/upholstery.jpg tile keeps a four-pixel gutter around
the seat and door fabric. The dashboard
uses untextured dark trim with vertex AO along the recess and lip.

### Ten-body lineup

[Lineup.json](Tools/VehicleSource/Lineup.json) defines the body measurements,
paint palette and display order. Run the manual macOS reviewer from the
repository root and open `build/HarborLineup/index.html`.

```sh
bash Games/HarborDistrict/Tests/review-vehicles.sh
```

- **Lineup** shows the shipped sedan and ten examples in matching paint,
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

The ten example bodies with wheels span 1,351–1,747 triangles near and
777–1,089 far. Their dimensions apply to the reviewer. Traffic uses
the shipped sedan and its original wheel positions.

Use an entry's `profile` object alone with `--profile` to make a variation.
Lengths, wheelbase and tire radius are in metres. The roof height and glass
runs use the reference chassis before tire lift and wheelbase adjustments.
The two-door option extends the front doors and replaces the rear doors
with fixed quarters. The hood opens on all models except vans. The rear stays fixed.

For a fixed comparison, pass `--catalog` after the output directory.
Both vans have a continuous painted nose from grille to windshield.
The cooker omits the hood, hinge, seam and engine bay. The cab floor
fits between the front wheel wells.
`van_front_door` and `van_rear_door` specify the pillar spacing in
finished metres. Extra wheelbase goes into cargo space. Muelle has
a 1.04 m door and an ivory roof. Bahia has 1.22 m and 1.30 m doors
and ivory window frames. Both axles sit 0.965 m from their respective lamp
planes on Muelle and 0.88 m on Bahia. The outer sidewalls sit 6 cm inboard of the body width.

On the 4×4s
the hood falls toward the grille and the bumper follows the side molding.

| Body | Two side doors | Four side doors |
|---|---|---|
| `sedan` | Coupe | Sedan |
| `fastback` or `hatch` | Sloping back or compact hatch | Keep the glass clear of the rear door |
| `wagon` | Shooting brake | Station wagon |
| `van` | Solid cargo sides and front seats | Glazed passenger cabin |
| `jeep` | Short off-roader | Utility body with roof rails |

`front` selects `standard` from the sedan atlas or `touring`, `sport`, `city`,
`utility` or `trail` from the generated 256 × 256 sheet. Five 248 × 40
strips fit with four-pixel margins. Each covers half the nose up to the
turn signal. The loader crops it before generating mips, like the sedan.
Keep `harbor-fronts.jpg` beside the model JSON. Load a body with
`VehicleArt(model: modelURL, materials: vehicleDirectory)` and point
`vehicleDirectory` at the common atlas, probe and `Shared` folder. This
loader uses the model's axle positions. In-game traffic still requires the
default sedan wheel positions and four doors.

### Shared vehicle maps

Run `python3 -B Games/HarborDistrict/Tools/panel_car_wheels.py` to redraw
the ten 128 × 128 wheel faces under `Data/Vehicles/Shared/Wheels`. Each
face spans the whole 68 cm sedan tire using 124 pixels across the diameter.
A 15 × 16 pixel strip in the corner repeats once per tread segment. Both
detail levels share a single texture with linear mip filtering and one
geometry section per wheel. Near wheels use 13 segments and 130 triangles.
The rubber slopes from 73% to 62% of tire radius and ends at the metal
cover, 34 mm inside the sidewall. The slope samples only dark rubber.
Distant wheels use 10 segments and 40 triangles with a flat face.

The two original ImageGen maps in `Data/Vehicles/Shared` are sampled directly
by all paint variants and both detail levels. Use the same materials on
other car models. Each image spans its surface once, without tiling.

- `engine-bay.jpg` is 256 × 256 across the 1.45 × 1.24 m tray. The ribbed
  cover follows the raised centre and the radiator faces the nose.
- `underbody.jpg` is 128 × 256 across 1.68 × 4.44 m. The muffler is at
  the top of the image. The floor continues around the wheel wells
  without extra exhaust or frame geometry.

### Source photographs

The compact inputs in `Tools/VehicleSource/PanelMaterials` use the following
[CC0](https://creativecommons.org/publicdomain/zero/1.0/) sources.

| Input | Source | Use |
|---|---|---|
| `leather.jpg` | [Fabric Leather 01](https://polyhaven.com/a/fabric_leather_01) by Rob Tuytel | Stitched seat panels and inner doors |

The clear coat samples a world-space cubemap using the reflected view
direction. A Fresnel term increases the contribution at grazing angles,
with less reflection close to the road. Six 64 × 64 faces capture a
soft skyline from Sergej Majboroda’s CC0
[Wide Street 01](https://polyhaven.com/a/wide_street_01). This is a fixed
daylight environment. It does not reflect passing traffic or local landmarks.
Rebuild it with `cook-panel-car-reflection.py wide_street_01.jpg Data/Vehicles/harbor-car-reflection.jpg`
using Poly Haven’s tonemapped 8K JPG.

Use `art.mount(on: root, paint: 0x407786, disc: 3)` to choose a color and wheel design (0–9) and
`art.repaint(mounted, to: 0x8B303A)` to repaint it at runtime.
Repainting changes only the selected vehicle’s paint on both LODs and preserves the fascia, interior, glass and wheel textures.
Paint variants share geometry buffers with a bounded material cache.

### Verification

From the repository root, run `bash Games/HarborDistrict/Tests/check-vehicles.sh`.
Pass built `Data/Vehicles` directories as additional arguments to check exact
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

### Side graphics

`swift Games/HarborDistrict/Tools/cook-vehicle-logos.swift` packs the two
[ImageGen source sheets](Tools/VehicleSource/Logos/Prompts.md) into
`Shared/Logos.png`. Sixteen 256 × 128 cells sit in two columns and eight
rows. VehicleArt crops each cell before building mip levels. A sedan
door carries a 66 cm sign and the solid cargo panel carries a 1.84 m print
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
of eight ambient styles has two rusty private cars, three other private
cars and three service cars. The session seed selects the company, paint
and wheels. Police, taxi, hotel and airport shuttle liveries stay clean.
The two mission cars are unmarked, one dusty and one worn. Pass `--wear`
to the lineup renderer for a four-way comparison on the same van.

The material takes its grain from the existing 256 px runtime tile
[Concrete Wall 006](FACADES.md), sampled in panel metres. The wheel
centres, tire size and sill height govern spray and corrosion. A worn
body has weaker highlights and reflections, with additional attenuation
under grit. The graphic is applied under the road film. Road wear and signs share the paint pass. The police variant draws the
white cabin separately and adds the beacon above the roof crown.
