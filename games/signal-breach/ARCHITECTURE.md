# Signal Breach architecture

[SignalBreachRegister](game/SignalBreachRegister.m) registers
[BreachTacticsMode](cgame/BreachTacticsMode.m) as the sole local mode.
[LocalHost](../../sources/app/Host.m) sends pointer events to its overlay
and advances presentation through `step:controls:actions:`.
See the [game guide](README.md) for squad controls and depot authoring.

The iOS app icon comes from the [AppIcon asset set](art/assets.xcassets/AppIcon.appiconset).
`make ios-simulator GAME=signal-breach` compiles it into the app's asset catalog
and emits the iPhone icon PNG.

## Marine studies

[`model()`](art/marines/marines.py) creates standalone suit studies with
the [robot USDZ exporter](tools/enemy_mesh.py). Each suit has one 256 × 256
diffuse atlas and 15 rigid joints. [`review()`](art/marines/review.py) imports
the exports into Blender for matching front, overhead and wireframe views.
[BreachActorArt](cgame/BreachActors.m) loads the [six squad suits](models/TACTICS-SOLDIER.md) and shares the motion library across the squad.
The engine's [SkeletalCloneRig](../../sources/skeletal/Skeletal.m) binds each
soldier's and robot's meshes to its own cloned joints. `BreachActor` chooses
the marine pose and sends its clip ID and elapsed seconds to `SkeletalPlayer`
for sampling and blending. [BreachPoseAdvance](cgame/BreachActors.h) holds
the last hit sample for the fade to ready. Movement and firing can interrupt
the reaction without resuming it later. Spider legs, insect wings and rolling shells use
procedural poses driven by local movement.
Run `make -f tools/UnitChecks.mk check-breach-models` to validate the
[robot skeletons and atlases](tools/check-character-models.m) and
[squad armor, motion clips and independent playback](tools/check-tactics-soldier.m).

## Cold Return

[build.sh](../../build.sh) reads `iosOrientations` from [game.json](game.json).
The [iOS controller](../../sources/app/mainIOS.m) reads the resulting bundle
mask in `supportedInterfaceOrientations`. Signal Breach uses portrait.

The [device targets](tools/ios-install.mk) mark the private iPhone build.
[install_cold_return.py](tools/install_cold_return.py) updates the existing
developer app and verifies its private data after installation. With
`make ios GAME=signal-breach`, it reads the installed build number, builds
the next version and signs it with a matching development profile. Use
`TEAM` or `PROFILE` to narrow the selection. For a prebuilt bundle, pass
`--app`, the exact iPhone UDID with `--device` and the signing team with
`--team` to the installer.
[stage()](tools/andromeda_wip.py) expands the [deck plan](tools/cold-return.json),
runs [compile_grid()](tools/cold_return_tactics.py) and [bake()](tools/cold_return_radiosity.py)
and publishes the material manifest last. Private files stay outside the bundle.

[BreachDepotStudyRequested](cgame/BreachDepot.m) selects this deck for
the marked device build, for a simulator with `--breach-study`, or for macOS
with `--breach-study <directory>`. The simulator uses Application Support
and the iPhone uses Library for the Andromeda-v1 directory.
`initWithColdReturnMap:storage:` loads the deck and grid together. Invalid
data leaves the board unavailable. Both decks use the same tactical rules.
[Cold Return](tools/cold_return.py) aims angled downlights across each bay and
uses the Andromeda emission maps for guide lights, gates and the lift.
The [baker](tools/cold_return_radiosity.py) stores linear light in the atlas
and records its range in the map. Drums cast cylindrical shadows and use
one chart per side followed by the top and bottom caps in
[mesh order](cgame/BreachDepotMesh.m). Older single-sample drums still load.
[BreachBakedSurfaceShader](cgame/BreachEffectLight.m)
restores that range before adding the current shot pulse.
[BreachDepot](cgame/BreachDepot.m) lights units separately.
[BreachActorShadow](cgame/BreachActorShadow.m) shares the animated bones
and projects each mesh straight down onto the current deck with a planar
matrix. Selection markers stay out of the projection.

Run `python3 -B -m unittest discover -s games/signal-breach/tests` for the
headless deck, lighting, staging and installer checks.

### Check the baked lightmap

Run `python3 -B games/signal-breach/tools/cold_return_readability.py --verify`
after staging. Append a different stage directory to inspect another bake.
Use `--verify --json` for every measured surface, including those that pass.
Without `--verify`, the tool reports dark floor coverage in linear atlas bytes.

The [reader](tools/cold_return_readability.py) decodes the atlas range and
checks exposed tops of boxes, fitted panels and deck trim, plus floor area by
bay. It skips lamps and approximates top-down coverage from boxes and drums.
Each result covers at least 2 m² and four samples. Art and deck indices refer
to the staged JSON. Positions are in metres. P10 and P90 are area-weighted
percentiles of linear light before textures, shot flashes and display effects.

- **White clipping** means all three channels hit 255 on at least 10% of the area.
- **Overlit** means at least 60% of the area receives 2× unit light or more.
- **Flat** means P10 is at least 0.9 and P90 is within 20% of P10.

Exit codes are 0 for a clean report, 1 for review findings and 2 for input
errors. Bright fixtures can intentionally light nearby surfaces this strongly.

## Relay 07 depot service fixtures

The [BSP plugin](../../plugins/bsp) is linked through [game.json](game.json).
`BreachTacticsMode` resolves that manifest’s `providers.world` entry as `WorldLoaderV1`.
[BreachBoardMake](cgame/BreachBoard.m) samples the asset's collision interface
at 1.5 m intervals, anchored to the start in [BreachRoute](game/BreachRoute.m).
Swept movement traces reserve a marine's footprint and respect player clips.
Solid traces at firing height determine which edges block sight. The map
borrows its masks from the mode. Gates and spawn points snap to the nearest
available floor cells. [BreachDepot](cgame/BreachDepot.m) renders the same asset.
The [lighting exporter](tools/export-depot-lighting.m) constructs the original
depot solids and curved patches offline. It shares surface materials and
fixture placement with the runtime.

`-[BreachDepot initWithWorld:]` attaches the
[service bays](cgame/BreachDepotServices.m) beside the bundled BSP geometry
using [wall placements](environment/service-bays.json) in game metres. The
fixtures use the depot's existing lights and have no shadow casters or
collision. `BreachDepotMesh` batches the inset atlas faces, swept conduits
and fittings by material per bay. They are not part of the BSP bake.

`python3 games/signal-breach/tests/test_service_bays.py` checks the mounting
envelopes against the BSP and keeps them outside the movement corridor.

## Tactical orders

[BreachTacticsOverlay](cgame/BreachTacticsMode.m) routes taps to the
[squad controls](cgame/BreachSquadHUD.m) before testing the board. The
[action tree](ui/screens/breach-tactics.json) supplies bottom button states
and labels. The centred left rail uses a [4×4 portrait atlas](environment/portraits/squad.png).
Marines in the same armor get distinct faces. The gold squares under each
portrait track the remaining AP.
[ScreenInput](../../sources/input/Input.h) lets screens opt into pinch,
rotation and deferred mouse clicks. The board uses no virtual controller.
[BreachHoldBegin](game/BreachTacticsGesture.h) checks eligibility on press.
A drag before the hold completes pans the board. A second touch cancels
the order. Camera changes and previews never spend action points.
SceneKit draws facing arcs on the deck as children of each actor. The
selected marine’s gold pointer belongs to the selection ring. The cyan
arrival pointer and the hold dial use the same deck geometry. Direction
markers hide during travel. The camera carries the visible objective label
and the bottom readout keeps progress visible when the goal is offscreen.
[BreachTacticsReachable](game/BreachTactics.m) searches once for all legal
moves. [BreachTacticsBadges](cgame/BreachTacticsBadge.m) draws their action
points in one mesh with a shared atlas. Panning reuses the mesh. Zoom and
orbit update its camera-facing quads.
`BreachRouteFacing` supplies the last walking direction
for previews, the eight-way dial and unsteered moves, including lift travel.
`BreachFacingFromDrag` keeps the highlighted sector stable near boundaries.
On iPhone, selection ticks mark hold readiness and heading changes.
The marine's run clip sets the footstep interval. A heavy impact marks
arrival, a sharp pulse accompanies firing, and a notification signals
lost marine health.

[BreachTacticsInit](game/BreachTactics.m) validates the board and starts
each mission. `BreachTacticsPath` supplies both the route preview and the
cost used by `BreachTacticsMove`. Both sides enable one-AP diagonals in
[GridSearch](../../plugins/grid/game/Grid.m). Both orthogonal paths around
the corner must pass the same edge and occupancy checks as a straight move.
The squad must pass the checkpoints in
order and finish a move on the lift. The corporal must survive.
`BreachTacticsAttack` resolves a confirmed shot after the
[half-second aim](game/BreachTacticsShot.h). The camera stays in tactical view.
Both sides hit automatically within two cells. Each additional cell costs
10 percentage points of accuracy. A miss still spends AP. Cover reduces
damage on a hit. Only committed shots advance the game's random seed.
`BreachTacticsResolveTurn` returns the ordered robot paths and shots for playback,
including zero-damage misses. [BreachTacticsMode](cgame/BreachTacticsMode.m)
flies a tracer from the muzzle or robot body, then applies the visible HP
change and reaction on arrival. Misses follow a ray to the nearest scenery
contact. [BreachImpact](cgame/BreachImpact.m) sprays sparks along the contact
normal and adds flame, smoke and debris on robot destruction.

For a fixed macOS review, pass `--render-play width height first count`,
`--breach-study <staged-directory>` and `--breach-volley <seed>` to the
executable. Start the corporal in range of a robot in the review deck.
The offline renderer repeats legal shots until no target or AP remains.

Run `make -f tools/UnitChecks.mk check-breach-tactics` for the
[rules and gesture checks](tests/BreachTacticsTests.c).
The [core world check](../../tools/UnitChecks.m) also tests the squad's
opening moves and route connectivity against the shipped depot.
