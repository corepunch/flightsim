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
argument. It prepares the two independently checksum-pinned CC0 photographs,
`data/coast/sky.jpg` and `sky-overcast.jpg` (2048×512 upper hemispheres),
using separate public-source cache locks/stamps. No original 8K image or
packed generated scene data belongs in Git. The [Harbor city guide](../../games/harbor-district/CITY_GUIDE.md)
covers the plan format and the small offline examples.

### Visual weather
The native presentation overlays weather on the existing day/night cycle.
Simulation elapsed (not wall clock, RNG, camera or world recreation) selects
clear → overcast → coastal haze → clear across a 720-second smooth cycle.
Weather returns exact clear at elapsed zero and cycle wrap; the old light
palette remains exact whenever weather is clear. Overcast softens the direct sun and its shadows while retaining
ambient fill and photographic sky structure; haze narrows only the distant
view and matches the installed photograph's horizon. No traffic, physics,
quest, AI or clock changes. Street/window light timing stays unchanged.

For matched native QA, set `HARBOR_FIXED_HOUR=12` with
`HARBOR_FIXED_WEATHER=clear`, `overcast`, or `haze`. A valid fixed hour without
an explicit weather mode preserves the old clear day/night QA. To exercise
the weather cycle with a fixed sun, use `HARBOR_FIXED_WEATHER=cycle`.
The [WeatherPolicyTests.c](tests/WeatherPolicyTests.c) portable test is the
same policy header used by SceneKit. `WeatherReview` tests actual photos,
asynchronous blends and real matched downtown/residential/bridge/tunnel
captures on macOS.

[Prop packers](tools/props/STREET_PROPS.md) read [Scener sources](tools/scener).
[Texture tools](tools/textures) prepare building sheets, signs, street surfaces
and station finishes. The authored plan, vehicle models and game art stay in
Harbor. Shared building art stays in Buildings.

Run `games/harbor-district/tests/check.sh assets survey` from the repository
root to check textures, existing map images and preparation caching.
[Checks.mk](../../games/harbor-district/tests/Checks.mk) also selects the
survey sources for simulation and quest tools. [City reviews](tests) use
Harbor as their host. See [review commands](../../games/harbor-district/ARCHITECTURE.md#checks-and-previews).
