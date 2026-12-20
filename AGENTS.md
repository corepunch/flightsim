# FlightSim

## Match the work to the request

Use [ARCHITECTURE.md](ARCHITECTURE.md) to locate the owner and game guide when needed.
Update the affected architecture entry only when a feature, contract, location or check changes.

- **Docs, comments and values** — Check the diff and any value constraint. Skip builds and tests.
- **Routine art** — Aim for under 60 seconds. Check shared users, dimensions and packing. Update affected files and run the focused asset validator once. Reuse selected artwork.
- **Logic** — Fix the shared rule. Verify the reported case and a second case with the same inputs. Never key a workaround to an individual asset, name, ID, address or coordinate. Use source data and leave unknown facts unknown.
- **Previews** — Only launch, render or inspect previews when requested. A preview request includes building the necessary tool. Use existing tools, fixed views and one pass over the requested examples. Reuse unchanged views.

## Checks and builds

Run the smallest set of checks covering the change once. Compile required tests
and tools as needed. Use a game's own checks for local work, including
[Harbor District](games/harbor-district/AGENTS.md). Run `./tools/run-unit-checks.sh`
for shared engine and flight logic. Run both only for changes crossing both boundaries.
Keep the default suite headless, offline and within five seconds including compilation.

Use [Make targets](ARCHITECTURE.md#compile-or-package) for the selected game.
Prefer `make ios-simulator` for app, input and platform changes. Skip unrelated
packaging. See [publishing](PUBLISHING.md) for releases.

## Implementation

- Use kebab-case for engine and game directories. Keep one module and public header per `sources/` folder. Mark sections with `// MARK: - Name`. Explain nonobvious decisions in comments.
- Keep gameplay and data in [games](games/README.md), reusable play systems in [plugins](plugins/README.md) registered in `game.json`, and shared contracts in `sources/shared`. Foundation-only game modules use `GameImport`. The client draws through `Refresh` without SceneKit.
- Use [cvars and commands](CONSOLE.md) for configuration. Parse JSON once into typed values with `Shared.h` readers. Define defaults once and collect validation errors.
- Use `Common.h` helpers for 2D math and `simd` for 3D. Group related state in structs. Give each subsystem a class that owns its state.
- Use `L10n` and locale catalogues. Match English keys, formats and array lengths. Keep platform declarations and permission prompts synchronized. Remove unused keys. Send localization tokens over the wire.

## Screens

Use [screen trees](ARCHITECTURE.md#screens) in `UI/screens/`. Scenes bind model
values, route actions and place custom content inside View frames. The solver
owns layout and the skin owns appearance. Keep commands in the toolbar with
a filled primary action. Extend the shared language, both renderers and tests
together. Keep the HUD clear of Input's `GCVirtualController`.

Build testable view models from facts in `ScreenModels.m`. For shops follow the
Kestrel Frontier Hangar. Use stable IDs for [art](tools/SHOP-ART.md) and purchases.
The shelf owns gestures and scrolling. The shop owns eligibility and checkout.

## Art and geometry

- Check references in game data, tools, packaging and shared users before removing obsolete assets. Remove the last unused copy when replacing art.
- Size textures to UV coverage, repeat direction and gameplay distance. Use the smallest suitable power of two. Check loader resizing and packaged dimensions when packaging.
- Start with one representative mesh. Check placement, normals, redundant faces and triangle counts at each affected LOD.
- Ship attachments in `Data/Ships/` use metres, nose along −Z, +Y up, +X right. Convert OBJ points to `(-x,y,-z)`. Place attachments on the mesh and use `tools/validate_ships.py`.

## Commits

Inspect the scoped diff and run `git diff --check -- <paths>`. Commit only
your changes. Use one logical change per commit, an imperative sentence-case
subject without a prefix and a body explaining what changed and why.
