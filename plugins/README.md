# Plugins

Game plugins are linked statically. A game in `games/` lists the
features it needs; shared engine code owns the interfaces, not the optional
implementations.
[ENGINE-PLAN.md](../ENGINE-PLAN.md) describes where this is going.

```
plugins/<folder>/
  package.json   { "name": "flight", "depends": ["…"], "register": "FlightRegister" }
  <Name>.h       the package's public contract
  <Name>.m       <Name>Register(EngineRegistry *): what the package adds
  game/          server-side code: compiled with the game modules' Foundation-only
                 flags, so it cannot reach rendering
  shaders/       optional shaders, bundled under plugins/<folder>/shaders
  app/ client/ render/ ui/
                 engine-side code: compiled with the engine's flags
  ui/<feature>/  optional screen groups, e.g. campaign/ui/menu/
```

A game names packages in `game.json`, and inherits its base's:

```json
{ "title": "Crosswind 1944", "base": "KestrelFrontier", "packages": ["terrain"] }
```

`tools/packages.py` resolves the list. It walks each game's `base` chain,
adds every package's `depends`, and rejects a missing package or a cycle.
It then writes `EngineRegisterPackages`. That function calls startup hooks in
dependency order, then each game module's `<Game>Register`. Each plugin
declares its function in `register` so folder spelling is independent of
the C symbol. A package
marked `"library": true` contributes link inputs without a registration call.
On Mac, iOS and tvOS the executable and bundle use the same selected game
and its base chain. Use `make run-<folder>` for another Mac game; it is not
silently included in the default Kestrel Frontier app.

| Plugin | Depends on | Used by |
|---|---|---|
| flight | | Ship movement, client prediction, client view and flight server |
| space | flight | Kestrel Frontier and derived packs; owns star sky, dust and capital/pickup rendering |
| mission | | Foundation-only objectives, arrivals, events and mission runner |
| [campaign](campaign/ui) | flight, mission | [Flight screens](../ARCHITECTURE.md#screens), story, progress, shop, Game Center and store |
| terrain | buildings | Crosswind 1944; owns procedural and surveyed landscapes and tree shaders |
| [city](city/README.md) | buildings, sky, mesh | Harbor District uses the survey loader, Metal renderer and map tools |
| [city-authoring](city-authoring/README.md) | city, buildings, sky, mesh | No game links it. The city cooker and scene reviews use its SceneKit scenery. |
| buildings | | City and terrain share the native building library |
| bsp | mesh | Optional Quake II/III rendering and Quake III brush collision; Signal Breach renders its Cold Return battlefield and traces shots |
| capture | — | Arcline selects cameras and records telemetry. The desktop trailer tool supplies raw frames and its audio mix. |
| procedural | — | Tracks and Arcline car finishes share deterministic noise and CPU texture baking. |
| [character-pack](character-pack/README.md) | skeletal, mesh | Harbor District and Driftline opt into checksum-pinned owner-local character packs. Pose and clip math belongs to skeletal; material images are shared only within their pack. |
| [locomotion](locomotion/README.md) | — | Harbor District binds patrol joints and shoe support to the [biped solvers](locomotion/FOOT_PLANTING.md). Signal Breach supplies stances and joint lengths for stepping legs. Skeletal uses stride timing and sole placement. |
| [skeletal](skeletal/README.md) | locomotion | Harbor District, Driftline and Signal Breach share rig binding, clip playback and skin evaluation. |
| sandbox | locomotion | Harbor District and Driftline share on-foot sliding, follow cameras, proximity prompts and waypoint patrols. |
| vehicle-damage | — | Harbor District maps its damage fields, texture atlas and launch forces to the shared panel effects. |
| tracks | mesh, procedural | Arcline supplies stock and career circuit definitions and collision layers. |
| vehicle | — | Arcline and Harbor District provide their own chassis profiles and driving forces. |
| grid | — | Signal Breach uses grid searches for movement, reachable cells and line of sight. |
| mesh | — | Arcline, Harbor District and Signal Breach share triangle assembly. Arcline and Harbor District also share wheel rings. |

The [Makefile](../Makefile) groups implementations under `sources/` by
package and compiles the package folders selected by each game. A package
can declare one application `host` class. The generated `EngineHostClass`
references it directly. Registered local games use `LocalHost`. The resolver
rejects competing hosts.

[City](city/README.md) contributes Objective-C sources through [City.mk](city/City.mk).
[Buildings](buildings/README.md) uses [Buildings.mk](buildings/Buildings.mk)
to build its survey and SceneKit code into a native archive. Terrain adds the flight adapter.
The standalone viewer builds the same library separately.

[Arcline](../games/arcline) is a standalone product. It already keeps the road,
track rules and city scenery out of all flight binaries. If another game ever
uses that track generator, extract the reusable part behind `WorldRenderer`.

Run `python3 tools/test_package_selection.py` on macOS to check per-game link
inputs, registration and shader copying without building an app.

### Runtime providers

A package manifest controls what links. The game manifest's `providers`
map chooses which implementations to use by role. A base supplies a role
only when the child does not select one. Neither the provider ID nor the
role is a class name.

| Role | Provider ID | Version 1 interface | Selected by |
|---|---|---|---|
| `world` | `corepunch.bsp` | `WorldLoaderV1` | Signal Breach (Cold Return), Driftline |
| `space` | `corepunch.space` | `FlightSpaceV1` | Kestrel Frontier, inherited by Crosswind and used by Driftline windows and flight |
| `terrain` | `corepunch.terrain` | `FlightTerrainV1` | Crosswind |

Register the provider during package startup in
[`EngineRegistry`](../sources/shared/EngineRegistry.m). A lookup requires
the stable ID, Objective-C protocol and exact interface version.
Nonconforming providers and duplicate registrations are rejected. Keep
interfaces narrow: the world loader returns a world asset that exposes
collision and rendering separately, and the game supplies materials.
Signal Breach selects the world provider from its manifest. Its Q3 world is bundled
alongside the game-owned tactical grid; the grid, not the renderer, resolves orders. Harbor
District's vehicle art links the shared `mesh` library for wheel rings and
triangle indices; the library needs no registration hook. An absent optional
role needs no built-in substitute; consumers log a selected but unavailable
provider. The headless suite tests the registry,
the base-chain selection and the BSP loader with a substitute and a real map.

Use a static dependency when callers can use a library or subsystem directly.
Reserve a versioned provider for a role where the game selects an implementation
at runtime. Both paths use static linking.
