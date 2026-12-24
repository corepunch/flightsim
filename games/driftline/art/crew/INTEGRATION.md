# Original leveled crew: source and runtime

The five flightdeck wardrobes replace all of the old stripe-painted civilian
packages. They keep the authored body mesh, face and hands, new UV-specific
suit panels, three workboot styles, and an independent 22-joint garment rig.
The six authorized project locomotion clips are baked and verified (including
female idle/walk/run). See [SOURCES.md](SOURCES.md). No GTA files/rig weights are
read by the wardrobe tools. The source geometry/UV is extracted from the
original authored mesh fields only. No raw clip or prior actor rig is packaged.

Use a Python environment with Pillow, NumPy, SciPy, usd-core; install librsvg
(`rsvg-convert`) and libjpeg-turbo (`jpegtran`), or jpeglib for coefficient
replacement. Do not silently substitute synthetic source images. Export the
six exact already-authorized takes from the archived project revision in the
Harbor `mixamo/sources.json` manifest to a private cache. The cooker checks the
file hashes before reading any take; it does not fetch unknown assets.

```
python3 games/driftline/art/paint_crew.py \
    --source-root /path/to/authorized-original-source-tree \
    --mixamo-cache /path/to/authorized-local-cache \
    --output /path/to/new-stage/data/people
```

The fresh directory contains **exactly** five actor USDZs, six clips, and one
versioned `motions.json`. Install it as a complete replacement for the existing
Driftline `data/people` directory, not as an overlay. In particular remove
obsolete `run-civi.usdz` and the old 38-joint models and motion packages. Never
commit the private cache or the temporary art, USDA models, PNGs, witnesses or
rendered snapshots. Keep the separately emitted audit JSON for provenance; the
packaged runtime doesn't need it.

## Duty layout and verification

`maps/crew-shifts.json` is authored against the production meter coordinate
system of the revised v46 maps. Post bearings point toward the work surface.
Connections enumerate aisle/door/ramp links rather than a rectangular patrol.
The actual loaded movement hull and supported floor (including full sole
footprint on inclines) validate every connection. Missing or physically
impossible assignments fail closed with an explicit diagnostic. Each shift
visits its assigned world posts, dwells, yields locally for other actors, and
advances by the actual elapsed integration step. The visible gait follows the
actor's measured speed, not a fictional role label. Existing mechanic and
broker conversation roles are retained.

- Ship: cargo inventory and bridge/avionics checks, pilot at side console.
- Drift: customs and desk inspection, loading shift, apron service clearance.
- Freeport: actual mess seating and galley (staffed, walking between rooms).
- Helix: actual infirmary bed checks and sample receiving, research technician
  climbs the physical 1-in-3 ramp to the raised control deck at 1 m.
- Cinder and Sluice: cargo/refinery and dock service; stationed brokers.

No medbay or galley is invented aboard the compact freighter. No navigation
through the Helix reactor pit or through console/chair/cargo geometry. A blocked
connector cannot create a fake shortcut. The runtime logs rejected locations and
assignments; the native fixture requires the intended counts and visits. All six
map cooks must be checked together when editing the room geometry or roster.

`tests/test_crew_duties.py` checks schema and intended roles. For the native
fixture, compile/link `tests/CrewDutyReview.m` to an isolated .app using the
Driftline engine/game objects (excluding the app entrypoint), stage the selected
candidate's exact BSPs + sidecars and new crew pack in its Resources, and run
`CrewDutyReview`. It exercises actual DWorld movement at 30 Hz for 120 simulated
seconds per map and production DPeople gait-track creation, rather than assuming
a path reaches a room just because the graph has an abstract edge. For animation
posture/foot contact, the separate independent cast SceneKit witness has 645
rendered ticks, plus the cooker numerical sole and deformation assertions.

## Public checkout, private runtime pack

The public repository deliberately includes **source and metadata only** for
this wardrobe. `make all GAME=driftline` compiles the program; the normal public
CI runs source-only structure and staging-contract tests. It never fetches
private files or pretends to validate a playable private game.

To package or launch the actual game, the owner must put the separately provided
`flightdeck-v3` folder in an external owner-authorized working asset cache:

```
$FLIGHT_PRIVATE_ASSET_CACHE/driftline-crew/flightdeck-v3/
  manifest.json               # exact runtime-pack-v3.json receipt
  people/                     # only the 12 files listed in the receipt
```

```
export FLIGHT_CREW_PACK=flightdeck-v3
export FLIGHT_PRIVATE_ASSET_CACHE="$HOME/Library/Caches/CorePunch/FlightSimPrivate"
python3 tools/art/stage_driftline_crew.py --check
make run-driftline
```

The v3 pack is the face-only full-beard correction of the five original
flightdeck looks. Only the player body package changed. Its original
Actor.usdc member, non-face material, the four other body packages
(including the street/local moustaches), and all six approved Mixamo runtime
motions are unchanged. The face finish uses owner-authored original registered
UV paint from the same BaseMesh master, never an EF2 or GTA texture. Native M1
SceneKit compared the actual actor at identical idle pose, camera and three
angles; the geometry and 22-joint binding stayed identical. The checked-in
v1 manifest remains a separately pinned explicit rollback (use
`FLIGHT_CREW_PACK=flightdeck-v1` deliberately); no automatic fallback is
allowed, and the superseded v2 pack is not accepted. The owner-only v3 cache
receipt pins the exact reviewed runtime products.

A missing or mismatched pack aborts packaging before replacing an app; source
compilation remains available. The runtime has no source-tree search or
placeholder-only playable fallback. Only the exact pinned 12 files are copied
into the app's `games/driftline/data/people/`; existing stale data and obsolete
motion packages are replaced. The receipt and private sources are not copied
into the app. No private files are downloaded by these commands. The separately
licensed crew pack can be used with the clean CC0 surface profile for the
integrated game; the local noncommercial Andromeda-WIP surface profile is
independently guarded. The two profiles do not modify each other's cache.

The runtime manifest is checked against the public pinned byte hashes, not an
untrusted manifest supplied by the cache. To validate binary payloads explicitly,
run `python3 -B tools/art/test_driftline_crew_pack.py` with the two settings;
otherwise the owner-only binary test is skipped by design. A source-only CI
success is not evidence that private models have run in a game; the separate
native review requires the exact staged wardrobe, matching compiled maps, and
an isolated actual game app. Do not copy any standalone animation files,
project-private art sources or generated outfit packages into a public repo.

## Shared semantic playback and explicit local wardrobe

The normal 22-joint release package still uses the pinned independent USDZs.
The actual ordinary character root and crew duty movement remain owned by
`DWorld` and `DCrewDuty`. `DPeople` uses the common
[character animation engine](../../../../sources/skeletal/CHARACTER_MOTION.md)
for both ordinary USD playback and an explicit local exact-offset preview.
In particular, its phase follows measured published movement, not desired
speed, and a one-tick stop does not reset a walk. A real interior/spawn
coordinate change increments the world coordinate revision; it consumes zero
locomotion travel without resetting the model or source timeline. The same stable actor node
keeps its material instances for actual BSP light-grid sampling.

The tiny public `maps/crew-gait-timing.json` is measured physical metadata
from the actual pinned stock skin and four licensed authored gait clips
(the previous stock declared reference speeds are unchanged). All contact
phases and clip hashes verify against both pinned release revisions; the
female run contains three complete measured strides. This does not edit or
redistribute a clip. Reproduce the metadata from the owner-authorized
`people` directory with the shared source tool (NumPy and official usdcat):

```sh
python3 tools/characters/measure_usd_gait.py "$OWNER_PEOPLE" "$NEW_TIMING_FILE" \
  --representative male=player female=woman \
  --left-foot LeftFoot LeftToeBase --right-foot RightFoot RightToeBase --height 1.88 \
  --provenance 'Measured actual original project-owned stock flightdeck-v3 skin and licensed authored clips; only physical gait timing metadata, no pose or geometry changes.'
cmp "$NEW_TIMING_FILE" games/driftline/maps/crew-gait-timing.json
```

For an owner-local macOS preview, stage the explicit compatible rigs and
profiles with `tools/characters/stage_local_character_pack.py` exactly as
described in the shared animation contract. Each authored crew row has
separate `appearance`, `uniform` and `role` fields. The manifest's
appearance key is `<appearance>-<uniform>`, and the player's key is
`player`. Each binding declares the same family as the stock look and an
actual valid profile. Logical identities, roles, routes, height and physical
contacts remain authoritative in the game. The game validates all authored
bindings before starting; no missing local body or animation may silently
fall back to stock art. The local pack is excluded from distributable
bundles and public CI. The option never reads an arbitrary retail directory.

```sh
python3 tools/characters/stage_local_character_pack.py "$OWNER_LOCAL_PLAN" "$NEW_OWNER_LOCAL_FOLDER"
FLIGHT_CREW_PACK=flightdeck-v3 GAME=driftline ./build.sh
open -n build/Driftline.app --args -DriftlineCharacterPack "$NEW_OWNER_LOCAL_FOLDER/manifest.json"
```

The equivalent explicit environment option is
`DRIFTLINE_LOCAL_CHARACTER_PACK`. Leave it unset for normal release art.
A validated explicit local preview uses the separate DriftlineLocalCharacterPreviews/<bundle identifier>/save.json in Application Support. The normal release Driftline/save.json is unchanged and is not read or written by the preview. Use a unique bundle identity and do not replace an existing user installation.

Actual native owner-local reviews (the public map witnesses remain without
private art) can build the shared witness targets:

```sh
make -f games/driftline/tests/Witness.mk DRIFT_WITNESS=CrewDuty \
  build/DriftlineCrewDutyWitness/CrewDutyWitness.app/Contents/MacOS/CrewDutyWitness
make -f games/driftline/tests/Witness.mk DRIFT_WITNESS=CrewWorld \
  build/DriftlineCrewWorldWitness/CrewWorldWitness.app/Contents/MacOS/CrewWorldWitness
```

Stage the normal app's exact authorized Resources into each **isolated**
witness bundle, not into source control. `CrewDutyWitness` uses real
120-second DWorld routes in all six interiors and checks stable material
and semantic playback. Run stock and explicit local to compare the actual
world motion digest. `CrewWorldWitness <route.json> <output-directory>`
uses normal DMode input, existing real contact-aware station walker,
actual native SceneKit/HUD and optional silent game movie. The route object
declares `station`, physical `goals` (metres), `cameraDegrees` (yaw/pitch),
and optional boolean `record`; no actor/geometry/animation injection.
All local character source packets, receipts and captures remain owner-local.

`DRIFT_WITNESS=InteriorMotion WITNESS_ARGS=drift` (or `freeport`) exercises
actual normal DMode input through boarding/airlock and disembark. It keeps
one player model/node and verifies that changing the interior coordinate
revision contributes zero travelled metres and zero gait contacts; the idle
clock still advances by the true simulation step. Run with the selected
local character pack for the external provider, or without it for stock.
The same native witness records actual `DMode` audio cue requests without
loading or playing any sound. Each shared stance contact must request exactly
one existing footstep cue; every other world cue encountered on the route
is preserved, and a coordinate change cannot request footsteps. The runtime has no independent
footstep cadence timer. The test uses a disposable career and does not play
audio or make captures.
