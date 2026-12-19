# Signal Breach architecture

[BreachMode](Native/BreachMode.m) implements the engine's local game mode.
It loads the depot, advances the Foundation-free [combat rules](Game/BreachRules.m),
and draws the player, enemies, effects and HUD from the resulting game state.
The [game guide](README.md) covers controls, the depot and character assets.

The iOS app icon comes from the [AppIcon asset set](Art/Assets.xcassets/AppIcon.appiconset).
`make ios-simulator GAME=SignalBreach` compiles it into the app's asset catalog
and emits the iPhone icon PNG.

## Tactics prototype

[Mode registration](Game/SignalBreachRegister.m) defaults the prototype branch
to [BreachTacticsMode](Native/BreachTacticsMode.m). Both modes use the native
host and the same bundle; the real-time path is retained under the
`--breach-realtime` launch argument. The private Cold Return work is not a
dependency of this branch.

[The grid rules](Game/BreachTactics.m) are the sole owner of the authored
10 × 10 × 2 map, occupancy, tile AP cost, line of sight, low cover, and turn order.
Coordinates carry their deck. Void cannot be entered. The explicit pair of
lift cells is the only link between decks, at a cost of 1 AP when the other
landing is free. Sight never projects through a deck. The platform and
occupant follow the resolved vertical segment; there is no real-time elevator
timer or independent rendering-only route.
The UI queries the same path search for reachability and previews; committed
player movement follows the returned cell path. Robot turns report the exact
paths and attacks in simulation order, so the presentation does not tween a
straight line through walls. Cover reduces shot damage; full walls block
sight. The UI derives board geometry and touch selection from the same
integer coordinates and projects the visible squares through the current
camera. [The overlay's screen tree](UI/screens/breach-tactics.json) owns the
toolbar; the mode uses the pointer path without activating flight controls.

[Soldier assets](Models/TACTICS-SOLDIER.md) reuse the robot mesh/UV pipeline
and shared Breach actor loader. The unarmed Mixamo idle and walk stow the
weapon; an original short recoil supplies the attack clip. The mission uses
the existing original depot material set, not any Cold Return study textures.

Run `make -f Tools/UnitChecks.mk check-breach-tactics` for the map, AP,
cover and sight, all mission endings, and enemy playback parity, including a
robot lift ride. For replayable app captures use `--breach-tactics-preview-lift`
to preview a legal route across the decks or `--breach-tactics-demo-lift` to
issue that same order.

## Depot service fixtures

`-[BreachDepot initWithBSPFile:]` attaches the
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
