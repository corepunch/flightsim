# Crosswind 1944

[game.json](game.json) selects Dawn Patrol as the base. Dawn Patrol adds the
terrain package to Kestrel Frontier's flight module and supplies shared
cloud textures and terrain assets. Crosswind owns its WWII aircraft,
Falaise terrain, and sky. [default.cfg](default.cfg) sets the starting
throttle and [Data/rules.json](Data/rules.json) supplies the default aircraft
and HUD contact labels.

## Campaign and aircraft

[Campaign/campaign.json](Campaign/campaign.json) orders the sorties and
lists the Free Flight levels. [Levels/](Levels) defines maps, player
aircraft, formations, and objectives. Each aircraft has a [Data/Ships/](Data/Ships)
definition with its mesh, flight tuning, AI overrides, and attachment points.
Run `python3 Games/Crosswind1944/Art/build_aircraft.py` to regenerate the seven
original aircraft meshes in [Models/](Models), including the P-38J and Bf 109 G-6.

## Terrain and sky

`make terrain-assets GAME=Crosswind1944` prepares both terrain sectors from
[Falaise metadata](Terrain/Falaise/map.json) and [Amiens metadata](Terrain/Amiens/map.json).
[build_terrain.py](Art/build_terrain.py) bakes Falaise from IGN BD ORTHO and
RGE ALTI for the 8.192 km central tile and 24.576 km surround. The woods and
buildings use present-day IGN BD Forêt and BD TOPO survey data. The bake
needs NumPy, Pillow, PyProj and Shapely 2.1 or later. Falaise uses 1.6× surveyed
relief above the local elevation datum, with buildings placed on the same
height grid. Pass `--relief-scale 1` to bake surveyed relief.
[build_amiens.py](Art/build_amiens.py) refreshes the IGN aerial imagery over
Dawn Patrol's Amiens height grid. [build_sky.py](Art/build_sky.py) regenerates
the Falaise panorama shared by both sectors.

`./Tools/run-unit-checks.sh` checks the campaign and Free Flight data, aircraft
attachments, sky orientation, and terrain sprite paths.
