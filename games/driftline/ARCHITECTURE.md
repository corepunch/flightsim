# Driftline

[DriftlineRegister](game/DriftlineRegister.m) registers [DMode](cgame/DMode.m)
as a local sandbox. [LocalHost](../../sources/app/Host.m) advances the hangar,
flight and market through `step:controls:actions:`. The pack builds on
Kestrel Frontier so ship definitions, capital meshes and flight physics stay
on the shared search path.

## Hangar loop

The player starts on foot in the station hangar. Six Kestrel hulls sit in
fixed bays from [data/fleet.json](data/fleet.json). Confirm boards the nearest
parked ship. Flight uses `ShipMove` and the inherited ship parameters. The
hangar aperture opens toward −Z; slow flight inside the bay lands and returns
the pilot to walking. Outposts dock when the ship is close and slow.

[DWorld](cgame/DWorld.m) owns actors, parked craft, sector bodies and the
docked market. [DPeople](cgame/DPeople.m) loads the recolored Harbor wardrobe
rigs in [data/people](data/people). [DRenderer](cgame/DRenderer.m) draws the
hangar, ships, capitals and crew. [DHUD](cgame/DHUD.m) shows credits, cargo
and the market list.

## Trade

[DTrade](game/DTrade.m) loads [commodities](data/trade/commodities.json),
[economies](data/trade/economies.json) and [stations](data/trade/stations.json).
Each station seeds a market from its economy modifiers. The ledger keeps
credits and a separate hold per ship. Saves write
`Application Support/Driftline/save.json`.

## Art

[generate_textures.py](art/generate_textures.py) writes the hangar maps.
[build_hangar.py](art/build_hangar.py) writes `models/HangarBay.obj`.
[paint_crew.py](art/paint_crew.py) recolors Harbor District character atlases
into flight suits and crew jumpsuits.

## Build

```sh
make macos GAME=driftline
make run-driftline
```
