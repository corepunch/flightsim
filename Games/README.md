# Games

A flight pack declares a `Game/` module or a `game.json` manifest and runs
on the engine in `Sources/`. Standalone game targets also live here but
are not packed into the flight app. `fs_game <name>` picks the flight pack;
the default is the app's `FSDefaultGame` (build with `make macos GAME=<name>`).

```
Games/<name>/
  game.json      "title", "base" (a game this one builds on) and "packages" (the
                 packages in Packages/ it adds to its base's)
  Game/          the game module: GMain (GetGameAPI), entities, AI, weapons, the level
                 runner over the engine's mission runtime. Linked into the app and
                 registered as <name>Register.
  Data/Ships/    ship definitions: mesh, guns, nozzles, flight params, AI params
  Data/Capitals/ capital ships and props: hp, class name, style, flags
  Data/Styles/   hull material sets
  Data/Projectiles/
  Data/Pickups/  what pilots collect by flying through: mesh, style, glow, torpedoes,
                 repair, respawn time
  Levels/        <name>.json: what the game module builds (entities, waves, navs,
                 objectives, events, loadout, pickups). "name" matches the file name.
  Campaign/      campaign.json: name, story, storyDefaults, and the missions in order,
                 each { "level": "<name>", "briefing": …, "debrief": … }; optional
                 "achievements", each { "id", "earn": missions|perfect|matchPoints, "count" }
  Story/         characters.json (cast, player character), rooms.json (briefing rooms)
  Briefing/      portraits, Expressions/, Schematics/, room art
  Menu/          background.jpg (main menu), loading.jpg (loading card)
  Models/        .obj sources, baked to .meshpack under Capital/ and .scn elsewhere
  Textures/
  Strings/       <locale>.json: overrides and additions to the engine's catalog
  Art/           source art and generators (.blend, build_*.py) that write into
                 Models/, Textures/ and Briefing/. Not bundled.
```

Lookups go through `Sources/Shared/Shared.h`: the game's folder first,
then the engine's own `Resources/`. A game can therefore also replace the
engine's `UI/theme.json`, `UI/screens/*.json` or `Audio/*.mp3` by shipping a
file with the same path.

A pack can supply `Art/generate_textures.py` to generate its world texture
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

`Tools/validate_story.py` checks every game's levels and campaign;
`Tools/validate_strings.py` checks every game's string catalogs.

The hangar reads its catalog from `Data/shop.json`. An item's `artCell`
is the zero-based cell in `UI/Hangar/catalog-atlas.png`, counted from the
top left across four columns and down five rows. The
localized `category` groups cards in the horizontal shelf. Equipment sharing
a `slot` replaces its currently equipped peer when fitted.

User-visible content may use `{#catalog.key}` tokens. Objectives, weapon labels,
ship classes and cargo keep these tokens in the server data and wire strings;
clients expand them using their own language. Keep identifiers, assets, model
names and script references literal. Each shipped locale in `Strings/` must
translate the game's complete English catalog, including engine-key overrides,
so a generic engine translation cannot replace game-specific wording. Kestrel
Frontier also uses catalog tokens for its briefing and debrief text, including
dialogue, tactical captions, intel, and mission results.

## Dawn Patrol

`DawnPatrol` is a First World War flight game using the Kestrel Frontier module
and its own campaign, aircraft, landscape, theme, art, sound and string catalogs.
Build with `make macos GAME=DawnPatrol` to produce `build/DawnPatrol.app`.
The Dordogne sortie starts airborne over a 5.12 km IGN terrain sample and
ends after three checkpoints. Its map recipe and 16-bit elevation rasters
live in `Games/DawnPatrol/Terrain/Map01/`. Launch it directly with
`+set fs_game DawnPatrol +map 02-dordogne`.

After Dordogne, the campaign follows fictional Lark Flight through 20 sorties
from Vimy Ridge in April 1917 to the final Meuse-Argonne offensive in November
1918. The missions share eight battlefield maps: Arras, Ypres, Cambrai,
Saint-Quentin, the Somme, Amiens, Saint-Mihiel and Meuse-Argonne. Each has a
12.288 km central tile with a 32.768 km surround. The sorties use real battle
dates and landmarks with fictional flights, compressed engagements and the
S.E.5a and Fokker D.VII models standing in for other period aircraft.
See the [National Army Museum’s account of the 1917 battles](https://www.nam.ac.uk/explore/1917-year-stalemate),
the [Australian War Memorial’s account of Hamel](https://www.awm.gov.au/visit/exhibitions/1918/battles/hamel),
and the [US Army’s campaign histories](https://history.army.mil/Research/Reference-Topics/Army-Campaigns/Brief-Summaries/World-War-I/).

The current Western Front maps use the Copernicus and WorldCover bake. To
regenerate those assets with NumPy, Pillow and Rasterio installed, run
`python3 Games/DawnPatrol/Art/build_western_front.py <scratch-directory>`.
The scratch directory caches cropped source rasters. Each map's metadata
records its bounds, source tiles and credits.

For French terrain, follow the Dordogne workflow. Use IGN BD ORTHO® for aerial
imagery, RGE ALTI® for bare-earth elevations, BD Forêt® v2 for woodland polygons,
and BD TOPO® for building footprints, building heights and roads. Align the
rasters and vector layers in the same CRS and bounds before baking them.

`make terrain-assets` fills the ignored scenery files declared by the maps.
Use `make terrain-assets GAME=Crosswind1944` to prepare a single pack and its
bases. App packaging runs the same preparation for the packs it ships. Local
files take precedence, so a warm build works offline. A cold download uses
the current IGN edition and can differ from a previously graded or imported
tile. The game gets the prepared files in its bundle and runs offline.

Keep public terrain data and reproducible bakes out of Git. Commit the map
recipes, credits and importers. The build checks ground images at 2048 × 2048
and replaces stale sizes. It fetches IGN imagery and elevations, building
plans and Falaise forest masks. Dawn Patrol’s Western Front sectors use
Copernicus DEM and ESA WorldCover samples cached in `build/TerrainCache/western`.
Crosswind copies its Amiens grids and masks from Dawn Patrol. Keep the two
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
python3 Tools/make-forest-masks.py Games/DawnPatrol/Terrain/Map01/map.json \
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
`python3 Games/DawnPatrol/Art/build_buildings.py` to regenerate Dordogne's file.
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
plaster tints. The 64 × 64 textures are in `Resources/Terrain/Buildings`.

Aircraft definitions opt into assisted atmospheric flight with `params.gravity`
and `params.stallSpeed`: lift falls with airspeed, banking loses vertical lift,
and boost is unavailable. Ground impact at y=0 is fatal for player and AI aircraft.
Landscape buildings and trees are visual scenery in this first slice.
`environment` on a level names the authored landscape, sky panorama and fog.
Store the upper hemisphere as a 4:1 JPEG, with the zenith at the top and the
horizon at the bottom. The loader mirrors it vertically to make the 2:1
panorama used for both the background and environment lighting.
`environment.sunStrength` scales direct lighting for that backdrop (default 1).
Optional `environment.clouds` entries name textures in `Textures/Clouds/` and
set their world `position`, `width` and `height` in metres. Entries with
`depth` use a baked volume. Its `.rg8` atlas stacks 48 slices of 64 × 32
texels and stores density and sun transmittance in the red and green channels.
Entries without depth use camera-facing PNG sprites for distant clouds.
Run `python3 Games/DawnPatrol/Art/build_clouds.py` to rebake the Dordogne
volumes after changing their shapes or dimensions. The bake uses the fixed
backdrop sun direction in `SceneKitRefresh.m`.

`Art/build_models.py` runs in Blender with `--background --factory-startup
--disable-autoexec --python` and reproduces the OBJ/MTL files from the preserved
CC0 source archive. `python3 Games/DawnPatrol/Art/build_audio.py` reproduces the
original synthesized sounds. Asset provenance and art prompts are in `Art/`.

Rooms select the typed `StoryBoardStyle` enum with `board.style` in
`Story/rooms.json`: `holographic` (the default) keeps the signal shader, grid and
animated readouts; `blackboard` draws static content directly inside the painted
board's `bezel` polygon, without those effects. Dawn Patrol uses `blackboard`.

A game may ship `default.cfg` for its initial cvars. Explicit `+set` launch
arguments override these defaults. Dawn Patrol starts the throttle at 80 percent
so its airborne start has flying speed.

A procedural terrain level can set `environment.terrainImage` to the stem
of a satellite JPEG under its `Data/Terrain/` directory.
`environment.terrainImageSize` is the width in metres of the image centred
on the world origin (default 5,120). The image supplies ground colour
across that footprint. Height, trees, and sky still use the terrain system.

## Falaise

`Falaise` is a one-sortie WWII prototype based on Dawn Patrol. Build with
`make macos GAME=Falaise`. Start **Interception over Falaise** from Campaign or
launch the executable with `+map 01-falaise`. The P-38J starts airborne with a
wingman and two Bf 109s already inbound. Another flight joins during the fight.
The main menu's **Free Flight** button lets you fly the S.E.5a and Fokker D.VII
over the same terrain without enemies, a timer, or campaign progress.

With NumPy, Pillow, PyProj and Shapely 2.1 or later installed, run
`python3 Games/Falaise/Art/build_terrain.py` to rebake the IGN scenery. The bake
uses BD ORTHO and RGE ALTI for the 8.192 km central tile and 24.576 km surround,
the shared BD Forêt mask bake, and the shared BD TOPO building plan importer.
The central tile's woods and buildings use present-day IGN survey data.
Falaise renders its measured relief at 1.6× above the local elevation datum.
Buildings use that same terrain for placement. Pass `--relief-scale 1`
when rebaking to use the surveyed relief.
`python3 Games/Falaise/Art/build_aircraft.py` regenerates both aircraft meshes.

## Crosswind 1944

`make macos GAME=Crosswind1944` builds an original late-war flight campaign.
Choose Campaign for five fictional sorties over Normandy and the Somme, or
Free Flight to practice in any of the six fighters. The B-17G appears as a
bomber formation to escort.

Each aircraft and spacecraft has one `Data/Ships/<id>.json` definition. It
names the mesh and keeps flight tuning, AI overrides, and visual attachment
points together. Crosswind inherits the P-38J, Bf 109 G-6, and Falaise map
through its base game. Each sortie has a `Levels/<id>.json` for the map,
player aircraft, formations, and objectives. `Campaign/campaign.json`
orders the sorties and points to their briefings and debriefs.

Run `python3 Games/Crosswind1944/Art/build_aircraft.py` to regenerate the five
original aircraft meshes. Run `python3 Games/Crosswind1944/Art/build_amiens.py`
to refresh the IGN aerial imagery over the shared Amiens height grid.

## Arcline (Racing)

`Racing` is Arcline's Objective-C, UIKit and SceneKit app. It uses its own
target, assets, app identity, controls and driving physics, not the
`fs_game` interface. Build from this repository's root:

```sh
make racing-ios         # unsigned iOS device app
make racing-simulator   # unsigned simulator app
make racing-net-test    # existing headless loopback and multi-peer UDP check
```

Run `make racing-iphone` or `make racing-ipad` to sign a copy and install it
with your local development profile. See [Publishing](../PUBLISHING.md) for
test bundle paths and the boundary between builds and manual distribution. See [Racing/MIGRATION.md](Racing/MIGRATION.md) for what is
shared, what is deliberately separate, and what must be verified before
retiring the original repository.

## Native local modes

- [Signal Breach](SignalBreach/README.md) is a landscape iPhone 3D robot survivor game. It uses FlightSim’s native Host, SceneKit/Metal renderer and input, with local-only rules. Build with `make ios-simulator GAME=SignalBreach`.
