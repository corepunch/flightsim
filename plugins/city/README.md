# City

Add `"city"` to a Swift game's `packages`. [City.mk](City.mk) supplies the
survey and rendering sources to the game's Swift module. [Buildings](../buildings)
supplies the building meshes and textures. Both are static libraries in the
[package manifest](package.json) and have no startup hooks.

## Runtime

1. Call [CityResources.select](src/CityMap.swift) with the compiled map
   directory, game data search paths and surveyed garages before loading
   resources. The map and material caches use one survey for the process.
   [CityMap.packaged](src/CityMap.swift) loads terrain, collisions, building
   plans, rail and traffic routes for both simulation and rendering.
2. Use [CityRenderer.validateResources](render/CityRenderer.swift) to check
   the map images and any rail coach before creating the scene. The game's
   bridging header imports [Bridge.h](render/Bridge.h).
3. Pass the engine scene, local parent, WorldScene and garage states to
   [CityRenderer](render/CityRenderer.swift). It installs
   [CityScenery](render/CityScenery.swift) as the world renderer.
   Call `update` with the camera, viewport, simulation time, garages in
   survey order, damaged windows and vehicle floor pans each frame.
   [CityMapRenderer](render/CityMapRenderer.swift) streams cells and updates
   street signals and glass.

[HarborRenderer](../../games/harbor-district/Swift/HarborRenderer.swift)
owns the player, other actors, objectives and camera. Harbor supplies the
map selection, garage rules, clock, missions and HUD.

## Tools and checks

[prepare_cities.py](tools/prepare_cities.py) takes a game directory and
compiles its `Maps/*.json` plans into `Data/Maps/<plan>`. The
[district compiler](tools/city/district.py) reads the game title and fleet
from that directory. [prepare_sky.py](tools/prepare_sky.py) takes the same
argument. The [Harbor city guide](../../games/harbor-district/CITY_GUIDE.md)
covers the plan format and the small offline examples.

[Prop packers](tools/props/STREET_PROPS.md) read [Scener sources](tools/scener).
[Texture tools](tools/textures) prepare building sheets, signs, street surfaces
and station finishes. The authored plan, vehicle models and game art stay in
Harbor. Shared building art stays in Buildings.

Run `games/harbor-district/Tests/check.sh assets survey` from the repository
root to check textures, existing map images and preparation caching.
[Checks.mk](../../games/harbor-district/Tests/Checks.mk) also selects the
survey sources for simulation and quest tools. [City reviews](tests) use
Harbor as their host. See [review commands](../../games/harbor-district/ARCHITECTURE.md#checks-and-previews).
