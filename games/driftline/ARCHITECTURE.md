# Driftline

[DriftlineRegister](game/DriftlineRegister.m) registers [DMode](cgame/DMode.m)
as a local sandbox. [LocalHost](../../sources/app/Host.m) advances the hangar,
flight and market through `step:controls:actions:`. The pack builds on
Kestrel Frontier so ship definitions, capital meshes and flight physics stay
on the shared search path.

## Hangar loop

The player starts on foot in the Drift Station hangar. Six Kestrel hulls sit in
fixed bays from [data/fleet.json](data/fleet.json). Approaching a parked ship
shows its class, speed, turn rate and hold. Confirm boards into the ship
interior: ramp, cargo hold, corridor and helm. The helm launches into
`ShipMove` flight. Slow flight inside the hangar lands back at the helm;
the ramp disembarks beside the parked ship. The hangar rear airlock leads
through a corridor to the trading concourse, cargo bay and raised observation
deck. Other stations use their own dock interiors after a slow approach.
T cycles the five station nav targets in flight. Docking corridors with
glowing beacons lead into each hangar or outpost gate.

[DWorld](cgame/DWorld.m) owns actors, parked craft, sector bodies and the
docked market. Walking uses [sandbox](../../plugins/sandbox/Sandbox.h) hull
slides against `corepunch.bsp` traces, and a third-person over-shoulder
camera follows the pilot on foot before blending into ship flight.
[DPeople](cgame/DPeople.m) loads the recolored Harbor wardrobe rigs in
[data/people](data/people) and poses them with the shared gait helper.
[DRenderer](cgame/DRenderer.m) draws the BSP shell with baked Quake III
lightmaps, separate prop meshes, ships, capitals and crew. [DHUD](cgame/DHUD.m)
shows credits, cargo, the market list, flight nav/radar and the on-foot
zone plus floorplan markers. Ambient freighters, shuttles and patrols fly
the trade lanes in [data/sector.json](data/sector.json).

## Trade

[DTrade](game/DTrade.m) loads [commodities](data/trade/commodities.json),
[economies](data/trade/economies.json) and [stations](data/trade/stations.json).
Each station seeds a market from its economy modifiers. Drift Station is
an industrial hub, Sluice a hydro/refinery port, Cinder a heavy mining yard,
Helix a high-tech lab and Free Port a smuggler haven. The market
lists buy and sell prices against the galactic average, marks cheap or dear
lots, legality badges, and suggests the best one-hop route. Restricted and
illegal goods are contraband at Drift, Sluice, Cinder and Helix; Free Port
trades them openly. The shipyard console sells the six parked hulls and
cargo, thruster and plating upgrades. Concord patrols scan nearby ships that
carry contraband or fly wanted. A completed scan seizes the goods and raises
heat; boost, jettison, a bribe, or a run to Free Port can break the lock.
Wanted heat runs from 0 to 5 using [sandbox heat](../../plugins/sandbox/Sandbox.h).
High heat draws patrol pursuit and closes lawful docks until the bounty is
paid at a security desk, cooled off, or laid low. Each concourse has a
contract terminal with rotating cargo, smuggle, courier, patrol and bounty jobs.
Pirate raiders ambush outer lanes and high-value hauls. The player ship fires
forward cannons; Concord patrols help when heat is below 3 and hunt the player
at 3+. Destroyed raiders and jettisoned cargo leave scoopable canisters.
Hull integrity scales with plating, repairs at the shipyard, and a zero-hull
hit triggers an escape-pod tow to the last safe dock.
Rotating sector events shift one station's prices and stock. The trade
terminal shows the live rumor; lounge brokers give tips from the same
market state, and hangar mechanics comment on hull, cargo and heat.
Shipyards sell hull liveries that persist per ship. A Free Port respray
also drops one or two wanted stars.
H toggles a help, sector and career overlay on foot and in flight.
Tab also toggles it on foot; in flight Tab stays boost. Esc closes the overlay.
Pilot rating runs the classic nine steps from Harmless to Elite. Kills,
bounties, contracts and profitable sales add rating points that persist in
the career save. Rank-ups toast on the HUD, and Competent pilots see
higher-payout Elite board jobs. Lounge brokers and hangar mechanics
comment on a known or Elite rating.
Station interiors add a scanner arch, holo table, cargo loader and bar
counter as separate low-poly props. The scanner lamps turn red while the
pilot is wanted or carrying contraband.
Cinder Drift, an asteroid belt between Cinder Yard and Free Port, holds a
derelict freighter with a pulsing distress beacon, rare salvage canisters and
pirate lurkers. High-speed rock impacts damage the hull.
The ledger keeps credits, owned ships, fitted upgrades, cargo, heat, the
active contract and career stats; boarding another owned hull transfers the
active hold when it fits. Saves write `Application Support/Driftline/save.json`
with the last safe dock. Missing or corrupt saves start a fresh career.
[DMode](cgame/DMode.m) plays [GameAudio](../../sources/audio/Audio.h) cues
and the shared engine/boost loops. Original Driftline clips live in
[audio](audio) and are generated by [build_audio.py](art/build_audio.py).

## Art

[generate_textures.py](art/generate_textures.py) stages Speedy's Andromeda
maps from [resources/ts_andromeda](../../resources/ts_andromeda), using the
same pack layout, flattened filenames, lamp blend maps and 64 texels-per-metre
scale as Signal Breach. Colour and emission files are unmodified copies.
Companion normal, roughness and metalness maps sit beside those copies for
SceneKit PBR. [build_interiors.py](art/build_interiors.py) writes convex
room brushes for walls, floors, ceilings, corridors, ramps, doorways and trim,
compiles them with [q3map2](../../tools/bsp/compile_q3_world.py) into
[maps](maps), including ceiling ribs, pillars, recessed lamps and station
colour moods baked into the RGB lightmaps. Separate OBJ props under
`models/props` cover terminals, contract boards, consoles, crates, cranes,
airlocks, helms, seats and stanchions. [DRenderer](cgame/DRenderer.m) loads
the staged [materials.json](textures/materials.json) bindings and the BSP
world through `corepunch.bsp`, multiplying albedo by those lightmaps while
lamps keep their emission maps. Walking uses the same brush collision, and
the on-foot camera pulls in against walls with `SandboxPullCamera`.
[build_hangar.py](art/build_hangar.py) still writes the legacy hangar OBJ
used only if a BSP fails to load.
[paint_crew.py](art/paint_crew.py) recolors Harbor District character atlases
into flight suits and crew jumpsuits.

## Build

```sh
make macos GAME=driftline
make run-driftline
```
