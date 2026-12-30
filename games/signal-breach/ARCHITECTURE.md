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
[BreachActorArt](cgame/BreachActors.m) loads the [six squad suits](docs/TACTICS-SOLDIER.md) and shares the motion library across the squad.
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

## Animation authority and procedural rigs

The game is currently local-only (`game.json`). The tactical rules own the
logical board cells, facing, actions, hits and health; the presentation only
plays the resolved route and reactions. Keep that boundary: the animation
player must not determine a legal move, hit or collision from its visual pose.
The reusable skeletal path samples authored clips for humanoids. For the
insects and walker, procedural presentation writes named joints on the same
cloned rig; the rigid plates already each have one controlling bone, so there
is no need for one game/network entity per plate. Keep the one mesh, joint
names, artist UVs and live-joint deck shadow contract. Cold Return instantiates
Sentry, while Titan, Skitter and Roller are standalone model studies.

The shared [locomotion API](../../plugins/locomotion/Locomotion.h) supplies the
paired planted-foot solver used by Titan. `BreachSpiderGaitUpdate` contributes
its art-specific stance, segment lengths and reaction height. No special
humanoid clip modification is needed. The native gait test exercises normal
move and turn, then interrupted travel with an unfinished swing, crouch and
collapse at 30, 60 and 120 Hz; fixed link lengths and ground contacts are
checked on every frame. Run `make -f tools/UnitChecks.mk check-breach-spider`.

If a networked tactical mode is introduced later, synchronize the authoritative
unit ID, resolved route/cell, facing, action/reaction state, and simulation
stamp. Clients derive the visual joint pose from the presentation state;
resets or corrections must reset/replay transient gait state rather than
serialize individual plates at render rate. This is a recommended boundary
for a future network mode, not a claim that one exists today.

## Cold Return

[build.sh](../../build.sh) reads `iosOrientations` from [game.json](game.json).
The [iOS controller](../../sources/app/mainIOS.m) reads the resulting bundle
mask in `supportedInterfaceOrientations`. Signal Breach uses portrait.

The shipped battlefield uses the [common BSP provider](../../plugins/bsp/BSP.m).
The [cook](tools/cook_cold_return_bsp.py) expands the original S-shaped [Cold
Return plan](tools/cold-return.json), not the retired Relay deck. In the editable
.map, major solids form the structural shell, authored movement/cover volumes
are invisible brushes, and fitted detail with explicit per-corner UVs is compiled
into the static world model. Q3 coordinates are 32 map units per metre:
`(x,-z,y)*32`. The app requests version 1 of `WorldLoaderV1`, renders the IBSP
v46 surfaces with the shared Metal BSP renderer and PVS, and traces misses
against `WorldCollisionV1`. The depot passes its sight texture and transient
light to the BSP shader. Characters and moving props share its depth buffer.
q3map2's BSP, VIS and LIGHT passes generate real cluster visibility and embedded
RGB lightmaps with eight diffuse bounces. Diffuse UV0 is independent of baked UV1.
Cold Return checks the lids of its overhead transformers against the ceiling
light cones after folding the deck. Uncovered lids receive a local work light
in the bake. The downward lamps and live actor lights keep their original aim.
All local cooks, builds and captures use the verified `ts_andromeda` pack.
The [shared registry](../../resources/industrial-surfaces/materials.json)
defines shader identifiers, wrap modes and emission roles. The private
profile supplies their pixels. Stop if the originals are unavailable.
The Pressure Lock wall equipment uses the shared [service-bay model](../../tools/art/service_bay.py).
Its shallow wall mounts supply real solid clips and leave the tactical grid and
sight masks unchanged.
The private campaign stager copies the authored `wallEquipment` transforms
into Cold Return's sidecar. [WorldPipeEffects](../../sources/world/WorldPipeEffects.m)
uses those transforms for a fixed additive strip on the top rail and
alpha-blended steam sprites. Pipes and collars use the standard baked
prop material, shot lighting and squad visibility pass.
Perihelion Relay uses separate `floor/orbital-*` and `trim/orbital-*` original
roles bound to Andromeda floor and trim textures. Its floor modules and fixed-aspect
inlaid expansion joints partition the existing physical support exactly.
Vertical jamb, rail, plinth and wall bands use the same along/cross chart,
including only exposed faces where neighbouring volume geometry owns the
rest. Small, nonstructural inlays are top surfaces; actual BSP support,
structural panel brushes, boundary fascias and collision are independent.
Hazard paint belongs to exposed bridge sections and the recovery lock, not
repeated logos across a walking deck.
Local builds bind all nine decks to the verified Andromeda registry.
The private catalog and sidecars require that profile and pin each used image.
The runtime rejects a missing role, mismatched profile or unexpected emission.
The public overlays and their images stay outside the private bundle.
See [industrial profiles](../../tools/art/INDUSTRIAL_PROFILES.md) for private
bake receipts and the release boundary.

The [campaign CI workflow](../../.github/workflows/signal-campaign-review.yml)
links both native clients and the macOS test programs, compiles the shaders
and signs the iOS Simulator executable. It checks all nine map directories
after the production source copy, before private staging. Outer Habitat
replays must match the source across 32 seeds. Headless checks exercise
campaign rules, collision and the material binding contract without artwork.
For signed apps and rendered gameplay, run
`bash games/signal-breach/tests/review-campaign.sh` locally with the verified
pack and matching bakes. Captures stay in `build/Native/SignalBreach/campaign-review`.

The compact sidecar retains [compile_grid()](tools/cold_return_tactics.py):
1.5 m cells, separate movement/sight masks, exact squad and enemy placements,
four ordered objectives and the exit. It is not a second render mesh or a
different collision world. The bridge crosses a real pit. The recovery cradle
is the authored extraction lift on this deck, not a fabricated second floor.
The shot pulse still acts on the actual batched surface materials; guides remain
emissive, moving-unit lights and the squad's shadow pass are separate.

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
Equipment geometry also enters the static BSP; color-coded equipment finishes
share one detail atlas and lens colors. Their actual colored reflectance is
included during the light bake without duplicating texture files in the app.
Rebuild the BSP after editing a prop or lamp.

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

### Verify a cooked battlefield

`tests/test_cold_return_bsp.py` opens the actual IBSP and compares the embedded
collision, materials, UVs and lightmap pages with the shipped grid. The native
review loads the real tactical mode and checks Metal draws, actor shadows,
fog and shot lighting. For a quick campaign check, pass `--bsp-only` after
`--mission <level>` to `CampaignCheck`. It selects the mission through the
HUD and verifies the first rendered frame without exporting images. See
the [build instructions](README.md#build-and-play).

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

## Campaign mission contract

Only complete compiled missions enter the chooser: Cold Return, Perihelion
Relay, Dead Freight, Thermal Debt, The Sump and Quarantine Ward. A level record names a cooked `.bsp`, digest-pinned battlefield
sidecar and optional bounded `world-events.json`. Held unit masks are 16 bits.
Trigger volumes and named arrivals run in WorldTriggers: the game does not
append free-floating enemies, duplicate a role per level, or revive a spent vent.
A new vent occupant gets a response turn. Mission waypoints distinguish explicit
console use, joint muster, securing a named defender and extraction.
Role keys come from `BreachRoles` and resolve to independent poses through
`BreachEnemyArt`; only roles needed by an actual deck are prepared.

Dead Freight uses one-cell enemies. Thermal Debt deliberately introduces a
2×2 held Titan into a certified large flat area. Larger enemy art alone is not
proof of tactical occupancy. Reserve the entire square, certify each swept
cell and physical clip plane, and render at the true center. A larger creature
never emerges from a narrow one-cell vent merely because its art exists.
The Sump reuses these established roles, with a large regional dewatering
space and five finite duct waves, rather than forcing a new species in every mission.

### Tactical footprints

A spawn cell is the minimum-X, minimum-Z corner of an axis-aligned square.
The typed role table specifies its width: Titan, Clamp and Burrower occupy
2×2; Regent occupies 3×3; marines and the other current roles occupy 1×1.
Rotation never changes occupancy. Native art is centered by half the distance
between the first and last cell centers; never infer occupancy from a mesh.

A move consumes one AP per horizontal or diagonal step, or per valid lift
transition. All occupied tiles and internal movement edges must be clear,
both orthogonal swings of a diagonal must fit, and the physical BSP/mover
hull must clear the actual swept segment. A lift needs a full matching
square of lift tiles at both ends. The native depot currently admits
single-deck maps only; do not author multi-deck content until that loader
also verifies its physical cabin. A named wave retries atomically if any
cell is occupied, never resurrecting a spent slot. A moving door cannot
close through the occupied body. Authored entry sensors sample the
committed actor center. Only live slots reserve cells; no per-tile actor
objects, reservation grid copies, widened path arrays or new runtime heap.

Sight and fire use exposed occupied cells; they cannot shoot through the same
body to ignore its cover. The HUD, combat roll and playback use the same
deterministically chosen ray. Test tile rules and compiled brush sweeps via
`python3 games/signal-breach/tests/test_footprints.py`, pin pre-change
single-cell plays with `test_footprint_replays.py` in the same folder, then
run `check-multicell-bsp-native` from the BSP checks makefile after a normal
macOS build. Testing large roles in a copy of Dead Freight never adds them
to that mission's production encounters.


### Combat balance and attack families

**Edit [config/balance.json](config/balance.json), not the generated C headers.** The source is intentionally small enough to read in one sitting. `playerWeapons.pulseRifle` holds the single shipped weapon. Each `enemies` key is the authored mission role; `rig` resolves the native actor (including its attack animation). `ap` is the available action budget each enemy turn; `move` limits how many cells the creature can traverse that turn. Range is in cells, AP is per logical attack (not per rendered round), `side` is the square footprint, and animation times are in milliseconds. Version 1 accepts only `difficulty.standard`, with no modifiers. No fake heat/ammo/overwatch or directional-armor parameters: those systems are not implemented here.

The compiler rejects unknown keys and invalid combinations including duplicate IDs, out-of-bounds HP/AP, noncontiguous IDs and a contact attack with range >1. Append new stable role IDs; do not reorder/reuse them. Run `python3 games/signal-breach/tools/compile_balance.py` after edits. CI and the native Signal Breach make targets reject stale generated files. All simulation lookups are typed, immutable array accesses. JSON is not parsed or copied for individual actors. Authoring a new role in a real mission requires a native rig, readable combat footage, and a played encounter. An unregistered rig fails the mission load rather than silently spawning a different species.

- **Contact:** Crawler, Roller, Clamp, Burrower, Titan, Harrier, Regent. The AI routes to an exposed adjacent tile on the same deck. It cannot reach through glass, solid walls, low-cover corner shoulders or a gap. It spends AP and deals one hit, without a projectile, ballistic roll or muzzle light. The rig winds up before one displayed health change at contact and then recovers. Clamp also pins on contact. The compact enemy action contains the exact attack family and exposed tile pair.
- **Ranged:** Skitter stays mobile; Sentry preserves legacy fire; Lantern supports allied shots. A hit is distinct from a miss; the ballistic path, tracer, hit presentation and existing squad accuracy stay unchanged.
- **Charged:** stationary Prism locks an exact cell for the following enemy turn and shows a ring. The squad can hold or vacate it. A moved target is never followed; a closed line cancels the cast. Invalidated locks spawn no projectile. An occupied, visible lock releases an actual projectile and the rig’s cast recoil.

Only Sentry/Skitter appear in the existing first three levels; their legacy rules stay pinned. Thermal Debt introduces Crawler, ranged Skitter and contact Titan; The Sump reuses this canonical roster with six authored objectives. Quarantine Ward introduces the stationary Prism with an explicit visible charge/dodge opportunity and actual physical clean/dirty ward routes, not a new game-specific balance table. Crawler is not a retroactive roster swap. Mission data uses named enemy keys, never a private balance table.


### Terrain heights in a logical deck

A map may additionally supply a bounded `elevation` array with exactly
`width * height` one-byte codes (0–8). Each code is 15 cm above the
logical deck base. Absent array means the exact previous flat/multi-deck
rules; an elevated map may contain only one logical deck. This does not
introduce stacked surfaces, a per-cell object, a duplicate render mesh or a
different collision world. The native depot validates every walkable
centre against actual BSP support, with 35 mm tolerance.

The cooker builds three genuine axial treads per stair cell; their middle
top agrees with the authoritative ground centre. It builds physical flush
material bands into those structural brushes, not decorative floor sheets
on the sloping route. The underlying tactical cell spacing remains 1.5 m.
Single-cell axial steps may change by at most three codes (45 cm), with
genuine physical tread support; diagonals remain level on both shoulders.
A multi-cell square and each swept seam must be at the same elevation.
Raised and lowered actors, placement, rings, labels, trigger points and
rally/use/contact rules share `BreachGroundHeight`. Animated travel follows
the actual compiled treads; input ray-picks the real BSP surface instead of
a nominal plane, including an intermediate tread inside a logical cell.

A low-cover box on a height-changing sight line is opaque wherever its
actual AABB interval intersects the lower portion of the eye-to-eye ray.
The cover test is symmetric and leaves legacy null-height visibility
unchanged. The layout save tag hashes all elevation codes, rejecting stale
event state for ground changes. A moving door on an elevation-coded layout
declares `baseMM`. The trigger adapter checks walkable cells on both sides
of the lane against that mounting height. The mover and its sight and
movement masks use that same vertical origin. Outer Habitat uses a flat
shelter threshold with a panel that descends beneath the corridor. Flat
legacy levels can omit the field and default to zero.

`test_elevation_rules.py` checks step bounds, no corner cut, AP, whole
footprints, contact, rally/use and raised line-of-sight. The compiled geometry
suite validates actual physical supports and swept clearance, including
rendered meshes, and the native witness samples actual actor carrier
positions, support rays and projected stair picking through ordinary orders.

### Shared original campaign architecture

`tools/campaign_architecture.py` provides flush material junction brushes and
thin cutaway wall geometry for the clinical and archive themes. Both preserve
one real BSP/typed grid/elevation authority. `tools/cook_campaign.py` can add
fitted textured static model faces with the same vertex-light bake; small
printed card slots belong in texture UVs, not an array of tiny collision-irrelevant
boxes. Archive's `vent_mount` may specify a physically verified particular
mouth, e.g. a hostile side duct clearly separate from a real exterior hatch.
