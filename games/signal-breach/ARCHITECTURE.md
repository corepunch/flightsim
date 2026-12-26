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

## Campaign

[BreachTacticsMode](cgame/BreachTacticsMode.m) starts the last selected
mission or accepts `--breach-mission N` (1–10). [BreachSquadHUD](cgame/BreachSquadHUD.m)
presents the picker and progress. Switching loads and validates the new
board before swapping the renderer, resetting fog and rebuilding actors.
The first four maps adapt the four Cold Return sectors into independent
encounters. All ten use the same squad, combat rules and extraction goal.

Edit [campaign_maps.json](tools/campaign_maps.json). In each row, spaces
indicate void, `~` a shaft, `#` solid walls, `.` floor, `=` grating and
`+` or `:` marked flooring. Place the corporal at `A`, three escorts at `a`,
enemies at `b`, a paired shutter at `DD`, an optional checkpoint at `*` and
the lift at `E`. The [builder](tools/build_campaign.py) maps `C T V F` to
low cover and `R P M` to tall obstacles. It bakes equipment, lightmaps and
the [original material set](tools/campaign_materials.py) into
[environment/campaign](environment/campaign). Rooms draw from equipment sets by theme. For a large
[landmark](tools/prop_campaign.py), place a rectangular block of `#` cells.
Give the mission a `landmark` object with a model name, zero-based upper-left
`x` and `z`, and `width` and `depth` in cells. Those tiles keep their collision
and sight rules. A shared textured mount and one baked mesh replace the wall
segments.

[The hull builder](tools/campaign_shell.py) traces one continuous perimeter
inside the outer row of wall tiles. Use `~` for internal shafts and keep
corners connected by an edge. Walls run straight by default. `roundCorners`
lists up to two convex grid vertices as [x,z] pairs, measured from the
northwest grid corner. Each quarter turn needs two panels on both legs.
The hull, semicircular lift arches and door frames share
the equipment tessellator. Each `wallMeshes` entry maps a material name to
a stream of 3 × 3 control grids. The forward rim drops toward the camera.
Floor strips use world-space UVs so plate joints can cross tactical cells.

An optional `interior` object places one feature at the open cell `x,z`.
Use `turns` for clockwise quarter turns from the following orientations.
A `wall` wraps around the west, northwest and north `#` cells. A `cover`
uses the three `C` cells immediately northwest, north and northeast for
a waist-high semicircle. An `arch` joins two `#` cells to the west and
east and needs clear approaches north and south. Edit the map rows along
with the feature. The builder checks their agreement and replaces the
standard models. The grid still determines movement, sight and mitigation.

[Campaign lighting](tools/campaign_lighting.py) places spotlights at the
entrance, lift, shutters, landmarks and flanks. Moving actors use the spots.
The floor lightmap and vertex-lit surfaces share a bake with directional
skylight bands, equipment shadows and colored spill. Equipment also casts
shadows into the spotlights' pools on the deck. Keep the lightmap
range in sync with the baker when changing fixture power.

[Equipment wear](tools/campaign_wear.py) matches convex edges before UV
packing and bakes enamel, primer and chips into a shared 2048 × 2048 atlas.
The original sheet occupies the upper left for clean parts. Vertex lighting
omits the paint tint where the atlas already supplies it.

Define curved parts in [curves](tools/prop_campaign.py) as odd quadratic
grids. Each optional `propMeshes[].patchDef2` stream stores overlapping
3 × 3 spans in row order as base64 using the same 44-byte vertices as flat
equipment. [BreachDepotMesh](cgame/BreachDepotMesh.m) uses the engine's
Quake III tessellator at load time. The tactical footprint stays fixed.
Run `python3 -B games/signal-breach/tools/export_campaign_patches.py` after
the build for Radiant study maps of the curved equipment and its textures
in `build/SignalBreach/Curves`.

Rebuild from the repository root.

```sh
python3 -B games/signal-breach/tools/build_campaign.py
python3 -B games/signal-breach/tools/check_campaign.py
python3 -B games/signal-breach/tools/campaign_playtest.py --runs 150 --seed 263911 --limit 28 --probe-routes
```

[check_campaign.py](tools/check_campaign.py) checks plans, floor connectivity
with open doors, lightmap UVs, equipment batches and patch controls. With `--app PATH` it
also checks the bundle and compares all campaign files byte for byte.
`make campaign-ios GAME=signal-breach` runs this check on the unsigned
iPhone build without installing or signing it.

[campaign_playtest.py](tools/campaign_playtest.py) runs [native battles](tools/BreachPlaytest.m)
through extraction, alternating rush, balanced and cautious play. Each map
uses the same seed series. Reports in `build/SignalBreach/CampaignChecks`
include visits, firing positions, incoming fire, mitigated hits and crossfire.
The difficulty table shows free extraction rates overall and by policy.
It highlights increases from the preceding mission in percentage points.
Forced route trials are excluded from this table.
Each campaign replay records the turn, target cell and firing cell after enemy
movement. Crossfire counts a target cell once per enemy phase when at least
two shots arrive from directions separated by 90 degrees or more. Misses
count because this measures exposure. A policy
with no extractions fails the run. Review deployment sight lines, timeouts
and unused cover warnings. The bots know the map and sample only three
policies. Cold cells can still offer useful alternatives to human players.

With `--probe-routes`, [route definitions](tools/campaign_routes.json) group
the crossings from row z+1 to z by name and inclusive x bounds. Free games
count actual forward crossings, once per lane per squad. Lanes can overlap
in a run. At each measured row every walkable edge must belong to one lane.
Then a separate series per lane restricts only the squad at this row.
The same enemy rules and random seeds apply. Forced runs stay out of the
free heatmaps. Their win rates estimate the cost of committing the whole
squad to a lane, which differs from sending a single flanker.
To compare another layout, use `--baseline path/to/previous/report.json`
with the same seed, runs and turn limit, and select a fresh `--out` folder.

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

[BreachDepot](cgame/BreachDepot.m) loads Cold Return for private study and review flags.
The macOS build looks beside the app in `SignalBreach/Private/Andromeda-v1`.
An explicit `--breach-study <directory>` overrides that location.
The simulator uses Application Support and the private iPhone build uses
Library for the Andromeda-v1 directory. `initWithColdReturnMap:storage:`
loads the deck, its material bindings and the tactical grid together.
Missing or invalid data leaves the board unavailable.

### Pressure Lock

The [first sector](tools/cold-return.json) defines the pressure door,
the service passage, a freight flank and their shared checkpoint. The
[builder](tools/cold_return.py) leaves pockets in the jambs for the
sliding panels. [Wall bays](tools/cold_return_pressure.py) stay inside
the hull collision and [floor strips](tools/cold_return_floor.py) mark
the routes. A tall rack interrupts the direct shot from the entry ramp.
The [repair bench, stocked rack and breaker cabinet](tools/prop_pressure.py)
use the same vertex lighting and detail atlas as the rest of the equipment.
Their [UV guide](art/PressureUV.png) sets the boundaries of six panels
in the [painted source](art/PressurePaint.png). Keep the stocked shelves,
drawers, vise, fan and switches in the paint. The builder assigns the
front and top in local space before rotating each prop. `PANELS` pairs
each guide rectangle with its packed bounds and `pack_panels` extends
the edges by three texels for filtered sampling.

The [surface guide generator](tools/pressure_surface_guide.py) defines
the four regions of the [wall, door and deck paint](art/PressureSurfaces.md).
[Private staging](tools/pressure_surfaces.py) layers those regions over
the matching local Andromeda materials and isolates the luminous strips.
Each wall bay fits one panel. The door uses one box per leaf, with the
rear UVs reversed so the centre seals meet on both sides. Deck plates
and equipment pads keep their four-metre repeat through floor cuts.

[Folding](tools/cold_return_fold.py) transforms the span and checkpoint
with their sector. The [grid compiler](tools/cold_return_tactics.py)
exports open base masks and a list of crossed cell pairs in `doorEdges`.
[BreachTactics](game/BreachTactics.m) seals those edges for movement and
sight in a per-mission copy. The [tactical mode](cgame/BreachTacticsMode.m)
offers the adjacent marine a one-AP action. [BreachDepot](cgame/BreachDepot.m)
slides the leaves and changes the light behind each ribbed Andromeda lens.
The door replaces the usual checkpoint beacons. The action commits
when the leaves clear the opening, before fog and reachable cells refresh.
Retry restores the closed state. Old staged maps without door data still
load as open passages. Restage to see the new layout.

### Pressure Lock playtests

Run `python3 -B games/signal-breach/tools/pressure_playtest.py` on macOS.
It compiles the live layout without lighting and writes an offline
[heatmap report](tools/pressure_report.html), JSON results and a reusable
`current.json` grid in `build/SignalBreach/Private/Playtest`. Use a separate
`--out` directory for each experiment. Pass `--before path/to/current.json`
to replay an older board with the same seeds and policies. Either input
also accepts a staged deck. Use `--deck` to replace the live board.
Pass matching square `--overview` and `--before-overview` captures from
`--breach-pressure-overview` for the optional floor-projected overlay.

The [player](tools/BreachPlaytest.m) shares the [board loader](cgame/BreachBoard.m),
movement, door, shot and enemy-turn rules with the game. It knows the terrain,
scores one legal step or action at a time and considers threats spotted by
living allies. Rush, balanced and cautious squads cycle across seeds.
`--runs 60 --seed 1729 --limit 16` runs 60 games per scenario and stops
each at the first waypoint, loss of the corporal or 16 turns.

Free runs record the first squad crossing. Separate probes restrict the
squad to one passage without changing enemy options. The split probe sends
two escorts through freight while the corporal and one escort take the door.
It counts successful runs with a crossing on each side before capture.
Visits count once per run per cell. Shot maps count all attempts,
including misses. The protected
layer counts hits where the rules reduced damage to one. The report flags
unused routes and timeouts. Zero successes on the current board or any
tested passage returns exit status 1. Treat this as a signal to investigate
the map or policy. Bots cannot measure enjoyment or predict human choices.
Run `python3 -B -m unittest discover -s games/signal-breach/tests -p test_pressure_playtest.py`
to check replay determinism, route isolation and the turn limit.

### Lighting and equipment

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
normals and one set of UVs for a shared 512 × 512 texture. The original
four finish tiles occupy the upper-left 256 × 256 pixels. Only the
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

For the Pressure Lock review, run the macOS executable with
`--render-play 960 1500 0 96 --breach-pressure-review`. The offline
renderer places the squad at the first door and triggers the standard
open action at 1.5 seconds. Frames 15 and 75 show the same view before
and after the action. The normal mission keeps its original spawns.

For the full first sector, use `--render-play 2400 2400 0 1` with
`--breach-pressure-overview` and the same `--breach-study <staged-directory>`.
This fixed view shows the original deployment, closed door, service passage
and first checkpoint with fog, movement costs and HUD controls hidden.

For a fixed volley review, pass `--render-play width height first count`,
`--breach-study <staged-directory>` and `--breach-volley <seed>` to the
executable. Start the corporal with a clear shot at a beetle in the review deck.
The offline renderer repeats legal shots until no target or AP remains.

Run `make -f tools/UnitChecks.mk check-breach-tactics` for the
[rules and gesture checks](tests/BreachTacticsTests.c).
The [deck checks](tests/test_cold_return_tactics.py) verify the squad’s
opening moves, robot access, cover and checkpoint connectivity.
