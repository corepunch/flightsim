# Signal Breach architecture

[BreachMode](Native/BreachMode.m) implements the engine's local game mode.
It loads the depot, advances the Foundation-free [combat rules](Game/BreachRules.m),
and draws the player, enemies, effects and HUD from the resulting game state.
The [game guide](README.md) covers controls, the depot and character assets.

The iOS app icon comes from the [AppIcon asset set](Art/Assets.xcassets/AppIcon.appiconset).
`make ios-simulator GAME=SignalBreach` compiles it into the app's asset catalog
and emits the iPhone icon PNG.

## Tactics prototype

[Mode registration](Game/SignalBreachRegister.m) selects
[BreachTacticsMode](Native/BreachTacticsMode.m) for an opted-in Cold Return
Mac or simulator process or the dedicated iPhone development target. The regular
real-time product is unchanged. Set `--breach-realtime` to play the same
staged Cold Return scene with the real-time rules.

The private iPhone build declares portrait orientation in its bundle; the
platform controller honors that declaration. The other FlightSim products
remain landscape. The tactics camera frames the actual board area and keeps
a minimum of five cells across in portrait.

[`compile_grid()`](Tools/cold_return_tactics.py) reserves the arrival cell
for the corporal and places six escorts where every marine can move.
[`loadGrid:`](Native/BreachTacticsMode.m) assigns the red Foundry suit by
the map's corporal index. The escort list applies to the remaining friendlies
in spawn order and defaults to green Mantis. [`armor()`](Tools/build-tactics-soldier.py)
fits the [six suits](Models/TACTICS-SOLDIER.md) to one animation skeleton.
[`smooth_shell_sides()`](Tools/enemy_mesh.py) blends normals across UV seams
on rounded panels and keeps caps and sharp folds separate.
[`ActorScene()`](Native/BreachActors.m) applies matte lighting and the
renderer’s highlight rolloff to the armor before cloning each body.
[`Evaluate()`](Game/BreachTactics.m) ends the mission on the corporal's
death before any later enemy acts. Any surviving marine can take the lift
while the corporal lives.

The squad runs at 4.42 m/s, matched to the in-place Mixamo Standard Run
stride. Presentation spends the remainder of each frame across cell
boundaries without skipping cell centers, and the actor uses separate
SceneKit animation keys for the incoming and outgoing poses.

Pinch and two-finger twist can be recognized together. Each keeps the
board point under the gesture's center fixed while zooming or orbiting.
Taking a second touch cancels any in-progress single-finger order.
[`BreachHoldBegin`](Game/BreachTacticsGesture.h) checks movement or shot
eligibility on touch down. [`showHold:at:`](Native/BreachTacticsMode.m)
projects the pointer onto the deck and fills a mint move ring or coral shot
ring over 0.34 seconds. Release after the fill to confirm. Dragging after a
move hold previews arrival facing, while dragging off a shot cancels it.
Short taps still preview orders. A second target tap or the toolbar can
confirm a shot. A quick swipe pans with release momentum and resistance
past the map bounds. The camera springs back on release; a new
touch, a pinch or a unit selection stops the old coast. Camera gestures
and order previews never spend AP; enemy turns and cover do not depend on
presentation facing.

[`highlight`](Native/BreachTacticsMode.m) shows the gold ground ring only
on the selected living marine. The ring follows the model while it moves.
A route preview marks the path in cyan and a selected target in coral.
A reachable destination shows the selected marine's remaining AP in a
depth-tested circled number. The displayed value comes from the same
route cost as committing the move, including a valid zero. Occupied or
unreachable cells have no badge. Path and target highlights remain
separate.

For a confirmed marine attack, the shot camera first interpolates from
the current board view to an unobstructed shoulder angle. It checks both
sides and shorter offsets against depot scenery, falling back to the board
if it cannot frame the target. Only at the end of the move does the
existing rules attack resolve and the renderer show the pulse and impact.
The camera holds for the reaction, then restores the exact prior board
view. Enemy turns keep the overhead view.

[The grid compiler](Tools/cold_return_tactics.py) reads the same expanded
and folded Cold Return plan that the depot renderer reads. It discretizes the
walkable deck, tests edges against the actual collision boxes, and snaps
arrival, encounters, directed gate destinations and extraction. Art, lightmaps
and level elevation remain owned by [BreachDepot](Native/BreachDepot.m);
the tactics presentation draws only aim and cell markers, the moving squad
and robots, and the toolbar. All generated geometry, image files and grid data
stay in the existing private per-app stage, not the bundle. Densification is
authored as real scenery and collision in the existing open bays, not as
untextured tactical blocks.

[The grid rules](Game/BreachTactics.m) load the same immutable tile and edge
data for AP, sight, cover, occupancy, and ordered destinations. Friendlies
can advance the destination by walking through its cell. An early visit to
the extraction cell or clearing all enemies does not skip the route.
Robot turns report the exact ordered paths and attacks to the renderer.
The existing reactor pit is scenery below the bridge, and the existing lift
is the objective rather than a second walkable layer. The generic rules
only allow vertical travel when a level supplies an explicit pair of lift
cells.

Run `make -f Tools/UnitChecks.mk check-breach-tactics` for the rules and
`python3 Games/SignalBreach/Tests/test_cold_return_tactics.py` for raster,
connectivity and original-route checks. The simulator uses the private
Andromeda staging and opt-in instructions below. Its
`--breach-tactics-preview-route` and `--breach-tactics-demo-route` capture
entries use the real preview and move commands, while
`--breach-tactics-inspect-core` only pans the camera to the existing bridge.

## Depot service fixtures

The [BSP plugin](../../Plugins/BSP) is linked through [game.json](game.json).
`BreachMode` uses the manifest’s `providers.world` entry as `WorldLoaderV1` for Relay 07. Cold Return keeps
its authored local study path; it does not depend on the BSP loader.

`-[BreachDepot initWithWorld:]` attaches the
[service bays](Native/BreachDepotServices.m) beside the bundled BSP geometry
using [wall placements](Environment/service-bays.json) in game metres. The
fixtures use the depot's existing lights and have no shadow casters or
collision. `BreachDepotMesh` batches the inset atlas faces, swept conduits
and fittings by material per bay. They are not part of the BSP bake.

`python3 Games/SignalBreach/Tests/test_service_bays.py` checks the mounting
envelopes against the BSP and keeps them outside the movement corridor.

## Targeting and input

- [BreachRules](Game/BreachRules.m) selects the nearest live enemy in weapon
  range with a clear BSP weapon trace in `SelectAimTarget`. Target swap walks
  candidates from nearest to farthest, with enemy ID breaking distance ties.
  An explicit selection stays locked by ID while it qualifies.
- [BreachMode](Native/BreachMode.m) supplies the camera visibility check in
  `projectTarget:to:` and projects `BreachAimTarget` into a reticle readout.
  [BreachHUD](Native/BreachHUD.m) draws the lock ring and orbiting arcs.
  It restarts the acquisition animation when the target ID changes.
- [Input](../../Sources/Input/InputIOS.m) builds the single-stick virtual
  controller for this mode. `BreachMode` maps Shoot, target swap, reload,
  weapon cycle and movement to `BreachInput`.

Run `make -f Tools/UnitChecks.mk check-breach-rules` for lock selection,
cover, swapping, shooting and routes through live encounters.

## Loot and pause shop

[BreachRules](Game/BreachRules.m) marks one Skitter in each sector's spawn queue
as a repair carrier. `DamageEnemy` drops a coin from every robot and a heart
from the carrier. Clearing a patrol supplies ammo. `StepPickups` checks distance
and cover before collection. `BreachPurchase` uses the same repair and ammo effects
and owns the wallet and eligibility rules. Range and damage upgrades bought there
stay with the equipped weapon for the run. `WeaponRange` drives auto-aim and the
shot trace, and `Fire` applies the damage tier to each hit.

[BreachPickupArt](Native/BreachPickupArt.m) draws a rotating coin with a stamped
64 × 64 cap texture and an extruded heart. [BreachMode](Native/BreachMode.m)
loads the [repair Skitter variant](Models/README.md#repair-skitter) through the
same rig path as other Skitters. [The pause screen tree](UI/screens/breach.json)
and the [weapon upgrade tree](UI/screens/breach-upgrades.json) bind prices,
availability and the equipped weapon's stats from `BreachShopReadoutMake`.

The Signal Breach rules check covers normal and special drops, collection,
empty-wallet rejection, successful purchases, and the effect of upgrades on
lock range and hit damage.

## Local Mac and simulator material study

On macOS, [`BreachMacStudyRoot()`](Game/BreachStudyPath.h) reads the staged
directory from `--breach-study <directory>`. Omit the option for the stock game.
Run `make macos GAME=SignalBreach` and use the [offline gameplay capture](../../CONSOLE.md#offline-mac-gameplay-capture)
with the existing local pack to review the squad.

```sh
build/SignalBreach.app/Contents/MacOS/KestrelFrontier --render-play 1350 2160 8 1 \
  --breach-study Games/SignalBreach/Art/LocalWIP/Andromeda-v1 > squad.bgra
```

For the shoulder camera, append `--breach-tactics-inspect-shot <marine> <enemy>`
before the redirect. [`initWithRefresh:size:`](Native/BreachTacticsMode.m)
uses one-based unit numbers in map order and calls `shotViewFrom:to:board:`
without spending AP. An obstructed shot keeps the board view.

[The Andromeda importer](Tools/andromeda_wip.py) binds an explicit list of
local source tiles to the shared Signal Breach material keys. This branch
removes the four painted swatches and the prior machinery atlas. A normal build here uses procedural stock surfaces and
the existing stock grate material for the service-bay inserts. The local
study uses the imported deck, wall, trim and fixture textures; coolant, wear
masks, signs and actor materials stay native. Emission uses the pack's
individual light maps. Grille cells preserve the GE128 cutout.

This is a private local study, not distribution clearance. No pack image
or derivative belongs in Git, an app bundle, an export or a release. The
importer stages under the Git-ignored, bundle-excluded `Art/LocalWIP/`.
For a later approved simulator test, stage the files into an installed
Signal Breach app's **data** container (not the bundle), then launch the
matching simulator build with the opt-in flag:

```sh
python3 Games/SignalBreach/Tools/andromeda_wip.py --pack ~/Documents/ts_andromeda --simulator "$UDID"
SIMCTL_CHILD_SIGNAL_BREACH_ANDROMEDA_WIP=1 xcrun simctl launch "$UDID" com.corepunch.spacefight.signalbreach
```

Launch a fresh process. With the flag absent, the game never looks in the
data container. Normal device builds omit the selector. An opted-in simulator
with a missing or incomplete pack opens the unavailable page and logs a
staging error rather than showing the old depot look. To revert, relaunch
without the flag to return to the stock procedural surfaces. Run `python3 Games/SignalBreach/Tests/test_andromeda_wip.py`
for the headless staging/manifest contract.

### Private iPhone development install

`make cold-return-device` builds an unsigned private Cold Return variant of **Signal Breach**
(`com.corepunch.spacefight.signalbreach`) in a separate build directory.
The development installer needs a matching Apple Development certificate,
an unexpired profile permitting this bundle ID and iPhone, and the phone
paired with Xcode. Use the iPhone's exact UDID:

```sh
python3 Games/SignalBreach/Tools/install_cold_return.py --device "$UDID" --team "$SIGNING_TEAM"
```

The installer stages the local data, validates and signs the developer package, stages the private data in
the existing app container, then updates the app in place. It never
uninstalls and verifies that app-data directories and the private payload survived the update even if iOS moves the app container. Nothing from the texture pack or bake enters the app bundle.
Opening the installed icon runs the study without a launch argument and
excludes only the private `Library/Andromeda-v1` directory from device backups.
A missing payload or development bundle mismatch shows unavailable, not
Relay 07. The existing Signal Breach icon opens Cold Return while this development
variant is installed. Use `--launch` only when testing should include opening the updated app.

### Cold Return deck

The opt-in now opens **Cold Return**, not a reskin of Relay 07. The
[authored plan](Tools/cold-return.json) defines a stepped, bounded deck:
5.8 m throats lead into wider halls across three separate parallel legs.
The middle leg reverses world-space heading. The two large U landings
connect opposite ends, with open void between the legs everywhere else.
Floor plates, side walls, and transverse wall returns are emitted from
the same footprint; there is no rectangular slab behind the route.
A signed right-hand bypass weaves between amber baffles, with a cooler
main route on the left. Both routes meet at cover before the reactor.
Segmented canopy edges let the camera see down the bypass center.
After the first U-turn, a mandatory 6.25 m bridge crosses the recessed
reactor. Open side wells, cage rails, and a real grated band reveal the
cyan core and under-deck collar. Contact geometry blocks the pit edges;
the renderer does not fill them with a fake floor.
The last approach ends against blue backlight at the marked recovery lift.
The private floor palette distinguishes pressure plates, ribbed intake
decks, a rust-orange bypass, perforated bridge tread, heavy reactor
panels, and framed recovery plates. The lift gets one square-mapped
circular target, not a repeating decal. Floor material seams are
coplanar and independent of collision.
 Andromeda deck plates, recessed alpha-cutout cartridges and
blue/amber practicals are combined with original [wayfinding](Environment/ColdReturn/Signage).
The open camera side and the clear ground routes keep the existing
angled overhead camera and actor scale.
[Floor composition](Tools/cold_return_floor.py) partitions those panels
at bulkhead bays, doors and turn entries. The fixed-aspect trim textures
run with the corridor or transverse cargo lane instead of stretching
across a whole room. Main plate islands, recessed perforated service
channels, and genuine grate openings share one footprint without
overlapping floor faces.


[`cold_return.py`](Tools/cold_return.py) expands the plan into material batches,
fixture locations and collision boxes when the importer runs. The result is
staged with the other local files in app data and is neither baked nor
bundled. Re-run the staging command after a plan change. The simulator
`BreachMode` uses that one plan for `BreachDepot` and `BreachCollision`:
the renderer builds static scene batches; the collision provider supplies
motion/weapon traces, debris contacts and enemy navigation corners to
the existing rules. Cold Return supplies four explicit directed gate planes
and world-space spawn points. The existing linear gate behavior, original
BSP, and default Relay 07 layout stay unchanged.

The staging command also calculates `cold-return-lightmap.png` in the
ignored local study folder. Wall and bridge practicals use the
Andromeda lamp3 blue and amber image pairs, with the original shader's
matched `_blend` masks. [The offline solver](Tools/cold_return_radiosity.py)
uses cosine-weighted finite emitters, box visibility, and one diffuse
transfer from directly lit surface patches. Linear RGB lightmap charts
are attached to the existing mesh UV channel; baked static surfaces use
constant lighting and an independent emission term. Small pipes, rings
and inserts get a single chart sample instead of per-face texels. Lower
intensity scene lights still light moving actors. The display curve adds
a small toe for silhouettes, not an extra bounce. No public game bundle
contains the staged atlas or imported surfaces.

The expanded lighting study includes pressure-bus gantries, a twin intake
compressor, recovery racks, and illuminated service banks along both U-turns.
These installations attach to walls, cover footprints, or overhead.
The open bays also use authored floor zones with framed boundaries, transverse
thresholds, and distinct freight/service/apron surface materials. The plan
compiler uses the same equipment island footprints for visible plinths,
cover, and NPC path corners. Zone skins replace the floor beneath them rather
than overlaying it; room seams stop at the edge of each zone. Their lenses
feed the bake; only a few
additional practicals light actors, and the static-shadow budget is unchanged.
Use `Tools/cold_return_readability.py <stage>` from the game directory to
measure dark-area fractions on the actual baked top faces, by room band and
floor role. It reports linear lightmap bytes rather than screen brightness.

Cold Return's static-world shader also accepts up to six transient lights.
It follows the existing visible tracer (one per discharge), active enemy
bolts, and decaying explosion centers, with two slots reserved when blasts
are active. Lights are converted from the same world-to-view camera
transform as the geometry, use bounded Lambertian falloff, and add to the
non-emissive surface before material modulation. At zero active effects the
multiplier is exactly the baked atlas. This adds no light nodes, shadow
maps or render passes, and does not change the default Relay 07 renderer.

Run `python3 Games/SignalBreach/Tests/test_cold_return.py` to check layout
reachability, both bypass arms, widest-enemy clearances, the extraction
trigger and authored kit geometry. This is a source/data check, not a
simulator visual or play test.
