# City

Add `"city"` to a game's `packages`. [City.mk](City.mk) supplies the
Objective-C survey and rendering code. [Buildings](../buildings)
supplies the building meshes and textures. Both plugins link without startup hooks.

## Runtime

1. Open a survey with [HCityOpen](native/CityNative.h). Pass the compiled
   map directory, game data search paths and layout data. [LCCityMap](src/CityMap.m)
   owns the terrain, collisions, building plans, rail, traffic and window damage.
2. Call [HCityPresentationCreate](native/CityPresentation.m) with the survey,
   scene, local parent, WorldScene and garage gates in survey order.
   It loads the map images and rail coach, then installs
   [LCCityScenery](render/CityMapRenderer.m) as the world renderer.
3. Call `updateCamera:viewport:time:vehicles:` each frame with the camera,
   viewport, simulation time and vehicle floor pans. The renderer streams cells
   and updates signals, garages, rail and glass.

[HRenderer](../../games/harbor-district/cgame/HRenderer.m)
presents actors and controls the camera. Harbor supplies the
map selection, garage rules, clock, missions and HUD.

## Tools and checks

[prepare_cities.py](tools/prepare_cities.py) takes a game directory and
compiles its `maps/*.json` plans into `data/maps/<plan>`. The
[district compiler](tools/city/district.py) reads the game title and fleet
from that directory. [prepare_sky.py](tools/prepare_sky.py) takes the same
argument. The [Harbor city guide](../../games/harbor-district/CITY_GUIDE.md)
covers the plan format and the small offline examples.

[Prop packers](tools/props/STREET_PROPS.md) read [Scener sources](tools/scener).
[Texture tools](tools/textures) prepare building sheets, signs, street surfaces
and station finishes. The authored plan, vehicle models and game art stay in
Harbor. Shared building art stays in Buildings.

Run `games/harbor-district/tests/check.sh assets survey` from the repository
root to check textures, existing map images and preparation caching.
[Checks.mk](../../games/harbor-district/tests/Checks.mk) also selects the
survey sources for simulation and quest tools. [City reviews](tests) use
Harbor as their host. See [review commands](../../games/harbor-district/ARCHITECTURE.md#checks-and-previews).

### Industrial compound perimeter storage

`urbanDesign.industrialPerimeterStorage` enables a second, local placement
pass over authored `industrialYards` only. It never relocates the primary
storage, loading stands or fences. Each new complete material/waste/spares
group uses the existing Scener-derived prop catalog; rear cargo units occupy
only validated spare edge space with a clear 2.2m working gap at their actual
mesh doors, without blocking the existing cargo door working zones. The old yard turning reservation and private
driveway both gain 2.35m of clearance, and every new hull avoids paint, all
previous hulls, surveyed roads/footways, protected geometry and unsuitable
ground gradients. A group that cannot fit is skipped as a unit, not forced
into a loading aisle. The tank and silo compounds retain their clear service
aprons. No driving route, parked service vehicle, texture or mesh is added.

For matched native art review, run

`bash games/harbor-district/tools/capture-yard-perimeters.sh MAP OUTPUT`

on the old and new cooked maps. The three fixed ground-height cameras are
inside the clear working aprons; fixture positions and road/footway clearance
are tested independently of the images.

### Public industrial work visits

`urbanDesign.industrialWorkVisits` uses each validated industrial yard gate
to find a real ordinary node on the existing public sidewalk around its
driveway. Preserve the final graph topology, prior place IDs, crossing
controls, mission patrol reservations and every existing verified dwell
anchor. The full 6.4m vehicle approach plus 2.35m extra clearance on each side
and the pedestrian body must be free, as must the pavement, parked bodies
and static collision shapes. A reachable typed local origin must pass the
usual native route-cost and expansion bounds. Unsupported sites defer
rather than invent a private work path or an address.

Each accepted visit appends only a normal `work` place. It has **zero dwell**:
a real pedestrian can complete a local work/errand arrival on public
pavement, but will not idle in the passing strip or cross the private truck
apron to enter an imaginary workplace. `layout.json` records the actual
cooked node and point under the yard's `workVisit` QA entry. This is not a
second destination table or a new resident spawn.

The native pedestrian tests verify actual ordinary chooser selection,
collision-free movement and zero stationary dwell. For a separate, honest
ambient population review at configured work hours, run

`bash games/harbor-district/tools/capture-industrial-work.sh MAP OUTPUT`

on the current cooked map. Optionally add its layout path as the third
argument while observing the preceding cooked map; packed node IDs are
unchanged. The natural review relocates only the QA observer across the
street and counts real work targeting and completed arrivals on every
simulation tick. Zero visits are reported as zero, not replaced with
staged actors.
