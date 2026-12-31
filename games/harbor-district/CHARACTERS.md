# Harbor District characters

[cast.json](data/characters/cast.json) selects the private release. The macOS development app and headless checks under `build/` read `LocalCharacterPacks/<directory>/manifest.json` in the same checkout. Git ignores the whole library. Keep the payload outside app bundles and public releases.

## Restore characters

From the engine root, restore the pinned release with:

```sh
make characters BASEMESH_ROOT=/path/to/basemesh
```

The default root is `~/Desktop/basemesh`. The upstream pack is produced with:

```sh
cd ~/Desktop/basemesh && FLIGHTSIM_ROOT=/path/to/engine make pack
```

The [restore tool](../../tools/characters/fetch_pack.py) checks the selected schema-3 runtime pack offline when it is already installed. On a clean install it restores the exact schema-2 export identified by `authoredSourceManifestSHA256` under `LocalCharacterPacks/harbor-district`. An existing authored source is verified in place. The cooker checks skin error across every profile and the derived manifest against `manifestSHA256` before publishing a versioned directory under `~/Library/Application Support/CorePunch/LocalCharacterPacks/`. The checkout library links to that directory.

Keep the two pins and the versioned directory together when changing releases. The cook never overwrites the authored export or an existing runtime pack.

## Cast and controls

| Selection | Rig | Pack idle | Pack walk | Run | Atlas |
| --- | --- | --- | --- | --- | --- |
| `male` | Mixamo Y Bot, 65 joints | Catwalk Idle 01 | Walking | Standard Run | patrol 512, civilian 256 |
| `female` | Mixamo X Bot, 65 joints | Idle | Female Walk | Run Forward | patrol 512, civilian 256 |

`player` sets the default family. Pass `-HarborPatrol male` or `-HarborPatrol female` at launch for one session. Each family declares its rig and patrol model. The ordered `civilians` rows map stable simulation roles to a family and ordered model variants. The simulation owns the role and wardrobe index. A change to this order can change the appearance of an existing resident.

The installed directory contains one `manifest.json`, two `rig-*.plist` files and 23 `model-*.plist` files. Each model includes geometry, weights, UVs and its atlas. The two patrol officers use 512 × 512 atlases. The 17 male and four female civilian models each use one 256 × 256 atlas. Every family shares a bind skeleton and native motion. The optional cap is part of the model.

The seven male civilian roles keep their original first model for actors that use the default variant. Ambient pedestrians select wardrobe slots 0 through 3. Slots 1 through 3 draw from ten BaseMesh `lookbook` models with individually shaped heads and baked outfits. Keep the order of roles stable so street assignments and bench animations still match the simulation.

[HCharacterRoster](cgame/HMotion.m) reads the cast once. [HCharacterVisualLibrary](cgame/HCharacterVisual.m) opens the pinned manifest and checks the family, ordered variants, actual rig and actions of every role. Missing files, a mismatched pin, a comparison pack or an incomplete cast stop loading. Correct the source or installation and restart the session.

## Motion and placement

Each family has its own original Mixamo keys, including Unarmed Jump and Unarmed Jump Running. At 30 Hz, 71 and 43 keys span 70 and 42 intervals respectively. The simulation reads these clocks from `jumps`. The player validates the durations against the selected rig. The jump clip supplies vertical travel.

With the private ground takes installed at the path pinned in [ground-motion.json](data/characters/ground-motion.json), patrol characters idle, walk, run, stop and pivot from [authored takes with planted shoes](../../plugins/locomotion/README.md#clip-driven-ground-movement). `tests/check.sh footwork` measures the shoes. The takes are local only and never ship. A build without them behaves as follows.

The patrol officer uses [procedural locomotion](../../plugins/locomotion/FOOT_PLANTING.md) for idle, walking, stopping and turning, indoors and outdoors. Both families retain their bind rigs. The pack still contains the listed idle and walk tracks for shared use. Patrol playback starts directly from a generated stance and reports actual landing events. The physical root supplies floor height, with no second whole-body shoe correction during procedural stance.

For civilians and authored running, distance travelled advances cycles with their recorded contact phases. Identity chooses a repeatable starting phase. Actors outside the view continue to advance their animation clocks while their meshes can be released. Shoe support vertices determine terrain placement. The renderer uses authored dimensions and poses.

Vehicle entry, exit, seated motion, punch and public bench actions are already bound to each family. Game and pack builds read these tracks directly. [car-entry.json](data/characters/car-entry.json) and [car-entry-right.json](data/characters/car-entry-right.json) describe physical movement around the vehicle doors. The entry paths were authored against Harbor vehicle geometry, with 36 and 48 frames and contact at frames 21 and 46. [Public seating](BENCH_SEATING.md) documents the HOLD recording and attribution. [bench.json](data/characters/bench.json) carries contact paths, source credit and the fixture checksum.

## Modeling checklist

- Work in the private BaseMesh directory `.local/harbor-district/`. Its README links the wardrobe recipes, garment layers, face sheets, source geometry and animation indices. The generated `build/harbor-district/catalog.json` traces each active role to its input files and output packets.
- Keep one bind pose per family. Check the body signature, shoulders, sleeve seams, soles and hand placement against the native walk. Check both atlas sizes, including badge proportions and mirrored seams.
- Use `animations/<family>/mixamo/sources.json` to identify the original FBX and sampling data. The sibling `actions/index.json` pins the bind pose and each action file. Preserve the source attribution for adapted actions.
- Run `cd ~/Desktop/basemesh && FLIGHTSIM_ROOT=/path/to/engine make pack` to verify both rosters and write the private release. The standalone `characters/` roster contains meshes, textures, bind rigs and five base clips per family; `harbor-district/` contains the game manifest and additional actions. Keep source art and workshop studies outside the release.
- Restore the active format with `make characters BASEMESH_ROOT=/path/to/basemesh`; for Harbor this also preserves the separately pinned authored schema-2 source.

## Verification

From the engine root, run the same animation checks as Harbor CI with the tracked cast metadata and synthetic rigs. These checks cover compact tracks, pack validation, transitions and deferred poses without opening the private release.

```sh
games/harbor-district/tests/check.sh character-actions character-animation-core
```

With the local pack installed, `character-animation` runs the core checks and verifies the actual patrol model, jumping, suspension and offscreen walker playback. A missing or invalid release fails this group.

```sh
python3 tools/characters/verify_pack.py --game harbor-district
games/harbor-district/tests/check.sh character-actions character-animation
games/harbor-district/tests/check.sh simulation district
make -f games/harbor-district/tests/Checks.mk review=CharacterPackReview \
    build/HarborChecks/Reviews/CharacterPackReview/review
build/HarborChecks/Reviews/CharacterPackReview/review -HarborPatrol male
build/HarborChecks/Reviews/CharacterPackReview/review -HarborPatrol female
```

[CharacterPackReview](tests/CharacterPackReview.m) checks player selection, native jump timing, skin playback, offscreen progress and reopening. The private builder also compares the exported keys with the original FBX and records the result in `build/harbor-district/checks/pack.json`.
