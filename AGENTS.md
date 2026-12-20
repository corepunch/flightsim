# FlightSim

## Match the work to the request

Choose checks by what changed. Reuse passing results and existing tools. Keep routine output quiet.

- **Docs, comments or values** — Check the diff and relevant constraints only.
- **Routine art** — Aim for under 60 seconds. Reuse selected artwork. Check shared users, dimensions and packing. Run the focused asset validator once.
- **Logic** — Fix the shared rule. Cover the failure and another case with the same inputs. Never hard-code exceptions. Use source data and leave unknown facts unknown.
- **Game code** — Run the affected game's checks. See [Harbor District](games/harbor-district/AGENTS.md) for its groups.
- **Shared engine or flight logic** — Run `./tools/run-unit-checks.sh` once. Keep it headless, offline and within five seconds. Run both suites only for changes crossing both boundaries.
- **Build or install** — Use the selected game's [Make target](ARCHITECTURE.md#compile-or-package) for the requested destination. A device install needs no simulator build. Default to `make ios-simulator` for platform changes. See [publishing](PUBLISHING.md) for releases.
- **Visual review** — Only launch, render or capture when explicitly requested. Use existing tools, fixed views and one pass over the requested examples.

Find owners in [ARCHITECTURE.md](ARCHITECTURE.md) as needed. Update only entries whose feature, contract, location or check changed.

## Implementation

- Use kebab-case directories, one module and public header per `sources/` folder and `// MARK: - Name` sections.
- Keep gameplay in [games](games/README.md), reusable systems in [plugins](plugins/README.md) registered in `game.json`, and contracts in `sources/shared`. Foundation-only game modules use `GameImport`. The client draws through `Refresh` without SceneKit.
- Use [cvars and commands](CONSOLE.md). Parse JSON once with typed `Shared.h` readers. Define defaults once and collect validation errors. Use `Common.h` for 2D and `simd` for 3D. Group related state and give each subsystem an owner.
- Use `L10n` and send localization tokens over the wire. Match English keys, formats and array lengths. Sync platform declarations and permission prompts. Remove unused keys.
- Use [screen trees](ARCHITECTURE.md#screens) and testable models in `ScreenModels.m`. Scenes bind actions and content to View frames. The solver owns layout and the skin owns appearance. Keep commands in the toolbar with a filled primary action. Extend both renderers and tests together. Keep the HUD clear of virtual controls. Follow the Hangar for [shops](tools/SHOP-ART.md) with stable IDs, shelf gestures and shop-owned checkout.
- Check shared references before removing unused art. Size power-of-two textures for UV coverage, repeats and viewing distance. Verify loader resizing and packaged sizes when building. Check one representative mesh for placement, normals, redundant faces and triangle counts per LOD. Convert OBJ ship attachments to `(-x,y,-z)` in metres and run `tools/validate_ships.py`.

## Commits

Inspect one scoped diff and run `git diff --check -- <paths>`. Commit only your work. Use an imperative sentence-case subject without a prefix and a body explaining what changed and why. Keep each commit to one logical change.
