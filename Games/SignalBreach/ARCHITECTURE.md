# Signal Breach architecture

[BreachMode](Native/BreachMode.m) implements the engine's local game mode.
It loads the depot, advances the Foundation-free [combat rules](Game/BreachRules.m),
and draws the player, enemies, effects and HUD from the resulting game state.
The [game guide](README.md) covers controls, the depot and character assets.

The iOS app icon comes from the [AppIcon asset set](Art/Assets.xcassets/AppIcon.appiconset).
`make ios-simulator GAME=SignalBreach` compiles it into the app's asset catalog
and emits the iPhone icon PNG.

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

[BreachRules](Game/BreachRules.m) assigns the repair carrier at spawn and
creates coins and hearts when robots die. `StepPickups` checks distance and
cover before applying a pickup. `BreachPurchase` uses the same repair and ammo
effects and owns the wallet and eligibility rules.

[BreachPickupArt](Native/BreachPickupArt.m) draws a rotating coin with a stamped
64 × 64 cap texture, an extruded heart and a 64 × 64 repair-carrier paint.
[BreachMonster](Native/BreachMonster.m) uses the existing robot UVs and keeps
the paint on the carrier's skinned instance. [The pause screen tree](UI/screens/breach.json)
binds the wallet and prices from `BreachShopReadoutMake`.

The Signal Breach rules check covers normal and special drops, collection,
empty-wallet rejection and successful ammo and repair purchases.
