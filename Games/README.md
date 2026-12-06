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
  Menu/          background.jpg (main menu), loading.png (loading card)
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

Briefing art can ship as WebP alongside a PNG master of the same name. The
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

`DawnPatrol` is an atmospheric-flight game using the Kestrel Frontier module and
its own campaign, aircraft, landscape, theme, art, sound and string catalogs.
Build with `make macos GAME=DawnPatrol` to produce `build/DawnPatrol.app`.
The Dordogne sortie starts airborne over a 5.12 km IGN terrain sample and
ends after three checkpoints. Its map recipe and 16-bit elevation rasters
live in `Games/DawnPatrol/Terrain/Map01/`. Launch it directly with
`+set fs_game DawnPatrol +map 02-dordogne`.

App packaging downloads any missing Dordogne JPEGs from IGN BD ORTHO®. Use
`make terrain-assets GAME=DawnPatrol` to prepare them for a terrain preview.
The downloaded files are ignored by Git and reused on later builds. A cold
download uses the current IGN imagery. The game reads the bundled files
offline.

The renderer builds the landscape mesh at load time from the rasters named by
`environment.terrainMap`. The optional surround raster stores the outer rings,
one ring per row, clockwise from the northwest corner.

Grayscale masks `trees.png` and `trees-surround.png` match the central and
surround ground images. Black leaves the terrain clear. Dark gray grows
smaller trees and white grows full-size canopies. The renderer places the
conifer sprites on jittered grids and samples ground height from the visible
triangles. Each tree uses three upright quads crossing at 60° intervals. `treeSprite` names the four-column transparent sprite sheet relative
to the map metadata. `treeSpriteRows` gives the number of rows and defaults to
one. Each tree samples its base color from the aerial image at its placement
point. The sprite's grayscale detail drives a hue and saturation shift
measured from the atlas's shadows and highlights, with a stable ±15% brightness
variation. The slope's orientation to the sun darkens the trees on shaded
hillsides. Vertex colors also shade the crown across its width toward the
sun and fade to half brightness at the base.
The shipped masks use IGN BD Forêt® v2 woodland polygons. The bake adds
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

The central Dordogne tile also loads a baked building scene from the map's
`buildings` entry. With Pillow and Shapely 2.1 or later installed,
`python3 Games/DawnPatrol/Art/build_buildings.py` regenerates its source mesh
from IGN BD TOPO® footprints and heights. The app bundle bakes the OBJ to
SceneKit. House roofs use a gable aligned with the footprint and sample the
same aerial texture as the ground at their map coordinates. Walls use
16 × 16 repeating façades in sixteen limestone and plaster colors, with a
small lighting fill. Each building's IGN identifier selects its color.
The bake puts the façade on a long wall and uses nearby BD TOPO road
centerlines to choose between walls of nearly equal length. The façade has
an entrance and more windows. Side and rear walls have smaller windows.
The building footprints come from a present-day survey.

Aircraft definitions opt into assisted atmospheric flight with `params.gravity`
and `params.stallSpeed`: lift falls with airspeed, banking loses vertical lift,
and boost is unavailable. Ground impact at y=0 is fatal for player and AI aircraft.
Landscape buildings and trees are visual scenery in this first slice.
`environment` on a level names the authored landscape, sky panorama and fog.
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
