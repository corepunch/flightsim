# Games

Every game runs on the Objective-C engine in [sources](../sources).
Use kebab-case for `GAME` and for directories in the source tree and app bundle.
Keep class names, filenames, Apple asset identifiers and existing game IDs
stable. [packages.py](../tools/packages.py) maps a folder such as
`kestrel-frontier` to its native registration ID `KestrelFrontier`.

The layout follows the [Quake II game module](https://github.com/id-Software/Quake-2/tree/master/game)
and the [Quake III split between game, cgame and ui](https://github.com/id-Software/Quake-III-Arena/tree/master/code).
Add only the folders a game needs. Use `game/` for Foundation-only game rules,
`cgame/` for local gameplay and presentation, and `ui/` for screen definitions.
Shared features belong in [plugins](../plugins/README.md).

| Game folder | Engine entry | Build |
| --- | --- | --- |
| `kestrel-frontier` | `game/` exports the flight API | `make macos GAME=kestrel-frontier` |
| `crosswind-1944` | Inherits Kestrel's API through `base` | `make macos GAME=crosswind-1944` |
| `harbor-district` | `cgame/` registers the local city simulation | `make macos GAME=harbor-district` |
| `signal-breach` | `game/` registers the tactics mode in `cgame/` | `make ios-simulator GAME=signal-breach` |
| `arcline` | `cgame/` registers the local racing mode | `make ios-simulator GAME=arcline` |
| `driftline` | `game/` registers the hangar sandbox; inherits Kestrel ships | `make macos GAME=driftline` |

The bundle includes the selected game and its bases. `FSDefaultGame` selects
the initial game and `fs_game` can select other bundled content.
On macOS, `make run-crosswind-1944` also launches the build.

```
games/<folder>/
  game.json      "title", "base" (a game this one builds on) and "packages" (the
                 packages in plugins/ it adds to its base's)
  cgame/         Objective-C client code, local modes, controllers and presentation
  ui/            screen trees and game-specific appearance
  tests/         game-specific checks and fixtures
  tools/         authoring, validation and packaging tools
  game/          the game module: GMain (GetGameAPI), entities, AI, weapons, the level
                 runner over the engine's mission runtime. Linked into the app and
                 registered as <ID>Register.
  data/people/   complete runtime humanoid cast: wardrobe meshes with their textures, and motion files
  data/ships/    ship definitions: mesh, guns, nozzles, flight params, AI params
  data/capitals/ capital ships and props: hp, class name, style, flags
  data/styles/   hull material sets
  data/projectiles/
  data/pickups/  what pilots collect by flying through: mesh, style, glow, torpedoes,
                 repair, respawn time
  levels/        <name>.json: what the game module builds (entities, waves, navs,
                 objectives, events, loadout, pickups). "name" matches the file name.
  campaign/      campaign.json: name, story, storyDefaults, and the missions in order,
                 each { "level": "<name>", "briefing": …, "debrief": … }; optional
                 "achievements", each { "id", "earn": missions|perfect|matchPoints, "count" }
  story/         characters.json (cast, player character), rooms.json (briefing rooms)
  briefing/      portraits, expressions/, schematics/, room art
  menu/          background.jpg (main menu), loading.jpg (loading card)
  models/        .obj sources, baked to .meshpack under capital/ and .scn elsewhere
  textures/
  strings/       <locale>.json: overrides and additions to the engine's catalog
  docs/          design and production notes (root README, contracts and credits stay addressable)
  packaging/apple/  native bundle metadata, not content in the game search path
  art/           source art and generators (.blend, build_*.py) that write into
                 models/, textures/ and briefing/. Not bundled.
```

**The same layout applies to all six games.** Use only the categories a game
actually needs. `game.json`, `default.cfg`, distribution notices and the
runtime directories (`audio`, `briefing`, `campaign`, `data`, `environment`,
`levels`, `maps`, `menu`, `models`, `story`, `strings`, `terrain`, `textures`,
`ui`) may enter the game's resource search path.
Source code, project docs, tools, artwork masters, private packets, build
output and unknown root directories do not. [The shared copier](../tools/flight-packs.sh)
also prunes stale files from incrementally staged bundles. Native modules,
model baking, localized strings, Apple app metadata and asset catalogs keep
their existing build/install paths.

| Game | Level/world content | Cast or presentation content |
| --- | --- | --- |
| Arcline | procedural track definitions in client code | story portraits in `story/`; `audio/`, `ui/` |
| Crosswind 1944 | `levels/`, `campaign/`, `terrain/` | aircraft in `models/`, paint in `textures/`; inherits Kestrel's module |
| Driftline | `maps/` compiled BSP and gameplay descriptors | staged crew in `data/people/`; optional owner-local BaseMesh pack |
| Harbor District | authored `maps/` → cooked `data/maps/` | stock roster in `data/people/`; optional owner-local BaseMesh pack |
| Kestrel Frontier | `levels/`, `campaign/` | `briefing/` portraits, `story/` cast definitions, `models/` ships |
| Signal Breach | `environment/` tactical battlefield | `data/people/` six soldier bodies/six motion slots (idle contains both); procedural enemies in `models/` |

### Character packs

Treat a roster as one folder, not as a set of loose models. For a shipped USDZ
roster, keep characters, the gameplay actions they use and any shared wardrobe
textures beside one another in `data/people/`. A texture embedded in a USDZ
travels with its mesh; don't make a second copy as a loose texture. Keep
authoring masters in `art/`, importers in `tools/` and license/provenance
with the pack.

An owner-local BaseMesh roster can instead be selected by its explicit manifest.
Its complete runtime unit is `LocalCharacterPacks/<pack-version>/`: copy or
back up **the whole directory**, including `manifest.json`, its file receipts,
every `model-*.plist` (mesh, skin weights, UVs **and texture bytes**) and
every `rig-*.plist` (bind skeleton and shared animation clips). Do not combine
files from two versions. No loose head textures, clips or donor files need to
travel with it. These are private local previews; neither the packets nor raw
reference data belong in Git, an app archive or a public release.

The [local pack loader](../plugins/character-pack/SkeletalLocalCharacterPack.h)
can pin the manifest already read by a game's simulation. The `presented:`
creation option starts an offscreen actor with playback state alone. Resume
before attaching its draw node and suspend to release the draw resources.
[Harbor's optional roster](harbor-district/CHARACTERS.md#harbor-basemesh-roster)
uses this path for its own story roles and measured seating assignments.
Building it leaves the approved package pins unchanged.

For cooked animation packs, schema 3 declares `animationCodec: "offset-cpk1"`
and pins the original schema-2 manifest/rig hashes. CPK1 keeps fixed authored
sample times and clip metadata but stores rigid local tracks: constant
translations or per-axis FP32 min/extent with uint16 keys, constant rotations
or three signed 8/16-bit normalized quaternion components plus a packed
2-bit omitted index. Range-tight 8-bit tracks carry per-omitted-index min/extent.
The runtime validates every compact record and retains only two recently
sampled local keys per shared packed clip payload; original full world
matrices stay in the separately preserved authored pack, not a second RAM
array. A schema-2 pack continues on the exact authored path. Use the same
whole-folder checksum verifier for either format; never mix a cooked rig
with mismatched profile pins.

To cook a new version on macOS, with the original authored pack unchanged:

```sh
python3 tools/characters/cook_compact_character_pack.py \
    /path/to/owner-local-authored-v1 /path/to/owner-local-cooked-v2 \
    --source-sha256 <approved-authored-manifest-sha256>
```

The offline cooker compares 8/16-bit and per-track range candidates against
native authored world-key interpolation, chooses the smallest meeting the
sampled 0.5 mm all-profile skin bound, and independently checks the selected
bytes with the shipping compact sampler at every qualified key, quarter
sample and contact. All original profile model, texture and appearance pins
remain identical. `compact-cook-receipt.json` records actual quality metrics;
no target folder is installed until the complete derived pack passes validation.
The separately preserved source pack is still the animation authoring master.

The repo keeps only the approved pack name and manifest hash under
`games/<game>/art/characters/basemesh-pack.json`.

```sh
python3 tools/characters/verify_pack.py --game harbor-district
python3 tools/characters/verify_pack.py --game driftline
# Check the actual restored payload against the same production pin:
python3 tools/characters/verify_pack.py --game harbor-district --root "/path/to/LocalCharacterPacks"
```

This checks all profiles, rig links, checksum-pinned packets, embedded images
and clip streams, even for characters not spawned in the current scene. Runtime
still validates the selected manifest and will not silently substitute stock
actors after explicit opt-in. See [Harbor character staging](harbor-district/CHARACTERS.md)
and [Driftline's separate licensed release wardrobe](driftline/art/crew/INTEGRATION.md).
The independently distributable stock path remains available without the private BaseMesh folders.

The current owner-local roster pins refer to the reviewed `*-roster-v5-texture512`
variants. Only opaque 1024² authored clothing/exposed-arm textures were reduced
to 512²; all original head/hair/hand/shoe/alpha rasters, UVs, rig and motion bytes
are unchanged. Keep Harbor v2 and Driftline v4 as complete rollback packs.
These pins verify a deliberately chosen whole directory; they do not activate
a local pack, change an installed preview's explicit manifest selection or
change stock release art.

Lookups go through `sources/shared/Shared.h`: the game's folder first,
then the engine's own `resources/`. A game can therefore also replace the
engine's `ui/theme.json`, `ui/screens/*.json` or `audio/*.mp3` by shipping a
file with the same path.

A pack can supply `art/generate_textures.py` to generate its world texture
sets during packaging. The bundler passes `--out` and `--if-needed`, then
copies the resulting set directories into `textures/` in the bundle.

Use 256 px textures by default and up to 512 px for large objects. Use JPEG
for opaque color, PNG for transparency and precise mask channels. Environment
textures can use up to 2048 px when detail calls for it, including photographic
skies, ground imagery and minimaps. Keep platform artwork at its catalog sizes.

Briefing rooms use JPEG. Portrait art can ship as WebP alongside a PNG master of the same name. The
bundler copies the WebP into the app and leaves the master in the repository.
Regenerate a Kestrel Frontier portrait or expression at its original size with
`cwebp -q 88 -m 4 -alpha_q 100 -sharp_yuv -metadata icc source.png -o source.webp`.

The theme's `"style"` picks how every control is drawn: `"neon"` (the default:
the main action is filled with the accent colour and glows, the others are
tinted outlines) or `"heritage"` (the same shapes flat and squarer, with a
keyline inside the filled button). `colors.accent` is the colour both use.

The theme's `"motion"` picks how the front end moves: `"full"` (the default:
text decodes, the wordmark glitches, scans sweep, panels are drawn by a beam),
`"fade"` (the same entrances as plain fades) or `"none"`. The system Reduce
Motion setting always turns it down to none.

The theme's `"gunsight"` picks what the chase view aims with: `"crosshair"` (the
default: a crosshair far down the line of fire, at the centre of the screen when
the ship flies straight) or `"ringAndBead"` (a spoked metal ring ahead of the
cowling and a bead beyond it, which line up when the aircraft flies straight).
`colors.reticle` is its colour.

`tools/validate_story.py` checks every game's levels and campaign;
`tools/validate_strings.py` checks every game's string catalogs.

The hangar reads its catalog from `data/shop.json`. An item's `artCell`
is the zero-based cell in `ui/hangar/catalog-atlas.png`, counted from the
top left across four columns and down five rows. The
localized `category` groups cards in the horizontal shelf. Equipment sharing
a `slot` replaces its currently equipped peer when fitted.

User-visible content may use `{#catalog.key}` tokens. Objectives, weapon labels,
ship classes and cargo keep these tokens in the server data and wire strings;
clients expand them using their own language. Keep identifiers, assets, model
names and script references literal. Each shipped locale in `strings/` must
translate the game's complete English catalog, including engine-key overrides,
so a generic engine translation cannot replace game-specific wording. Kestrel
Frontier also uses catalog tokens for its briefing and debrief text, including
dialogue, tactical captions, intel, and mission results.

## Terrain in flight games

For French terrain, follow the Dordogne workflow. Use IGN BD ORTHO® for aerial
imagery, RGE ALTI® for bare-earth elevations, BD Forêt® v2 for woodland polygons,
and BD TOPO® for building footprints, building heights and roads. Align the
rasters and vector layers in the same CRS and bounds before baking them.

`make terrain-assets` fills the ignored scenery files declared by the maps.
Use `make terrain-assets GAME=crosswind-1944` to prepare a single pack and its
bases. App packaging runs the same preparation for the packs it ships. Local
files take precedence, so a warm build works offline. A cold download uses
the current IGN edition and can differ from a previously graded or imported
tile. The game gets the prepared files in its bundle and runs offline.

For the development-only Harbor District pack, use
`make terrain-assets GAME=harbor-district`. The build prepares its
[Port Fortune district](harbor-district/STREETS.md#rebuild-the-district) and
[shared sky](harbor-district/STREETS.md#sky-and-ground) only when the pack is selected.

Keep public terrain data and reproducible bakes out of Git. Commit the map
recipes, credits and importers. The build checks ground images at 2048 × 2048
and replaces stale sizes. It fetches IGN imagery and elevations, building
plans and Falaise forest masks. Crosswind's Western Front sectors use
Copernicus DEM and ESA WorldCover samples cached in `build/TerrainCache/western`.
Amiens uses those samples for its height grids and woodland masks. Keep the two
curated Dordogne woodland masks until their supplemental evidence is available
to the importer.

Install `uv` to resolve dependencies in the ignored build cache or provide
Pillow 9.1+, NumPy 1.23+, Rasterio 1.4+ and Shapely 2.1+ in the build Python.

The renderer builds the landscape mesh at load time from the rasters named by
`environment.terrainMap`. The optional surround raster stores the outer rings,
one ring per row, clockwise from the northwest corner.

Grayscale masks `trees.png` and `trees-surround.png` match the central and
surround ground images. Black leaves the terrain clear. Dark gray grows
smaller trees and white grows full-size canopies. The renderer places the
conifer sprites on jittered grids and samples ground height from the visible
triangles. Each tree uses three upright quads crossing at 60° intervals. `treeSprite` names the four-column transparent sprite sheet relative
to the map metadata. `treeSpriteRows` gives the number of rows and defaults to
one. `treeSpacingMetres` and `surroundTreeSpacingMetres` set the jittered grid
spacing, which defaults to 10 m and 24 m. Each tree samples its base color from
the ground texture at its placement point. The sprite's grayscale detail drives
a hue and saturation shift
measured from the atlas's shadows and highlights, with a stable ±15% brightness
variation. The slope's orientation to the sun darkens the trees on shaded
hillsides. Vertex colors also shade the crown across its width toward the
sun and fade to half brightness at the base.
The Dordogne masks use IGN BD Forêt® v2 woodland polygons. The bake adds
BD TOPO® hedges, small woods and poplar stands where LiDAR HD confirms
vegetation at least 4 m tall. Agricultural parcel interiors from the 2024
RPG exclude those additions. To regenerate the hybrid with Pillow installed,
pass the complete BD TOPO vegetation response pages and the aligned evidence rasters:

```sh
python3 tools/make-forest-masks.py games/crosswind-1944/terrain/dordogne/map.json \
  --vegetation vegetation-0.json vegetation-5000.json --evidence-dir path/to/evidence
```

Prepare north-up 1024 × 1024 rasters in the same bounds and CRS as the ground
textures. In `height-mask.png` and `height-mask-surround.png`, store fractional
coverage of LiDAR-classified vegetation whose height above ground is at least
4 m. In `parcel-interiors.png` and `parcel-interiors-surround.png`, mark RPG
parcel interiors in white after insetting them by two central or one surround
mask pixels. Use `--geojson` to reuse a saved BD Forêt WFS response. Omitting
both supplement arguments generates the BD Forêt masks alone.

Dordogne and Falaise name `buildings.json` in the map's `buildings` entry.
With Shapely 2.1 or later installed, run
`python3 games/crosswind-1944/art/build_buildings.py` to regenerate Dordogne's file.
Use `--map` for another tile, or `--geojson` and `--roads` to reuse saved WFS
responses in the map's CRS. The importer clips and repairs present-day
building footprints from `BDTOPO_V3:batiment`, triangulates their roof plans,
and uses nearby road centerlines from `BDTOPO_V3:troncon_de_route` to choose
the street-facing wall.

Each record carries the IGN identifier, eave height in metres, palette index,
points in local XZ metres, wall and roof indices, the street-facing wall,
and an optional gable profile. The renderer extrudes the plans once at map
load against the same height grid it uses for trees. Roofs take their base
color from `ground.jpg` and add a repeating tile texture aligned with the
ridge. Walls use shared masonry and window textures with limestone and
plaster tints. The 64 × 64 textures are in `plugins/buildings/textures`.

Aircraft definitions opt into assisted atmospheric flight with `params.gravity`
and `params.stallSpeed`: lift falls with airspeed, banking loses vertical lift,
and boost is unavailable. Ground impact at y=0 is fatal for player and AI aircraft.
Landscape buildings and trees are visual scenery in this first slice.
`environment` on a level names the authored landscape, sky panorama and fog.
Store the upper hemisphere as a 4:1 JPEG, with the zenith at the top and the
horizon at the bottom. The loader mirrors it vertically to make the 2:1
panorama used for both the background and environment lighting.
`environment.sunStrength` scales direct lighting for that backdrop (default 1).
Optional `environment.clouds` entries name textures in `textures/clouds/` and
set their world `position`, `width` and `height` in metres. Entries with
`depth` use a baked volume. Its `.rg8` atlas stacks 48 slices of 64 × 32
texels and stores density and sun transmittance in the red and green channels.
Entries without depth use camera-facing PNG sprites for distant clouds.
Run `python3 games/crosswind-1944/art/build_clouds.py` to rebake the Dordogne
volumes after changing their shapes or dimensions. The bake uses the fixed
backdrop sun direction in `SceneKitRefresh.m`.

A procedural terrain level can set `environment.terrainImage` to the stem
of a satellite JPEG under its `data/terrain/` directory.
`environment.terrainImageSize` is the width in metres of the image centred
on the world origin (default 5,120). The image supplies ground colour
across that footprint. Height, trees, and sky still use the terrain system.

## Crosswind 1944

`make macos GAME=crosswind-1944` builds an original late-war flight campaign.
The campaign lists eighteen sorties across six chapters. Free Flight offers
eleven aircraft and eight additional sectors in a P-38J.

See the [Crosswind 1944 architecture guide](crosswind-1944/ARCHITECTURE.md)
for the campaign data, aircraft, and terrain and sky generators.

## Arcline

[ArclineMode](arcline/cgame/Arcline.m) runs on the engine’s `LocalHost`.
The engine owns startup, the view and the race clock. Arcline supplies UIKit
menus, driving controls, vehicle physics and LAN sessions. It ships its own
iOS and tvOS app identity. The older racing targets remain available.

```sh
make ios-device GAME=arcline       # unsigned iOS device app
make tvos-simulator GAME=arcline   # unsigned Apple TV simulator app
make racing-net-test    # existing headless loopback and multi-peer UDP check
```

Run `make racing-iphone` or `make racing-ipad` to sign a copy and install it
with your local development profile. See [Publishing](../PUBLISHING.md) for
test bundle paths and the boundary between builds and manual distribution. See [arcline/MIGRATION.md](arcline/MIGRATION.md) for what is
shared, what is deliberately separate, and what must be verified before
retiring the original repository.

## Native local modes

- [Signal Breach](signal-breach/README.md) is a turn-based squad tactics game for iPhone and Mac. It uses FlightSim’s native Host, SceneKit/Metal renderer and input, with local-only rules. Build with `make ios-simulator GAME=signal-breach`.
- [Driftline](driftline/README.md) is a station hangar sandbox. Start on foot, board a parked Kestrel hull, fly the sector, trade, then land and swap ships. Build with `make macos GAME=driftline`.

### Asset history budget

Git stores every committed revision of a binary, even after it is optimized or
deleted. Keep code, small authored/runtime assets, recipes, source checksums and
provenance in Git. Archive high-resolution original masters and complete
owner-local character pack folders in the private working-materials library;
retain their exact version, manifest hash and restore instructions. Raw reference
installations, private pack packets, temporary render/video captures, Xcode
bundles and build caches are not repository assets. Use the build directory or
external review artifacts instead. Do not copy private donor media into that
shared library.

Before pushing a branch, check its actual introduced commits:

    python3 tools/check_asset_history.py --base origin/main --head HEAD

For an already published branch, use its previous published commit as the
baseline to check only that push. The asset-history CI job repeats the check on
main pushes and pull requests. It inspects all newly reachable commits, not just
the final tree: adding then deleting a generated packet within the same push
still fails. This is a local preflight and CI check, not a remote pre-receive
filter; keep private files outside the checkout in the first place.

A new or changed Git blob above 5 MiB needs a reviewed, exact path and byte cap
in [the asset history policy](../tools/asset-history-policy.json), with a reason
it belongs in the runtime/source repository. Existing untouched files are
grandfathered. The explicit current capital-ship source and production-Q3-map
exceptions preserve normal asset rebuilding without granting an exemption to
all files of those types. Forbidden private packets or temporary output cannot
be excepted. A large aggregate introduced-byte batch is also reported for review.
The byte count is raw changed Git object data, not compressed clone size, runtime
RAM or GPU memory.
