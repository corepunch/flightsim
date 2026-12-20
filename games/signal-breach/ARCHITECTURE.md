# Signal Breach architecture

[SignalBreachRegister](Game/SignalBreachRegister.m) registers
[BreachTacticsMode](Native/BreachTacticsMode.m) as the sole local mode.
[LocalHost](../../sources/app/Host.m) sends pointer events to its overlay
and advances presentation through `step:controls:actions:`.
See the [game guide](README.md) for squad controls and depot authoring.

The iOS app icon comes from the [AppIcon asset set](Art/Assets.xcassets/AppIcon.appiconset).
`make ios-simulator GAME=signal-breach` compiles it into the app's asset catalog
and emits the iPhone icon PNG.

## Marine studies

[`model()`](Art/marines/marines.py) creates standalone suit studies with
the [robot USDZ exporter](Tools/enemy_mesh.py). Each suit has one 256 × 256
diffuse atlas and 15 rigid joints. [`review()`](Art/marines/review.py) imports
the exports into Blender for matching front, overhead and wireframe views.
[BreachActorArt](Native/BreachActors.m) loads the [six squad suits](Models/TACTICS-SOLDIER.md) and shares the motion library across the squad.
[BreachCloneRig](Native/BreachRig.m) binds each soldier's and robot's armor
to its own cloned joints in the original skinning order.
Run `make -f tools/UnitChecks.mk check-breach-models` to validate the
[robot skeletons and atlases](Tools/check-character-models.m) and
[squad armor, clones and motion clips](Tools/check-tactics-soldier.m).

## Cold Return

[build.sh](../../build.sh) reads `iosOrientations` from [game.json](game.json).
The [iOS controller](../../sources/app/mainIOS.m) reads the resulting bundle
mask in `supportedInterfaceOrientations`. Signal Breach uses portrait.

The [device targets](Tools/ios-install.mk) mark the private iPhone build.
[install_cold_return.py](Tools/install_cold_return.py) updates the existing
developer app and verifies its private data after installation. With
`make ios GAME=signal-breach`, it reads the installed build number, builds
the next version and signs it with a matching development profile. Use
`TEAM` or `PROFILE` to narrow the selection. For a prebuilt bundle, pass
`--app`, the exact iPhone UDID with `--device` and the signing team with
`--team` to the installer.
[stage()](Tools/andromeda_wip.py) expands the [deck plan](Tools/cold-return.json),
runs [compile_grid()](Tools/cold_return_tactics.py) and [bake()](Tools/cold_return_radiosity.py)
and publishes the material manifest last. Private files stay outside the bundle.

[BreachDepotStudyRequested](Native/BreachDepot.m) selects this deck for
the marked device build, for a simulator with `--breach-study`, or for macOS
with `--breach-study <directory>`. The simulator uses Application Support
and the iPhone uses Library for the Andromeda-v1 directory.
`initWithColdReturnMap:storage:` loads the deck and grid together. Invalid
data leaves the board unavailable. Both decks use the same tactical rules.
[BreachBakedSurfaceShader](Native/BreachEffectLight.m) applies the current
shot pulse to the baked lightmap.

Run `python3 -B -m unittest discover -s games/signal-breach/Tests` for the
headless deck, lighting, staging and installer checks.

## Relay 07 depot service fixtures

The [BSP plugin](../../plugins/bsp) is linked through [game.json](game.json).
`BreachTacticsMode` resolves that manifest’s `providers.world` entry as `WorldLoaderV1`.
[BreachBoardMake](Native/BreachBoard.m) samples the asset's collision interface
at 1.5 m intervals, anchored to the start in [BreachRoute](Game/BreachRoute.m).
Swept movement traces reserve a marine's footprint and respect player clips.
Solid traces at firing height determine which edges block sight. The map
borrows its masks from the mode. Gates and spawn points snap to the nearest
available floor cells. [BreachDepot](Native/BreachDepot.m) renders the same asset.

`-[BreachDepot initWithWorld:]` attaches the
[service bays](Native/BreachDepotServices.m) beside the bundled BSP geometry
using [wall placements](Environment/service-bays.json) in game metres. The
fixtures use the depot's existing lights and have no shadow casters or
collision. `BreachDepotMesh` batches the inset atlas faces, swept conduits
and fittings by material per bay. They are not part of the BSP bake.

`python3 games/signal-breach/Tests/test_service_bays.py` checks the mounting
envelopes against the BSP and keeps them outside the movement corridor.

## Tactical orders

[BreachTacticsOverlay](Native/BreachTacticsMode.m) binds the
[toolbar](UI/screens/breach-tactics.json) and sends orders to the mode.
[ScreenInput](../../sources/input/Input.h) lets screens opt into pinch,
rotation and deferred mouse clicks. The board uses no virtual controller.
[BreachHoldBegin](Game/BreachTacticsGesture.h) checks eligibility on press.
A drag before the hold completes pans the board. A second touch cancels
the order. Camera changes and previews never spend action points.

[BreachTacticsInit](Game/BreachTactics.m) validates the board and starts
each mission. `BreachTacticsPath` supplies both the route preview and the
cost used by `BreachTacticsMove`. The squad must pass the checkpoints in
order and finish a move on the lift. The corporal must survive.
`BreachTacticsAttack` resolves a confirmed shot after the
[shot camera](Game/BreachTacticsShot.h) reaches its firing position.
`BreachTacticsResolveTurn` returns the ordered robot paths and shots for playback.

Run `make -f tools/UnitChecks.mk check-breach-tactics` for the
[rules and gesture checks](Tests/BreachTacticsTests.c).
The [core world check](../../tools/UnitChecks.m) also tests the squad's
opening moves and route connectivity against the shipped depot.
