# Crosswind 1944

[game.json](game.json) adds the terrain package to Kestrel Frontier's
flight module. Crosswind owns its campaign, WWII aircraft, and terrain and
weather assets. [default.cfg](default.cfg) sets the starting
throttle and [Data/rules.json](Data/rules.json) supplies the default aircraft
and HUD contact labels.

## Campaign and aircraft

[Campaign/campaign.json](Campaign/campaign.json) orders the five sorties and
lists the Free Flight levels. The first page lists six aircraft to practice in.
Use **Next page** to explore Dordogne, Arras, Cambrai, Meuse–Argonne,
Saint-Mihiel, Saint-Quentin, the Somme Valley, and Ypres in a P-38J.
[Levels/](Levels) defines maps, player aircraft, formations, and objectives.
Each aircraft has a [Data/Ships/](Data/Ships)
definition with its mesh, flight tuning, AI overrides, and attachment points.
Run `python3 Games/Crosswind1944/Art/build_aircraft.py` to regenerate the seven
original aircraft meshes in [Models/](Models), including the P-38J and Bf 109 G-6.

## Terrain and sky

`make terrain-assets GAME=Crosswind1944` prepares all ten [terrain sectors](Terrain).
Each ships with a 2048 × 2048 ground texture for the central tile and another
for the surround. The 16-bit elevation grids and woodland masks stay separate.
[Terrain preparation](../../Tools/terrain-assets.py) validates both ground textures
before packaging.

[build_terrain.py](Art/build_terrain.py) bakes Falaise from IGN BD ORTHO and
RGE ALTI for the 8.192 km central tile and 24.576 km surround. The woods and
buildings use present-day IGN BD Forêt and BD TOPO survey data. The bake
needs NumPy, Pillow, PyProj and Shapely 2.1 or later. Falaise uses 1.6× surveyed
relief above the local elevation datum, with buildings placed on the same
height grid. Pass `--relief-scale 1` to bake surveyed relief.

[build_western_front.py](Art/build_western_front.py) reads the Copernicus and
WorldCover URLs from each map recipe. Amiens uses IGN aerial imagery alongside
the baked heights and woodland masks. Run
`python3 Games/Crosswind1944/Art/build_western_front.py build/TerrainCache/western Games/Crosswind1944/Terrain/Amiens/map.json`
to rebake its grids and masks from the local source cache. The other Western Front
recipes also bake their ground textures from land cover. Dordogne uses IGN imagery,
elevations and building plans with checked-in woodland masks.
[build_clouds.py](Art/build_clouds.py) bakes the cloud volumes from the dimensions
in `free-dordogne.json`. [build_sky.py](Art/build_sky.py) regenerates the Falaise
panorama.

`./Tools/run-unit-checks.sh` checks the campaign, terrain and aircraft for
each Free Flight level. It verifies the 2K ground textures when the assets
are present.
