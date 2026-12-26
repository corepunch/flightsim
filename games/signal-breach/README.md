# Signal Breach

**[Enemy and weapon balance → config/balance.json](config/balance.json)** is the single source for the squad's HP/AP, pulse rifle cost/damage/timing, creature stats/footprints/rig IDs, and contact timing. Edit the JSON, run `python3 games/signal-breach/tools/compile_balance.py`, then `python3 games/signal-breach/tests/test_balance.py` from the repository root. See [combat authoring](ARCHITECTURE.md#combat-balance-and-attack-families) for what is implemented.


Lead four marines in turn-based combat. Keep the red corporal alive.
Any marine can cross a checkpoint. Pass the gates in order and finish
a move on the extraction lift. The iPhone game runs in portrait.

In **Cold Return**, lead the squad from the airlock across the reactor
bridge to the lift, past twelve venom-spitting Sentry beetles.

In **Dead Freight** (mission 03), read the manifest, muster two living marines at
the loading crane and board the tug. Once a marine reaches the console, use
**Use console · 1 AP**; passing it does not collect the information. Beware of
the squat amber-marked duct mouths. Finite, authored arrivals can't act
immediately. The first Skitter is frailer and shorter-ranged than
the Sentry; taking the open transfer lane trades speed for exposure.

- Select a marine on the board or tap its portrait on the left to pan
  smoothly to it. Tap the same portrait again to recenter after panning.
  Each gold square below the portrait is one available action point.
  The gold ring marks the selected marine. Its arrow shows which way the
  marine faces while stationary.
  Short arcs show which way other units face. Marines have blue-grey
  arcs and enemies have muted red arcs.
  Each marine starts a turn with four action points. A step costs one point
  in any of eight directions. Both sides of a diagonal must be clear.
- The squad shares vision. Unexplored areas are dark. Places you've seen
  turn dim blue when nobody can see them. Beetles disappear into the fog,
  but your next objective stays marked.
- Tap a destination to preview the route. Numbers show the points left
  after moving. The cyan pointer shows the planned facing at the destination.
  Hold until the eight-way dial opens. Release to keep the highlighted
  direction or drag to a different segment and release when it turns gold.
- Tap a beetle to preview a shot, then tap it again or choose **Fire**.
  You can also hold and release on a target. A shot costs two points.
  Marines and Sentries can shoot as far as they can see; other creatures have role-specific ranges. Check the hit percentage
  before firing a long shot.
- Stand next to low cover on the side away from the shooter to halve
  incoming damage. Tall cabinets block sight. Beetles start advancing
  when they can reach a firing position in two turns.
- Drag to pan, pinch to zoom and twist to orbit. Choose **End turn** at bottom right to
  let the swarm act and refresh the squad’s points.

## Build and play

Use the [verified Andromeda pack](../../tools/art/INDUSTRIAL_PROFILES.md)
for private map reviews. The authored working surfaces are available only in
that profile. Public CI checks the independently distributable package.

From the repository root, run `make macos GAME=signal-breach` or
`make ios-simulator GAME=signal-breach`. Cold Return, its lightmaps, the
tactical board and the industrial materials are in the app on first launch.
No simulator container, private texture pack or external level download is needed.
`make ios-device GAME=signal-breach` builds an unsigned device bundle.
For an authorized development install use the normal signed `make iphone
GAME=signal-breach DEVICE="<iPhone name or UDID>"` workflow.

## Recook the battlefield

Edit [the authored deck](tools/cold-return.json) and recook both outputs together.
Install Python 3, Pillow and a q3map2 executable (tested with NetRadiant-custom
2.5.17n). The compiler is a development tool, not a game dependency.

```sh
python3 games/signal-breach/tools/cook_cold_return_bsp.py --q3map2 /path/to/q3map2
python3 -B -m unittest discover -s games/signal-breach/tests
```

The shipping outputs in `environment/cold-return/` are `cold-return.bsp`
and `battlefield.json`. To inspect the intermediate Radiant map, shaders,
ASE, portal and light compiler outputs, add `--work /tmp/cold-return-cook`.
Do not commit intermediate data or any third-party study pack.

## Second mission: Perihelion Relay

The original orbital station is independently authored in
[perihelion-relay.json](tools/perihelion-relay.json). It has a connected
ring with four radial bridges and central control platform, four ordered
checkpoints, real waist-level cover and large lower reactor apertures.
Four squad members face four simultaneously active defenders (one at each
checkpoint); all twelve authored encounter positions are retained for future
mission variation. The unchanged native combat rules make the open ring rather
difficult with eight or twelve active enemies; legitimate tactical play was
checked over independent deterministic seeds before settling the first mission.
The curved annular hull, lower rotor/maintenance tier and exterior telemetry
spire are editable Scener prefabs baked into one Q3 world, not a second map
or a set of runtime props. Only the single actual primary deck is playable.
The optional neutral `sky` package reuses Kestrel/Driftline’s procedural
planet/star renderer without importing Flight, ships or campaign packages. The authored orbital
bake uses Q3 vertex RGB for actual static equipment and Scener meshes; broad
structural floors, panels and trims retain baked lightmaps. A low warm exterior
key aligns with the rotated shared procedural sun, while localized cyan and
amber fixtures and four radiosity bounces preserve the interior variations.
The original Cold Return cook and lightmapping remain byte-compatible.
Perihelion’s planet is oriented below the orbital ring; its sky is real
background geometry outside the tactical fog and BSP collision. Cold Return
continues to use its original background without allocating a sky.

Cook the new world separately with the same BSP provider and no third-party art:

```sh
python3 games/signal-breach/tools/cook_perihelion_relay_bsp.py \
  --q3map2 /path/to/q3map2 --scener /path/to/scener
COLD_RETURN_SCENER=/path/to/scener python3 -B games/signal-breach/tests/test_perihelion_relay.py
python3 -B games/signal-breach/tests/test_perihelion_playability.py
python3 -B games/signal-breach/tests/test_perihelion_bsp.py
python3 -B games/signal-breach/tests/test_perihelion_sight.py
make -f games/signal-breach/tests/BSPChecks.mk check-perihelion-bsp-native GAME=signal-breach
```

For a build-only host, pass `--scener-exports /path/to/verified/exports` in
place of `--scener`. The original canonical OBJ/MTL and source `.blk` SHA-256
receipt are all mandatory; the same topology, mount, UV and light checks run.

The compiled `environment/perihelion-relay/` contains the exact BSP, a
SHA-256-pinned matching sidecar, original wall signage and scoped original
material extension. The paired sidecar binds all 33 actual albedo/emission
role images; the [final bake receipt](docs/perihelion-bake-receipt.json)
records all 57 actual Q3 texture/shader inputs, compiler and geometry hashes,
7 genuine lightmap pages, 310 PVS clusters, and independent physical/sight
checks for the final 4-bounce world. No authored world texture exceeds 512
texels; the original new deck and trim roles are 256 or smaller. It does not
replace Cold Return. `environment/levels.json` lists both mission identifiers; the
launcher deliberately presents only complete compiled pairs. Choose **Missions**
before making the first move or once an encounter ends. Native Mac testing can
select the new level directly with `--breach-level perihelion-relay`. An invalid
explicit selection reports failure rather than substituting another map.

## Implementation

See [tactical orders](ARCHITECTURE.md#tactical-orders) for the rules and
checks, [squad armor](docs/TACTICS-SOLDIER.md) for marine animation and
the [enemy lineup](models/README.md#enemy-lineup) for enemy rigs.

## Dead Freight authoring and checks

Select **Missions → 03 · Dead Freight**, or launch Signal Breach with
`--breach-level freight-transfer`. Floors, cargo, the crane and the open duct
mouths are part of the compiled Quake III map. Set pieces, their combat cover
and navigable cells are generated from the same plan.

```sh
python3 games/signal-breach/tools/cook_campaign.py --q3map2 /path/to/q3map2 freight-transfer
python3 games/signal-breach/tests/test_campaign_geometry.py
python3 games/signal-breach/tests/test_campaign.py --seeds 24
make -f games/signal-breach/tests/BSPChecks.mk GAME=signal-breach check-campaign-bsp-native
```

See the [iteration log](docs/dead-freight-review.md) for what was actually
seen and tested, as opposed to target human playtime.

## Thermal Debt authoring and checks

Select **Missions → 04 · Thermal Debt**, or run `--breach-level thermal-plant`.
Read the cold feed, secure the large Titan, muster the living squad at return
control, then evacuate. The deck is a genuine stepped plant: cold-control
gallery 1.20 m high, 0.60 m return terrace, lower furnace and service route,
physical stairs across different floor materials and recessed machinery wells.
A Titan uses a real 2×2 square and contact attack; large creatures cannot
squeeze into narrow ducts or across mixed-height stair shoulders.

```sh
python3 games/signal-breach/tools/cook_campaign.py --q3map2 /path/to/q3map2 thermal-plant
python3 games/signal-breach/tests/test_elevation_rules.py
python3 games/signal-breach/tests/test_campaign_geometry.py
python3 games/signal-breach/tests/test_thermal_clearance.py
python3 games/signal-breach/tests/test_campaign.py thermal-plant --seeds 32
make -f games/signal-breach/tests/BSPChecks.mk GAME=signal-breach check-campaign-bsp-native
```

See the [terraced plant review](docs/thermal-debt-review.md). Only levels with
completed paired BSP and battlefield data enter the mission chooser.

## The Sump authoring and checks

Select **Missions → 05 · The Sump**, or run `--breach-level flooded-maintenance`.
Prime the west intake, crew the elevated filter relay together, restart the
east gauge, clear the heavy dewatering guard, prime the return pump and reach
the actual dry lock. Unlike the furnace plant, two recessed wet wells divide
this map into connected dry service rooms, upper filter galleries and a lower
inspection spine. The two well landmarks have different actual hydraulic meshes.
The dry return bypass is a permanently open physical threshold, not a fictional
moving gate. The three 0/.6/1.2m elevations and physical trim/treads share the
existing supported-grid, collision and rendering stack.

The single original 128² water diffuse is a scoped, hash-pinned procedural
extension of the existing industrial library. Public packages reuse common textures.
[Private working builds](../../tools/art/INDUSTRIAL_PROFILES.md) use the
verified Andromeda pack for every deck, including the reservoir surfaces.

```sh
python3 games/signal-breach/tools/build_sump_water.py
python3 games/signal-breach/tools/cook_campaign.py --q3map2 /path/to/q3map2 flooded-maintenance
python3 games/signal-breach/tests/test_sump.py
python3 games/signal-breach/tests/test_campaign_geometry.py
python3 games/signal-breach/tests/test_campaign_sign_mounts.py
python3 games/signal-breach/tests/test_campaign.py flooded-maintenance --seeds 32
make -f games/signal-breach/tests/BSPChecks.mk GAME=signal-breach check-campaign-bsp-native
```

The [Sump review](docs/the-sump-review.md) records real screenshot-led
iterations, actual geometry checks and complete portable/native play
qualification separately from the estimated human playtime.

## Quarantine Ward authoring and checks

Select **Missions → 06 · Quarantine Ward**, or run `--breach-level quarantine-infirmary`.
Restore triage and isolation, clear the charged Prism in observation, muster at
surgery, restore emergency power and reach the physical decontamination exit.
The clean wards, darker utility/PPE areas, lower examination alcove next to the
raised observation deck, and operating theatre use one actual BSP and a single
logical 1.5 m grid with physical 0/.6/1.2 m heights. Medical beds, scan gantries,
privacy partitions, operating lamp and power banks are baked vertex-lit meshes.
The four 128² clinical textures are original procedural scoped extensions of
the existing common surface pack, not external photographs or donor assets.

Prism is a stationary charged ranged species: it visibly locks an exact cell
for its next turn with four distinct red warning corners, and the player can step aside. It cannot retarget. The
ordinary acceptance player explicitly takes a real permitted step away from
a visible marked square and ends that response turn, verifying that the living
Prism cancels the exact lock without issuing an attack. No balancing data or
existing mission roster is changed.

```sh
python3 games/signal-breach/tools/build_infirmary_surfaces.py
python3 games/signal-breach/tools/cook_campaign.py --q3map2 /path/to/q3map2 quarantine-infirmary
python3 games/signal-breach/tests/test_infirmary.py
python3 games/signal-breach/tests/test_campaign.py quarantine-infirmary --seeds 32
make -f games/signal-breach/tests/BSPChecks.mk GAME=signal-breach check-campaign-bsp-native
```
See [clinical art and actual replay review](docs/quarantine-ward-review.md).

## The Archive authoring and checks

Select **Missions → 07 · The Archive**, or run `--breach-level memory-archive`.
Recover the index, secure the raised memory vault of its stationary charged
guard, retrieve the cold backup, clear the actual 2×2 melee guard, muster at
courier dispatch and reach the physical escape lock. The 52×46 single logical
board has true 0/.6/1.2m floors and a separately traversable recessed cold
inspection aisle; neither route uses a special renderer or fake stacked floor.
Fitted modular server racks use original tiny diffuse textures with static
vertex lighting instead of thousands of detail polygons. Shared palette and
all earlier packages remain unchanged.

```sh
python3 games/signal-breach/tools/build_archive_surfaces.py
python3 games/signal-breach/tools/cook_campaign.py --q3map2 /path/to/q3map2 memory-archive
python3 games/signal-breach/tests/test_archive.py
python3 games/signal-breach/tests/test_campaign.py memory-archive --seeds 32
python3 games/signal-breach/tests/test_campaign.py memory-archive --archive-cold --seeds 32
make -f games/signal-breach/tests/BSPChecks.mk GAME=signal-breach check-campaign-bsp-native
```
See [actual art revisions, two-bounce bake and separate legal optional route](docs/archive-review.md).

## Vector Interchange authoring and checks

Select **Missions → 08 · Vector Interchange**, or run `--breach-level vector-control`.
The Archive records identify a false beacon at the transit interchange. Decode
its vector, isolate the relay, cut the raised amplifier, clear the Lantern from
the antenna rotunda, hold the junction with two marines and board the service
lift. The lift platform is the extraction point.

The original 60 × 55 board has a raised amplifier gallery and two real
staircases. The service spine provides a second approach to the junction.
Seven finite, visible duct waves use the existing trigger and response-turn
rules. The Lantern uses its original wing rig and support behavior. The deck
reuses the compact industrial material set and bakes the fixtures into the BSP.

```sh
python3 games/signal-breach/tools/cook_campaign.py --q3map2 /path/to/q3map2 vector-control
python3 games/signal-breach/tests/test_campaign_geometry.py
python3 games/signal-breach/tests/test_campaign_sign_mounts.py
python3 games/signal-breach/tests/test_campaign.py vector-control --seeds 32
python3 games/signal-breach/tests/test_campaign.py vector-control --vector-service --seeds 32
make -f games/signal-breach/tests/BSPChecks.mk GAME=signal-breach check-campaign-bsp-native
```

See [the compiled deck review](docs/vector-interchange-review.md).

## Outer Habitat authoring and checks

Select **Missions → 09 · Outer Habitat**, or run `--breach-level outer-habitat`.
Isolate the residential bus and approach the ring coupler by the raised sun
deck or the lower water-service bypass. Start reserve power on the second
raised deck, clear atmosphere watch, muster two marines and cross the opened
bulkhead into the storm shelter.

Planters, cisterns and power equipment are baked into the BSP. The two
branches have different cover, exposure and vent positions. Six bounded
arrival slots use the shared world trigger runtime and existing Crawler,
Skitter and Lantern roles.

```sh
python3 games/signal-breach/tools/cook_campaign.py --q3map2 /path/to/q3map2 outer-habitat
python3 games/signal-breach/tests/test_campaign_geometry.py
python3 games/signal-breach/tests/test_campaign_sign_mounts.py
python3 games/signal-breach/tests/test_campaign.py outer-habitat --seeds 32
python3 games/signal-breach/tests/test_campaign.py outer-habitat --habitat-water --seeds 32
make -f games/signal-breach/tests/BSPChecks.mk GAME=signal-breach check-campaign-bsp-native
```

See the [Outer Habitat review](docs/outer-habitat-review.md).
