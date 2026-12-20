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
