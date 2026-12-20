# Crosswind 1944

[game.json](game.json) adds the terrain package to Kestrel Frontier's
flight module. Crosswind owns its campaign, WWII aircraft, and terrain and
weather assets. [default.cfg](default.cfg) sets the starting
throttle and [data/rules.json](data/rules.json) supplies the default aircraft
and HUD contact labels.

## Campaign and aircraft

[campaign/campaign.json](campaign/campaign.json) orders eighteen sorties
across six chapters and lists the Free Flight levels. The campaign follows the
air war over France from 1943 through 1944, inspired by *Secret Weapons of the
Luftwaffe*. It alternates between Allied and German perspectives:

| Chapter | Side | Missions | Theme |
|---|---|---|---|
| Pointblank | Allied | 06–08 | First bomber offensive over France |
| Festung Europa | German | 09–11 | Defending occupied France |
| Crossbow | Allied | 12–14 | V-weapon sites and Big Week |
| Geheimwaffen | German | 15–17 | Secret weapons enter service |
| Overlord | Allied | 18–20 | D-Day and jet hunters |
| Rückzug | German | 21–23 | The retreat from France |

The first Free Flight page lists eleven aircraft to practice in. Use
**Next page** to explore Dordogne, Arras, Cambrai, Meuse–Argonne,
Saint-Mihiel, Saint-Quentin, the Somme Valley, and Ypres in a P-38J.

[levels/](levels) defines maps, player aircraft, formations, and objectives.
Each aircraft has a [data/ships/](data/ships)
definition with its mesh, flight tuning, AI overrides, and attachment points.

### Aircraft

| ID | Name | Type | Side |
|---|---|---|---|
| p38j | P-38J Lightning | Twin-engine fighter | Allied |
| p47d | P-47D Thunderbolt | Fighter-bomber | Allied |
| p51d | P-51D Mustang | Long-range fighter | Allied |
| p80a | P-80A Shooting Star | Jet fighter | Allied |
| b17g | B-17G Flying Fortress | Heavy bomber | Allied |
| bf109g6 | Bf 109 G-6 | Fighter | German |
| fw190a8 | Fw 190 A-8 | Fighter-bomber | German |
| me262a1 | Me 262 A-1a Schwalbe | Jet fighter | German |
| me163b | Me 163B Komet | Rocket interceptor | German |
| ho229 | Ho 229 | Flying-wing jet | German |
| he162a | He 162A Salamander | Light jet fighter | German |
| do335a | Do 335A Pfeil | Twin-engine fighter | German |

The five secret weapon aircraft (Me 262, Me 163, Ho 229, He 162, Do 335)
appear in the Geheimwaffen and Rückzug chapters and their Free Flight levels.
The P-80 Shooting Star is the Allied jet response, introduced in the Overlord
chapter.

All twelve aircraft use smooth normals and a 512 × 512 skin with baked
ambient occlusion. The [aircraft authoring guide](art/aircraft.md) covers
geometry, attachment placement, UV charts, painting and the four-view
engine review. Run `python3 games/crosswind-1944/art/build_aircraft.py`
to regenerate the [models](models) and `python3 tools/validate_ships.py`
to check gun and exhaust placement.

## Terrain and sky

[game.json](game.json) selects `terrain`, whose [manifest](../../plugins/terrain/package.json)
links the Buildings library for the footprint adapter. `TerrainRegister`
registers [`FlightTerrainV1`](../../plugins/terrain/Terrain.m), selected by the
manifest’s `providers.terrain` entry. Crosswind gets its Space provider from
Kestrel Frontier.

`make terrain-assets GAME=crosswind-1944` prepares all ten [terrain sectors](Terrain).
Each ships with a 2048 × 2048 ground texture for the central tile and another
for the surround. The 16-bit elevation grids and woodland masks stay separate.
[Terrain preparation](../../tools/terrain-assets.py) validates both ground textures
before packaging.

[TerrainMapNode](../../plugins/terrain/render/TerrainMap.m) supplies its height sampler
to the [FlightBuildings adapter](../../plugins/buildings/flight/FlightBuildings.m).
[LCBuildFootprint](../../plugins/buildings/src/LCFootprint.m) batches surveyed walls,
entrances and pitched roofs by material. `make check-footprints` exercises both
flat ground and a slope without loading a map.

[build_terrain.py](art/build_terrain.py) bakes Falaise from IGN BD ORTHO and
RGE ALTI for the 8.192 km central tile and 24.576 km surround. The woods and
buildings use present-day IGN BD Forêt and BD TOPO survey data. The bake
needs NumPy, Pillow, PyProj and Shapely 2.1 or later. Falaise uses 1.6× surveyed
relief above the local elevation datum, with buildings placed on the same
height grid. Pass `--relief-scale 1` to bake surveyed relief.

[build_western_front.py](art/build_western_front.py) reads the Copernicus and
WorldCover URLs from each map recipe. Amiens uses IGN aerial imagery alongside
the baked heights and woodland masks. Run
`python3 games/crosswind-1944/art/build_western_front.py build/TerrainCache/western games/crosswind-1944/terrain/amiens/map.json`
to rebake its grids and masks from the local source cache. The other Western Front
recipes also bake their ground textures from land cover. Dordogne uses IGN imagery,
elevations and building plans with checked-in woodland masks.
[build_clouds.py](art/build_clouds.py) bakes the cloud volumes from the dimensions
in `free-dordogne.json`. [build_sky.py](art/build_sky.py) regenerates the Falaise
panorama.

`./tools/run-unit-checks.sh` checks the campaign, terrain and aircraft for
each Free Flight level. It verifies the 2K ground textures when the assets
are present.
