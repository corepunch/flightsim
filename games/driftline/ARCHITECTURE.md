# Driftline

[DriftlineRegister](game/DriftlineRegister.m) registers [DMode](cgame/DMode.m)
as a local sandbox. [LocalHost](../../sources/app/Host.m) advances the hangar,
flight and market through `step:controls:actions:`. The pack builds on
Kestrel Frontier so ship definitions, capital meshes and flight physics stay
on the shared search path.

## Hangar loop

The player starts on foot in the station hangar. Six Kestrel hulls sit in
fixed bays from [data/fleet.json](data/fleet.json). Approaching a parked ship
shows its class, speed, turn rate and hold. Confirm boards the nearest ship
and moves the active cargo across if the new hold can take it. Flight uses
`ShipMove` and the inherited ship parameters. The hangar aperture opens toward
−Z; slow flight inside the bay lands and returns the pilot to walking.
Outposts dock when the ship is close and slow. T cycles nav targets in flight.

[DWorld](cgame/DWorld.m) owns actors, parked craft, sector bodies and the
docked market. [DPeople](cgame/DPeople.m) loads the recolored Harbor wardrobe
rigs in [data/people](data/people). [DRenderer](cgame/DRenderer.m) draws the
hangar, ships, capitals and crew. [DHUD](cgame/DHUD.m) shows credits, cargo
and the market list.

## Trade

[DTrade](game/DTrade.m) loads [commodities](data/trade/commodities.json),
[economies](data/trade/economies.json) and [stations](data/trade/stations.json).
Each station seeds a market from its economy modifiers. Drift Station is
industrial, Sluice agricultural, Cinder mining, Helix high-tech and Free Port
anarchy. The market lists local price against the galactic average. The ledger
keeps credits and cargo; boarding another hull transfers the active hold when
it fits. Saves write `Application Support/Driftline/save.json`.

## Art

[generate_textures.py](art/generate_textures.py) stages Speedy's Andromeda
maps from [resources/ts_andromeda](../../resources/ts_andromeda), using the
same pack layout, flattened filenames, lamp blend maps and 64 texels-per-metre
scale as Signal Breach. Colour and emission files are unmodified copies.
Companion normal, roughness and metalness maps sit beside those copies for
SceneKit PBR. [build_hangar.py](art/build_hangar.py) writes `models/HangarBay.obj`.
[DRenderer](cgame/DRenderer.m) loads the staged [materials.json](textures/materials.json)
bindings, clamps lamp and pad maps, and clamps hazard trim on T.
[paint_crew.py](art/paint_crew.py) recolors Harbor District character atlases
into flight suits and crew jumpsuits.

## Build

```sh
make macos GAME=driftline
make run-driftline
```
