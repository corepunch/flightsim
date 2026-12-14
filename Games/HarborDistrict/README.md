# Harbor District

A local-only prototype running in the FlightSim host, in its own mode and
bundle. It does not modify the Kestrel or Arcline game modes or releases.

```sh
make macos GAME=HarborDistrict
open build/HarborDistrict.app
make tvos-device GAME=HarborDistrict
```

**Mac:** Click the game view for mouse-look; Escape releases the cursor.
WASD moves on foot and drives on the road. Press Space to jump while standing
or moving. Return interacts and boards/exits. T opens photo mode, where
Space takes the picture. The arrows do not rotate the
camera. In the trainer, W/S pitch, A/D turn, and ↑/↓ operate throttle/brake.
**Gamepad:** left stick moves/steers/pitches, right stick looks, A interacts,
RT/LT accelerate/brake, Y opens photo mode and X takes a picture. You must
land and stop before stepping out of the aircraft.

Take Sweeney Street north and stop at the beach boulevard.
Press Return (A on a controller) to leave the car. White circles on the
coastal map mark six beaches and a white square marks your parked car.
Walk into the sea to swim, release movement to float, and head back to
shallow water to walk again. On dry sand, Return or A lets you sit or
stand. Moving also gets you up. See [coastal art sources](STREETS.md#coast).

Follow the north boulevard east to Headland Bridge. The route crosses
the island between two picnic stops and returns to the quay over Breakwater
Bridge. Turn east on the island for Estuary Bridge and the mainland highway. See the [road workflow](STREETS.md) and
[waterfront comparison maps](Tools/WATERFRONT-MAPS.md).

At the north beach the short pier west of the center street serves a
motorboat. The longer pier to the east serves an 88 m passenger ship.
Cyan marks on the coastal map show vessels. Approach from a pier or
swim alongside and press Return (A) to take the helm. W/S or RT/LT
control forward and reverse, A/D or the left stick steer. Release the
throttle to slow down. Press Return (A) once stopped to step onto a
nearby pier or swim. Speeds at sea are displayed in knots.

Walk through the open doorways of the 30 terrace and apartment buildings
to explore their furnished ground floors. The green dollar marker identifies
Harbor Bank beside the Mariner cinema. Approach on foot to see the two
thieves enter, collect the cash and flee. The scene runs independently of
missions and resets after the thieves have left and you move away.
See [ship paint and street art](STREETS.md#ship-paint-and-street-art).

Play the opening beats of *Give Me Liberty* and *Luigi’s Girls* in an original
district with simple pedestrian and traffic routes. The trainer is at the
airstrip along the western map edge. The simulator owns a single persistent
city in memory; entering or exiting a vehicle changes the controlled actor,
not the scene or mission state. The airframe taxis and lands in the city
model, then delegates airborne motion to the shared FlightSim `ShipMove`
through `Swift/FlightBridge.h`. The two missions remain JSON events separate
from rendering. No GTA III assets or script payloads are bundled.

[Write a custom quest in JavaScript](QUESTS.md) and try it on Mac without
rebuilding the game. The runtime reads the validated JSON output, not scripts.

```sh
Games/HarborDistrict/Tests/check.sh
```

Includes an input-driven mission/vehicle roundtrip and an independent aircraft
circuit over the city. tvOS compilation is not a physical Apple TV performance
test; installing the unique prototype bundle needs a matching development
profile. The build targets do not submit anything to Apple.

[Architecture review and re3 comparison](ARCHITECTURE.md) covers pedestrian
states, motion sets, city placement, renderer ownership and priorities.

## Art rules

- **No visible untextured polygons.** Every visible surface gets a texture,
  including boxes, cylinders, roof returns, recess walls, trim, soffits and
  distant models. Use tint, roughness and emission in addition to a textured
  material, not as a substitute. Invisible collision geometry is exempt.
  Geometry-first cars have an explicit exception: use solid paint, lens,
  glass and trim materials with baked vertex AO; texture only the wheels
  and upholstery. This exception does not apply to buildings.
- **Use scripts to build and convert assets.** Harbor's model pipeline
  must not require Blender or ship editable DCC assets. Keep source
  photos, reference models, and authoring scripts outside runtime data.
- **Build street props and furniture as [Scener prefabs](Tools/STREET_PROPS.md).**
  Keep metric UVs for the entire model, including decorative lettering.
  Map shared full-colour materials at 160 texels per metre. Repeat grain along
  boards. Pack printed graphics once across both levels of detail. Reserve
  vertex colour for grayscale visibility so copies can shade independently.
- **Use real fonts for text printed on models.** For book titles, labels
  and other surface lettering, rasterize the type at its final size inside
  the existing UVs. Preserve the font's proportions and spacing. Never
  enlarge a tiny bitmap alphabet to fill a panel. Follow the
  [printed texture workflow](Tools/STREET_PROPS.md#printed-text-on-models)
  and check the baked text in the game camera.
- **Use verified CC0 photographic textures for environments.** No generated art, painted
  swatches, procedural bricks, fake window atlases, or texture generators
  in code, including for alley walls, generic buildings and distant LODs.
  Exceptions cover the approved 32-room projection sheet and the procedural
  finishes on the [street and furniture kit](Tools/STREET_PROPS.md).
  Missing photos are asset errors, not an invitation to draw a replacement.
  Record source, author and license in [FACADES.md](FACADES.md) or
  [STREETS.md](STREETS.md). Offline cropping, rectification, grading, UV
  wrapping and packing photos are fine. Shading, vertex AO and alpha masks
  are separate from surface color. Raised letters use geometry. The six
  [waterfront sign graphics](Art/Waterfront/README.md) use the requested
  original artwork on separate boards. Character faces and
  garments use the authored character atlases described in
  [the character art workflow](Art/CharacterPortraits/README.md).
- **Keep buildings simple for now.** Build only forms the current photo
  façade and material workflow already handles: straightforward footprints,
  roof silhouettes and repeatable bays. Do not add bespoke vestibules or
  complex compound forms in this pass. Revisit them when there is a proven
  texture workflow for all surfaces, not just the façade facing the road.
- **Verify multi-view textures from an angle.** Match side and top landmarks
  in model space before baking, including the roof corners and windshield
  and rear-window edges. Compare three-quarter views at both distance
  tiers; individually plausible flat views are not an acceptance test.

[Character sources and the script-only cooker](CHARACTERS.md) document the player and pedestrian cast.

## City geometry

[Building Harbor District](CITY_GUIDE.md) collects the design decisions,
an example storefront, visual troubleshooting and checks for changes.

[The façade workflow](FACADE_WORKFLOW.md) explains how Mercer was built and
how to make the next building without repeating its photograph.

[Mercer streets](STREETS.md) documents the first detailed block, its data
model, and what the original GTA III road meshes actually do.

[The district](Data/district.json) places 59 buildings from
[46 reusable definitions](Data/buildings.json) across 14 street blocks
and six building types. Terraces, apartment courts, the theatre plaza,
the clinic, and freight yards have their own frontage and roof rhythm.
Frontages follow the roads. The renderer, map and collision system share
one resolved layout. Two adjacent 750 m navigation cells connect the
waterfront to the through roads.

[One plan](Swift/BuildingPlan.swift) supplies the roof and elevations of
each building. Measured and regularly spaced windows share a single opening
builder, room batch and reflective glass material. Both tiers retain the
recesses, rooms and ambient occlusion. The close tier adds frame relief,
sill returns and selected decorative doors. The switch uses a 38 m entry
and 46 m exit threshold. All new rooms are visual. The existing playable
ground floors keep their entrances and collision. See [materials and room
projection](FACADES.md#one-building-plan).

Mercer Deli and East Port Freight also have [photo-led façades](FACADES.md),
with a walk-in vestibule and a modeled fire escape at street level.

The city checks enforce deterministic output, named business anchors, a
fixed lot budget, and open streets, pedestrian loops, and alleys. The
mission and flight regressions run against the same authored layout.

[Aftershock on Spawn](https://www.spawn.co/@mattshumer/aftershock) was the
visual reference for distinctive landmarks and layered street façades, not a
source of code or assets. Its creator [describes a remix workflow using
`maps.md`](https://x.com/mattshumer_/status/2131556589286924576), but the
public project page does not include that guide, and anonymous access to the
project's published Git URL requires authentication. Harbor does not implement building destruction.
The renderer is validated on Mac; these distances are not yet a physical
Apple TV frame-time budget.

[Vehicle asset pipeline](VEHICLES.md) documents the geometry-first sedan, paint variants, and LOD checks.
