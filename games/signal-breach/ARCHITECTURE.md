# Signal Breach architecture

[SignalBreachRegister](game/SignalBreachRegister.m) registers
[BreachTacticsMode](cgame/BreachTacticsMode.m) as the sole local mode.
[LocalHost](../../sources/app/Host.m) sends pointer events to its overlay
and advances presentation through `step:controls:actions:`.
See the [game guide](README.md) for squad controls and local builds.

The iOS app icon comes from the [AppIcon asset set](art/assets.xcassets/AppIcon.appiconset).
`make ios-simulator GAME=signal-breach` compiles it into the app's asset catalog
and emits the iPhone icon PNG.

## Marine studies

[`model()`](art/marines/marines.py) creates standalone suit studies with
the [enemy USDZ exporter](tools/enemy_mesh.py). Each suit has one 256 × 256
diffuse atlas and 15 rigid joints. [`review()`](art/marines/review.py) imports
the exports into Blender for matching front, overhead and wireframe views.
[BreachActorArt](cgame/BreachActors.m) loads the [six squad suits](models/TACTICS-SOLDIER.md) and shares the motion library across the squad.
The engine's [SkeletalCloneRig](../../sources/skeletal/Skeletal.m) binds each
soldier's and insect's meshes to its own cloned joints. `BreachActor` chooses
the marine pose and sends its clip ID and elapsed seconds to `SkeletalPlayer`
for sampling and blending. [BreachPoseAdvance](cgame/BreachActors.h) holds
the last hit sample for the fade to ready. Movement and firing can interrupt
the reaction without resuming it later. Spider legs, insect wings and rolling shells use
procedural poses driven by local movement. Cold Return uses the
[Sentry beetle](models/README.md#enemy-lineup) for every defender.
The [overhead painting](tools/sentry_uv.py) follows the beetle’s articulated
shell. Taps and shots track the hovering body joint. The mode sends confirmed hits
to [BreachActorView](cgame/BreachActors.h) at impact. [BreachMonster](cgame/BreachMonster.m)
times recoil, collapse and fade while each rig supplies its own motion.
Flyers fold their wings and fall, the Titan crouches on planted legs and
the Roller topples with its shell against the deck.
Run `make -f tools/UnitChecks.mk check-breach-models` to validate the
[enemy skeletons, atlases and damage reactions](tools/check-character-models.m) and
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

[BreachDepot](cgame/BreachDepot.m) loads Cold Return on every platform.
The macOS build looks beside the app in `SignalBreach/Private/Andromeda-v1`.
An explicit `--breach-study <directory>` overrides that location.
The simulator uses Application Support and the private iPhone build uses
Library for the Andromeda-v1 directory. `initWithColdReturnMap:storage:`
loads the deck, its material bindings and the tactical grid together.
Missing or invalid data leaves the board unavailable.
[Cold Return](tools/cold_return.py) aims angled downlights across each bay and
uses the Andromeda emission maps for guide lights, gates and the lift.
The [baker](tools/cold_return_radiosity.py) stores linear light in the atlas
and records its range in the map. Drums cast cylindrical shadows and use
one chart per side followed by the top and bottom caps in
[mesh order](cgame/BreachDepotMesh.m). Older single-sample drums still load.
[BreachBakedSurfaceShader](cgame/BreachEffectLight.m)
restores that range before adding the current shot pulse.

The [equipment builder](tools/cold_return_props.py) uses the character
lofts and UV charts for [freight cases, winches and control desks](tools/prop_freight.py),
[turbines and coolant bottles](tools/prop_plant.py),
[tugs and rescue sleds](tools/prop_salvage.py),
[deck computers](tools/prop_terminal.py) and [isolation valves](tools/prop_valve.py).
Set `prop` and `quarterTurns`
on a cover island or block in the deck plan. Its collision box anchors the
model through both switchbacks. For equipment on a casing or compressor,
add `fittings` to the host. Each `mount` specifies the X and Z offsets from
the host centre followed by width and depth in metres. The fitting starts
at the casing or cylinder cap and shares the host's collision box.
The [transformer, induction column and hydraulic press](tools/prop_landmarks.py)
rise above the switchbacks and recovery bay. Set an island’s `height` for
full-height cover. For a narrow tower on a low base, `upright` gives the
left, far, right and near bounds in deck coordinates followed by the top
height. Only this upper box blocks sight over the base. It folds with the
deck and adds no movement obstacles.
The baker traces shadows through the actual prop triangles, including gaps
between spokes. It evaluates direct lighting and one diffuse bounce from
the room at every painted vertex. Broad faces are split at half-metre
intervals or less. Short rays darken recesses and deck contacts. Bright
paint rolls off before interpolation. Lenses keep their emission.
The meshes store lit RGB,
normals and one set of UVs for a shared 256 × 256 detail texture. Only the
deck geometry uses lightmap charts. Restage after editing a model or lamp.

[BreachDepot](cgame/BreachDepot.m) lights units separately.
[BreachActorShadow](cgame/BreachActorShadow.m) projects every character’s
posed mesh straight down onto the current deck at 75% opacity. The shadow
shares the model’s live joints. Selection markers stay out of the projection.
The tactical camera draws the scene first and preserves its depth for a
second pass over the silhouettes. Both triangle windings mark the same
stencil bit on the first visible fragment, so overlapping faces and actors
darken the deck only once. After `check-breach-models`, run
`build/UnitChecks/check-character-models --shadow-overlap` in a macOS
graphics session to check overlap, depth occlusion and frame reset.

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

## Tactical orders

[BreachTacticsOverlay](cgame/BreachTacticsMode.m) routes taps to the
[squad controls](cgame/BreachSquadHUD.m) before testing the board. The
[action tree](ui/screens/breach-tactics.json) supplies bottom button states
and labels. The centred left rail uses a [4×4 portrait atlas](environment/portraits/squad.png).
Marines in the same armor get distinct faces. The gold squares under each
portrait track the remaining AP.
[ScreenInput](../../sources/input/Input.h) lets screens opt into pinch,
rotation and deferred mouse clicks. The camera starts at 75% of the maximum
distance (1.815 times the base distance). Pinching adjusts it from 50% to 100%.
During an enemy turn the camera eases to each visible attacker before it
moves or shoots, follows it through projectile flight, and returns to the
selected marine. Hidden movement leaves the camera in place.
The board uses no virtual controller.
[BreachHoldBegin](game/BreachTacticsGesture.h) checks eligibility on press.
A drag before the hold completes pans the board. A second touch cancels
the order. Camera changes and previews never spend action points.
SceneKit draws facing arcs on the deck as children of each actor. The
selected marine’s gold pointer belongs to the selection ring. The cyan
arrival pointer and the hold dial use the same deck geometry. Direction
markers hide during travel. The camera carries the visible objective label
and the bottom readout keeps progress visible when the goal is offscreen.
[BreachTacticsReachable](game/BreachTactics.m) searches once for all legal
moves. [BreachTacticsBadges](cgame/BreachTacticsBadge.m) draws action points
on visible tiles in one mesh with a shared atlas. Panning reuses the mesh. Zoom and
orbit update its camera-facing quads.
`BreachRouteFacing` supplies the last walking direction
for previews, the eight-way dial and unsteered moves, including lift travel.
`BreachFacingFromDrag` keeps the highlighted sector stable near boundaries.
On iPhone, selection ticks mark hold readiness and heading changes.
The marine's run clip sets the footstep interval. A heavy impact marks
arrival, a sharp pulse accompanies firing, and a notification signals
lost marine health.

`BreachTacticsUpdateFog` combines the sight lines of all living marines
and remembers explored terrain until retry. The mode updates visibility
at each animated waypoint and on a marine's death. It hides unseen beetles
with their shadows and facing arcs. [BreachDepotFog](cgame/BreachDepotFog.m)
projects a mask with 4 × 4 samples per tile onto scenery in world space.
The mask softens tile boundaries. Shots still use the firing unit's own
line of sight.

[BreachTacticsInit](game/BreachTactics.m) validates the board and starts
each mission. `BreachTacticsPath` supplies both the route preview and the
cost used by `BreachTacticsMove`. Both sides enable one-AP diagonals in
[GridSearch](../../plugins/grid/game/Grid.m). Both orthogonal paths around
the corner must pass the same edge and occupancy checks as a straight move.
The squad must pass the checkpoints in
order and finish a move on the lift. The corporal must survive.
`BreachTacticsAttack` resolves a confirmed shot after the
[half-second aim](game/BreachTacticsShot.h). The camera stays in tactical view.
Both sides can shoot along any clear line of sight. Hits are automatic
within two cells. Accuracy drops by 10 percentage points per additional
cell through seven cells, then falls inversely with distance beyond the
first two cells, with a minimum of 1%. A miss still spends AP. Cover reduces
damage on a hit. Only committed shots advance the game's random seed.
Cold Return activates all three defenders per sector by default. Beetles with
a target reserve AP to fire and use up to two steps to improve accuracy or
flank cover. Without a target they search up to two turns of movement for
a firing position so distant defenders stay near their posts.
`BreachTacticsResolveTurn` returns the ordered beetle paths and shots for playback,
including zero-damage misses. [BreachTacticsMode](cgame/BreachTacticsMode.m)
fires three marine rounds 100 ms apart with an iOS haptic for each.
The burst spends AP and rolls once. Its last impact updates visible HP
and triggers the reaction. Beetles fire a single venom projectile.
All rounds travel at 26 m/s. Misses continue to the first scenery contact
or the end of the ray, at least 32 m from the muzzle and 12 m past the aim point. [BreachImpact](cgame/BreachImpact.m) sprays sparks along the contact
normal and scatters chitin and spores when a beetle dies.

For a fixed macOS review, pass `--render-play width height first count`,
`--breach-study <staged-directory>` and `--breach-volley <seed>` to the
executable. Start the corporal with a clear shot at a beetle in the review deck.
The offline renderer repeats legal shots until no target or AP remains.

Run `make -f tools/UnitChecks.mk check-breach-tactics` for the
[rules and gesture checks](tests/BreachTacticsTests.c).
The [deck checks](tests/test_cold_return_tactics.py) verify the squad’s
opening moves, robot access, cover and checkpoint connectivity.
