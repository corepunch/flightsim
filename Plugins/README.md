# Plugins

Game plugins are linked statically. A game in `Games/` lists the
features it needs; shared engine code owns the interfaces, not the optional
implementations.
[ENGINE-PLAN.md](../ENGINE-PLAN.md) describes where this is going.

```
Plugins/<Name>/
  package.json   { "name": "flight", "depends": ["…"], "tickRate": 30 }
  <Name>.h       the package's public contract
  <Name>.m       <Name>Register(EngineRegistry *): what the package adds
  Game/          server-side code: compiled with the game modules' Foundation-only
                 flags, so it cannot reach rendering
  Shaders/       optional shaders, bundled under Plugins/<Name>/Shaders
  Client/ Render/ UI/
                 engine-side code: compiled with the engine's flags
```

A game names packages in `game.json`, and inherits its base's:

```json
{ "title": "Crosswind 1944", "base": "KestrelFrontier", "packages": ["terrain"] }
```

`Tools/packages.py` resolves the list. It walks each game's `base` chain,
adds every package's `depends`, and rejects a missing package or a cycle.
It then writes `EngineRegisterPackages`. That function calls each package's
`<Name>Register`, dependencies first, then each game module's `<Game>Register`.
On Mac, iOS and tvOS the executable and bundle use the same selected game
and its base chain. Use `make run-<Game>` for another Mac game; it is not
silently included in the default Kestrel Frontier app.

| Plugin | Depends on | Used by |
|---|---|---|
| flight | | Kestrel Frontier and games built on it |
| space | flight | Kestrel Frontier and derived packs; owns star sky, dust and capital/pickup rendering |
| mission | | Kestrel Frontier and derived packs |
| campaign | mission | Kestrel Frontier and derived packs |
| terrain | | Crosswind 1944; owns procedural and surveyed landscapes and tree shaders |
| bsp | | Signal Breach; owns Quake II/III rendering and Quake III brush collision |

[Buildings](Buildings/README.md) is a native library for flight scenery, Harbor
District and the standalone viewer. It has its own build integration.

[Arcline](../Games/Racing) is a standalone product. It already keeps the road,
track rules and city scenery out of all flight binaries. If another game ever
uses that track generator, extract the reusable part behind `WorldRenderer`.

Run `python3 Tools/test_package_selection.py` on macOS to check per-game link
inputs, registration and shader copying without building an app.

### World loaders

A package manifest controls what links. At runtime, the built-in
`BSPRegister` registers `corepunch.bsp` with `WorldLoaderRegistry`. Signal
Breach specifies that ID in `game.json` and requests `WorldLoaderV1` during
local-mode initialization. A missing provider or interface mismatch makes
the level unavailable; it does not select a fallback provider. The loader
reads the map once and returns a world asset. Games consume its separate
collision and renderer interfaces, supply their own materials, and do
not depend on the BSP classes or on-disk flags. See
[`World.h`](../Sources/World/World.h) for the contract. The headless core
suite checks both a substitute provider and the built-in loader.

Keep this interface statically linked. A future editor extension can use
the same contract without making game releases depend on external code.
