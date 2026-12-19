# Signal Breach architecture

[LocalHost](../../sources/app/Host.m) starts [BreachMode](Native/BreachMode.m)
through [SignalBreachRegister](Game/SignalBreachRegister.m).
`BreachMode` loads the depot, advances the Foundation-free [combat rules](Game/BreachRules.m),
and draws the player, enemies, effects and HUD from the resulting game state.
The [game guide](README.md) covers controls, the depot and character assets.

The iOS app icon comes from the [AppIcon asset set](Art/Assets.xcassets/AppIcon.appiconset).
`make ios-simulator GAME=signal-breach` compiles it into the app's asset catalog
and emits the iPhone icon PNG.

## Marine studies

[`model()`](Art/marines/marines.py) creates standalone suit studies with
the [robot USDZ exporter](Tools/enemy_mesh.py). Each suit has one 256 × 256
diffuse atlas and 15 rigid joints. [`review()`](Art/marines/review.py) imports
the exports into Blender for matching front, overhead and wireframe views.
The game continues to load the [animated soldier](Models/README.md#usdz-export-for-the-soldier).

## Depot service fixtures

The [BSP plugin](../../plugins/bsp) is linked through [game.json](game.json).
`BreachMode` resolves that manifest’s `providers.world` entry as `WorldLoaderV1`.
It passes the returned asset’s collision interface to `BreachCollision` and
the asset to `BreachDepot` for rendering with the game’s materials.

`-[BreachDepot initWithWorld:]` attaches the
[service bays](Native/BreachDepotServices.m) beside the bundled BSP geometry
using [wall placements](Environment/service-bays.json) in game metres. The
fixtures use the depot's existing lights and have no shadow casters or
collision. `BreachDepotMesh` batches the inset atlas faces, swept conduits
and fittings by material per bay. They are not part of the BSP bake.

`python3 games/signal-breach/Tests/test_service_bays.py` checks the mounting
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
- [Input](../../sources/input/InputIOS.m) builds the single-stick virtual
  controller for this mode. `BreachMode` maps Shoot, target swap, reload,
  weapon cycle and movement to `BreachInput`.

Run `make -f tools/UnitChecks.mk check-breach-rules` for lock selection,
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
