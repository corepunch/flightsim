# Driftline

[DriftlineRegister](game/DriftlineRegister.m) registers [DMode](cgame/DMode.m)
as a local sandbox. [LocalHost](../../sources/app/Host.m) advances the hangar,
flight and market through `step:controls:actions:`. The pack builds on
Kestrel Frontier so ship definitions, capital meshes and flight physics stay
on the shared search path.

## Hangar loop

The player starts on foot in the Drift Station hangar. Six of the ten
Kestrel fits in [data/fleet.json](data/fleet.json) have Drift bay markings.
[data/hangars.json](data/hangars.json) places every physical ship. Approaching a parked ship
shows its class, speed, turn rate and hold. Confirm boards into the ship
interior: ramp, cargo hold, corridor and helm. The helm launches into
`ShipMove` flight. Slow flight inside the hangar lands back at the helm;
the ramp disembarks beside the parked ship. The hangar rear airlock leads
through a corridor to the trading concourse, cargo bay and raised observation
deck. Four [service bays](art/station_service_bay.py) line the solid spans
on either side of the junction. Their [lower pipes](../../tools/art/service_bay.py)
also appear in Signal Breach. The [station cook](art/STATION_GEOMETRY.md#airlock-services)
bakes the fixtures, lights and collision into Drift Station.
[WorldPipeEffects](../../sources/world/WorldPipeEffects.m) uses the sill
placements to shade the pipe runs and polished unions in the original BSP.
The louvres occlude the recessed light. Steam shares the lifetime of the loaded
interior and follows the station clock.
Other stations use their own dock interiors after a slow approach.
T cycles the five stations, asteroid belt and wreck in flight. Docking corridors with
glowing beacons lead into each hangar or outpost gate.

[DWorld](cgame/DWorld.m) owns actors, parked craft, sector bodies and the
docked market. Walking uses [sandbox](../../plugins/sandbox/Sandbox.h) hull
slides against `corepunch.bsp` traces, and a third-person over-shoulder
camera follows the pilot on foot before blending into ship flight.
[DPeople](cgame/DPeople.m) loads the recolored Harbor wardrobe rigs in
[data/people](data/people) and poses them with the shared gait helper.
[DRenderer](cgame/DRenderer.m) draws the BSP shell with baked Quake III
lightmaps, separate prop meshes, ships, capitals and crew. The inherited
`corepunch.space` provider supplies the same infinite procedural stars, sun,
nebula and ringed planet as Kestrel. The local view rotates that one sky by the
inverse physical sector/port or cabin frame; translating the camera cannot
shift its celestial directions. Opaque BSP and props still occlude it, and
Driftline does not attach the sky's global environment probe, speed dust or
HDR pipeline over existing baked interior lighting. [DHUD](cgame/DHUD.m)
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
lots, legality badges, and suggests the best one-hop route based on remaining
space, cash and live stock. The 1 t, 5 t and MAX order previews use the same
purchase limits. Sales use the available inventory and ledger limits.
Each batch is a single transaction with per-unit FIFO receipts. Restricted and
illegal goods are contraband at Drift, Sluice, Cinder and Helix; Free Port
trades them openly. The shipyard compares all ten models with the active
ship and sells local stock. Its refit page offers cargo, thruster and plating
upgrades, repairs and paint. G targets the listed station of a remote
dealer or owned hull unless a bounty has navigation priority.
Concord patrols scan nearby ships that
carry contraband or fly wanted. A completed scan seizes the goods and raises
heat; boost, jettison, a bribe, or a run to Free Port can break the lock.
Wanted heat runs from 0 to 5 using [sandbox heat](../../plugins/sandbox/Sandbox.h).
High heat draws patrol pursuit and closes lawful docks until the bounty is
paid at a security desk, cooled off, or laid low. Each concourse has a
contract terminal with rotating cargo, smuggle, courier, patrol and bounty jobs.
Pirate raiders ambush outer lanes and high-value hauls. Each fit in
[fleet.json](data/fleet.json) has a validated weapon. [DWeapons](cgame/DWeapons.m)
computes the spread for each pellet. One trigger interval covers the full
salvo. Concord patrols help when heat is below 3 and hunt the player
at 3+. Destroyed raiders and jettisoned cargo leave scoopable canisters.
Hull integrity scales with plating, repairs at the shipyard, and a zero-hull
hit triggers an escape-pod tow to the last safe dock.

Stations belong to Concord, the Miners’ Union or the Syndicate.
`DTrade` saves `factionReputation` in the range −100 to +100 and applies
one percent per five points when generating offers. The accepted reward
is fixed. Jobs, crime, piracy and depleted seams change standing.
Old saves start neutral. Heat and the pilot rating remain independent.

V switches Space between the fit's gun and a targeted utility beam.
`DWorld` checks aim, obstruction, speed and distance before advancing
the hold timer. Mining consumes one unit only after the cargo ledger
accepts it at zero acquisition cost. The sector defines commodity and
tonnage cycles for the 22 rocks. `oreRemaining` saves changed seams by
rock ID. Each completed seam awards two Union points once per career.
The wreck gang has a 90-second respawn delay.

On foot, a two-second hold on a dealer hull uses the boarding resolver.
Theft and in-flight boarding both use the same per-model ownership limit,
capacity check and FIFO transfer as purchases. A player hit leaving a
non-contract raider at half hull or below disables its drive. Patrol shots
do regular damage. Transporting aboard retains the raider's damage fraction,
retires the encounter without loot or kill credit and adds a physical
`prize/<fit>` instance. The old ship goes to the nearest compatible berth
with room for a visiting ship. The prize retains the old launch checkpoint.
If recovery cannot be arranged, both ships stay where they are.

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
### Real hangar inventory and berth transfers

`data/hangars.json` is the authoritative station-local Y-up metre registry.
Six original Drift parking pads contain flyable ships, and each satellite
has two dealer hulls and two open visitor pads. The outer west pads at
Sluice, Cinder, Helix and Free Port carry Rook, Talon, Shrike and Omen
(`strix` in the inherited catalogue), respectively. The
rear Drift pads keep their original art but place the active hull just
inside the real unobstructed area (the east pad used to overlap machinery).
The authored slots accept only the explicitly certified actual hull fits.

Each craft has a stable physical instance ID, fit ID, current station and
slot. The career ledger still owns one hull per fit, but the owner ID is
bound to the actual purchased unit; a duplicate dealership example at a
different station is not that owned unit. A local shipyard cannot buy a
remote example or switch/teleport an unavailable owned hull. The unowned
stock and owned hulls share the same actual inherited ship assets, not
decorative proxies. Their material instances, visibility and walk/flight
collision are independent. Select a nearby hull, buy through the ordinary
shipyard service if necessary, then board the real local owned hull.

Docking and launch use the real physics-driven aperture checks. Once a
pilot reaches the low-speed docking window, the station tug lifts the
ship into the clear high lane, turning on the lift when space permits.
Tangential arcs connect horizontal aisles, so the hull points along its
travel and turns under its physical speed/slew limits. Tight corners use
a collision-certified pivot instead. The tug aligns and lowers at a free compatible slot.
If a wall prevents a turn over the pad, the tug moves just far enough
toward the spine to rotate safely; open pads turn in place. A launch starts at
that exact physical parked pose and continuously travels to the existing
inner release point before control returns to the player. Every translation
and rotation is certified against the actual Q3 solid BSP and the other
parked hulls, then checked while moving; a full or obstructed berth is
refused before charging admission, never repaired by a teleport. The
player can approach the real hull on foot without passing through its
physical envelope. Stations and the cabin still use the existing
separate scene transitions, including the authored outpost airlock.

Hull capacity is the inherited authored ship definition in Driftline's
hundred-point units, rather than a constant 100 for every spacecraft.
Legacy hull values preserve their damage percentage; saved fittings
are loaded before hull clamping. The armour reduction uses the actual
upgrade relative to that hull's own base, not its capacity twice.

Hostile sector ships retain real motion while the pilot shops or walks
inside a station. They disengage onto their own geometry-constrained
local loiter routes, reacquiring the pilot only within their sensor range
after launch. This avoids frozen pirate ambushes camping the exact
departure path. Nearby pirate craft maneuver with a finite lateral offset
instead of continuously steering into another craft's center. Real hull
contact resolves only inward relative normal velocity, so glancing contacts
preserve tangential motion. Head-on impacts, rock damage and actual physical
mooring collision remain active during normal flight.

Walking residents and the local pilot use reciprocal horizontal contact at
.70m center separation (two .32m footprints and .06m clearance), with real
vertical overlap. The player's BSP/parked-ship slide loop now resolves the
earliest continuous resident contact using its tangent rather than passing
through a stationary crew member; nearby work posts remain approachable and
floor-separated actors do not collide. An already-overlapping legacy pose
can move out normally, never warp or get trapped. The native contact witness
uses an actual lounge route, held input and broker interaction. Tour also
exercises two paid legal trading legs plus reload with stock starting credits
for each of the four physical outposts.

The `fleetWorld` v2 save field records instance ownership and
slot/station locations; the active hull's in-flight checkpoint is its
last safe current pad, never a station-centre pose. When loading v1, only
dealers marked `stockSince: 2` get new placements. A visitor occupying such
a pad takes a free compatible pad at that same station. Duplicate saved
placements and missing existing instances are rejected. Earlier saves without
that field migrate the old catalogue-owned hulls and active last dock
onto real free pads while preserving the original ledger. Malformed
current placement packets do not silently become legacy relocations.
Only owned IDs matching the sector's `raiderFits` list can add prize
instances during restore. Their saved pads follow the same uniqueness,
fit and active dock checks as dealer hulls.

`tests/test_parking_slots.py` independently traces all permitted fit/slot
combinations in the shipping compiled maps; native Portal and Outpost
witnesses check actual moving hull/door collision, and Career/Fleet
witnesses check real player input, payments, stock and saved ownership.
The Fleet witness with `WITNESS_ARGS=--fleet-only` exercises the ship meshes
and HUD in Metal without drawing the station or writing frames. The full
Fleet capture includes station scenery and requires the private pack and bakes.

[DMode](cgame/DMode.m) plays [GameAudio](../../sources/audio/Audio.h) cues
and the shared engine/boost loops. Original Driftline clips live in
[audio](audio) and are generated by [build_audio.py](art/build_audio.py).

## Art

Driftline and Signal Breach share one verified `ts_andromeda` surface pack.
The bundle phase stages `industrial-surfaces/materials.json` from the private
cache. Authoring, builds and captures require that pack and matching bakes.
The shader roles remain stable identifiers. Missing inputs stop staging.

## Build

```sh
make macos GAME=driftline
make run-driftline
```

See [station geometry](art/STATION_GEOMETRY.md) for private authoring and build details. Keep originals, bakes and captures out of Git.


### Conversations with station crews

Actual authored shift assignments supply the task identifier independently of
appearance. Existing broker and mechanic behavior still exposes the live
market/ship context. Other staff have short, localized briefings linked to
their real work and current station rooms; no fictional service or ledger
reward is silently introduced. Their optional interaction requires a nearby,
faced, visible actor on the same overlapping walk floor. The actual compiled
BSP and local parked hull volumes block conversation across walls/ships.
Existing terminal and boarding priorities remain stronger than ordinary crew
talk; prompt and Confirm resolve the same actual interaction. The dedicated
native witness walks to three distinct working roles, around the actual
scanner partition, and into real market service while also facing its clerk.

### Sector bounty encounter lifecycle

Each live bounty raider carries the exact active contract ID, independent of
its display callsign. A safe-dock career save includes its real checkpoint
position, remaining hull and patrol waypoint; the local circuit is stable for
that contract ID. Legacy active bounties recreate
the target at the authored waypoint. Cancellation or expiry retires the
encounter when docked; a flying player never observes a disappearing raider.
Only a player-attributed final hit earns a kill, rating or paid bounty. A patrol
that defeats the marked target first closes the contract with no reward. Bounty
payments use the same bounded trade ledger; they cannot be claimed at the
bulletin board with a stale waypoint flag.

The permanent native `BountyWitness` runs an actual stock buyer's ordinary
walk, board, launch and full live-player hunt, plus an ordinary no-fire flight
in which an existing lawful patrol defeats a full-health target first. It
also isolates checkpoint/expiry/repeated-callsign and projectile attribution
component checks; controlled component setup is not a continuous playthrough.

### Optional direct shadows from baked fixtures

IBSP's total baked RGB remains the static source of illumination. For a selected
authored spotlight, an ordinary `build_interiors.py --world freeport` cook
also runs the exact Q3 geometry through a one-spot, zero-bounce light pass and a
no-light control. `tools/bsp/extract_direct_spot.py` accepts only validated
original face identities and unambiguous integral remaps of the original
lightmap charts, and stores the positive direct term as sparse RGB luxels.
A map-specific `*.direct.json` pins the exact BSP and source world digest.
Missing, stale, unsupported or malformed channels leave ordinary baked rendering
unchanged. The actual Freeport docking spotlight declares its authoring intent
with `cast_actor_shadow=True`; its index follows that authored light instead of
being hardcoded in the cook. `--direct-fixture INDEX` overrides it only for a
controlled single-world bake. Successful cooks generate the matching channel
before publishing the BSP, and a failed extraction preserves existing outputs.
An unmarked world does not retain an old experimental cooked channel. No data
from a previous light bake may be applied to a different BSP.

The world renderer publishes the optional direct channel via
`WorldBakedDirectLightingV1`. Its standard Lambert forward pass reconstructs
only that contribution (cancelling the already-baked incident cosine), while
all remaining baked light is preserved. The real live actor meshes are the
shadow casters; the bounded source follows the original fixture, not the player.
No direct light is added to emissive, unrelated or already nonmatte surfaces.
The local pass reserves SceneKit category bit 12 only while active. It accepts
only actual Constant-shaded caster materials; a future PBR actor, foreign
geometry/category owner (including broad geometry masks), explicit light on
that bit, or an externally replaced receiver material disables the whole
optional fixture. Ordinary default all-category lights are safely isolated and
then restored without stealing another category.
Version 1 supports one selected spotlight with opaque matte atlas receivers;
Freeport's authored docking spotlight is the initial certified example. The helper
is inactive if no live caster can intersect its finite cone, and restores the
original materials, categories and lights on exit. Other fixtures remain
ordinary baked lighting, not a fabricated general shadow approximation.

The extractor requires the real `world.srf` surface metadata produced by the
same Q3 BSP stage. To re-light a previously compiled exact BSP, reconstruct that
stage with the identical authored input and compiler, verify physical geometry
and visibility, then pair its surface metadata with the existing final BSP.

Tests: `python3 -m unittest discover -s tools/bsp -p test_extract_direct_spot.py`
and `python3 games/driftline/tests/test_direct_fixture_authoring.py`.
The actual native `games/driftline/tests/DirectFixtureWitness.mk` checks the
pinned BSP and malformed-channel rejection with `WITNESS_ARGS=--data-only`.
For the moving and stationary live shadow proof, stage a verified stock crew
runtime or explicitly select the existing owner-local pack as in the other
native character witnesses; the test refuses a placeholder cast. The optional
`--timing` witness records matched native Metal ABBA samples, not a platform
FPS claim.

### Physical sector traffic

Actual ambient and pursuing mobile ships share a swept sphere contact path
using the existing live NPC body bounds, the original authored ambient station
exclusion spheres, and the previous finite station collision volumes. Player
pursuit and the existing player-facing collision are preserved; no new
player-avoidance force or expanded static landmark collision is introduced.
The authored path still decides each transport's destination. Nearby real
neighbours provide predictive course deflection, with reciprocal rightward
passing for head-on traffic. Incoming normal velocity is removed at first
contact; tangent/outward motion remains free. Lawful patrols now maintain a
separation based on both hull radii instead of flying into the target centre.
A defeated raider has no invisible collision sphere. The permanent native
traffic witness checks all eight real routes over 240s; actual ordinary bounty
player/no-fire patrol routes retain their complete ledger and reload checks.

### Continuous contracts, customs and wreck salvage

A completed inspection (paid bribe or actual confiscation) closes only its
continuous detection opportunity. Leaving radar/corridor detection or entering
a real interior clears that local receipt. A new lawful approach is checked
normally; no persistent immunity. The confiscation fine is calculated from
the seized amount before its FIFO cargo receipt is removed. A mandatory scan
penalty collects at most available credits; any unpaid remainder increases the
existing outstanding bounty under the same cooling, security and rescue rules.
Voluntary bribes or lawful docking admission still require full funds. Bounty
addition and lawful clearance arithmetic saturate rather than wrapping around.
Customs fees are cash expenditures, distinguished from the commodity margin.

The fixed wreck canisters are authored outside the actual collision envelope
of the derelict and seeded asteroid bodies, without changing collision or scoop
radii, pirate behaviour, cargo capacity or the established replenishment on
real landing. The permanent native ContractTour witness uses seven fresh stock
careers and ordinary walking, finite gate, market, flight and service inputs:
courier delivery then an actual Freeport repair and thruster fit, marked patrol
and return, confiscation and actual security clearance, a separately paid
outbound/inbound smuggling delivery, legal wreck salvage with a real flyby,
escape and sale, an insufficient-credit confiscation and refused unpaid
clearance, and a real no-fire loss checked against the escape pod's actual
return berth, cargo/fee receipt, restored hull and cold checkpoint reload.
Independent controlled boundary fixtures check wanted-only fees and saturation.
It checks all three real pickup envelopes and preserves the existing native
Career witness (including the separate controlled jettison and FIFO fixtures).
