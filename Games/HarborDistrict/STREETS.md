# Streets and bridges

## Rebuild the waterfront

Run from the repository root with Python 3.9–3.12. The two packages below
are offline authoring dependencies. The game and map exporter read JSON.

```sh
python3 -m venv build/harbor-authoring
build/harbor-authoring/bin/pip install numpy==1.26.4 shapely==2.0.7
build/harbor-authoring/bin/python -B Games/HarborDistrict/Tools/build_roads.py
build/harbor-authoring/bin/python -B Games/HarborDistrict/Tools/build_roads.py --check
bash Games/HarborDistrict/Tests/check.sh
make -f Games/HarborDistrict/Tests/Checks.mk map
```

[build_roads.py](Tools/build_roads.py) authors the original layout. Commit
the script and its four outputs together. Use the [map workflow](Tools/WATERFRONT-MAPS.md)
to check the street plan, frontage angles, piers and bridge approaches.

### Streets and blocks

In `network()`, add named junctions in metres, with east along +X and
south along +Z. Join them with straight segments or cubic Bézier curves.
Split a road at each connection, including the stem of a T junction.
The runway needs an unobstructed north approach. The western highway
passes south of it. Headland and Breakwater connect the market to the
island. Estuary Bridge carries the through route to the eastern mainland.

[roads.json](Data/roads.json) supplies the render and surface meshes.
Samples carry X, Z, height and a bridge flag. A continuous join carries
the same pavement through a change of surface. The flag marks the rail
and support run between ramps. Streets, avenues and bridges use asphalt
ribbons with longitudinal wear. StreetBlockRenderer batches painted
markings, drains, dirt and repairs. Bridge decks and rails share samples
with the driving, walking and vessel clearance queries.

`parcels()` traces the closed faces of the street network. It offsets each
edge by the carriageway half-width, rounds the corners, reserves the market
circle and triangulates the resulting concave polygon. The outline, inner
curb and inset walking loop share that geometry. Each face gets one patrol.
`streetscape()` uses the curb direction to place Scener benches, lights,
planters and service equipment, with space for the walking loop.

`lots()` uses the IDs, building definitions, seeds and businesses in
[district.json](Data/district.json) as inputs. It rewrites placement X, Z,
yaw and local frontage. The old row and column strings in placement IDs
are stable art references. Moving a building never requires renaming it.
Edit the anchors for bespoke corners and mission sites in the script.
Other lots use a chord as wide as the facade, a sidewalk setback and
rotated footprint tests against neighbors. Yaw turns local +Z toward +X.
The door, room furnishings, wall collision, camera and map use that pose.

### Navigation cells

Traffic loads [nodes27.json](Data/Traffic/nodes27.json) and
[nodes28.json](Data/Traffic/nodes28.json) independently of the visible
road samples. These are Harbor JSON files. They use an 8 × 8 address
space with 750 m cells and row-major IDs. Local (0, 0) is halfway down
row 3 on the boundary of columns 3 and 4. The two cells span X from
−750 to 750 and Z from −375 to 375. The detailed district occupies the
middle of this strip. The rest holds open terrain, water and through roads.

The cooker emits a graph of named nodes and edges. An edge belongs to
the cell of its starting node and may reference a node across the seam.
A circuit lists edge IDs in traversal order. A minus sign reverses an edge.
The driver offsets the path into the right lane and rounds the turns.
Edit `navigation()` for traffic-only changes. Edit `network()` when
the geometry and traffic should change together.

### Street materials

Asphalt and paving decode from 512 px source tiles to 256 × 256 at runtime.
Both repeat every 2 m. The 128 px curb repeats every metre and the
1024 px sand every 8 m. All follow the [same density rule](CITY_GUIDE.md#keep-tiled-textures-at-128-texels-per-metre)
as the building materials. The street shader samples the CC0 Concrete
Floor 02 photograph already used on [buildings](FACADES.md) at two larger
scales for uneven fading and aggregate. Wheel wear follows the traffic
lanes and runs around Market Circle. These affect diffuse colour before
lighting so the street retains its shadows.

## Reproduce the textures

Put the [Worn Asphalt 1K JPG diffuse](https://dl.polyhaven.org/file/ph-assets/Textures/jpg/1k/worn_asphalt/worn_asphalt_diff_1k.jpg)
in a local folder as `worn_asphalt.jpg` and the
[Concrete Pavement 02 1K JPG diffuse](https://dl.polyhaven.org/file/ph-assets/Textures/jpg/1k/concrete_pavement_02/concrete_pavement_02_diff_1k.jpg)
as `concrete_pavement_02.jpg`. With Python and Pillow:

```sh
python3 Games/HarborDistrict/Tools/cook-street-block.py /path/to/inputs Games/HarborDistrict/Data/StreetBlock
```

[Worn Asphalt](https://polyhaven.com/a/worn_asphalt) is by Amal Kumar and
[Concrete Pavement 02](https://polyhaven.com/a/concrete_pavement_02) is by
Charlotte Baglioni. Both originals are [CC0](https://polyhaven.com/license).
The cooker grades the two photo diffuse maps and derives transparent
weathering, road-paint masks, and the iron-grate detail from their grain.

## What was measured in GTA III PC

Inspection of the existing local disc was read-only. Portland's
`ind_customroad040` uses `road_yellowline256hv`: its yellow line is baked
into the asphalt, while curb faces, sidewalk, cracks and the utility cover
use their own mesh faces and materials. The textures sampled for this PC
build were 64 × 64 despite size-like numbers in their names.
`CrossRoadn1` instead uses a blank asphalt tile plus thin faces with the
`dirtywhite` marking texture. Those faces sit about 7 mm over the road;
the curb is modeled and the sidewalk top is about 15 cm above it.

IDE files identify models and texture dictionaries, IPL files place them
in world space, and COL holds independent collision models. The same
IDE also has explicit car and pedestrian path definitions. AI does not
follow asphalt pixels. [OpenRW's IDE loader](https://github.com/rwengine/openrw/blob/main/rwengine/src/loaders/LoaderIDE.cpp)
is an independent implementation reference for that side of the format.

## Mercer Exchange

Mercer keeps its original authored furniture and planting offsets between
the −48 m and 0 m crossings. Its pavement is generated from the same
street network as the other blocks. The rectangular block fixture is
still used for validating the local prop kit.

Authored blocks list their own `furnishings`. The [street prop guide](Tools/STREET_PROPS.md)
describes the generated curb layout on other blocks and the shared lighting.
Measure `x` and `z` from the
north-west road crossing of that block. The `halfWidth` and `halfDepth`
values describe the ground footprint along world X and Z after applying
`yaw` in radians. A stacked object has a positive `lift` above the slab.
Only ground-level entries block walkers. Existing plantings use absolute
district coordinates. The [street review](Tests/StreetPropsReview.swift)
checks the mesh poses at both detail levels and walks the patrol loop.

Street trees, palms and shrubs use shared Scener generator meshes.
Tapered wood supports double-sided photo cutouts. Smooth crown normals
keep the lighting continuous as the camera passes the cards. The cooker
bakes sky visibility through the leaves. The same cutouts shape the
silhouette and the sun shadow at both detail levels.
See [foliage sources](Tools/FOLIAGE.md) for CC0 photo provenance,
the cooker, placement and triangle counts. Add one adjoining cell next and check
the crossing, curb elevations, and sightlines before expanding again.

## Moving actors and shadows

Cars and people cast geometry-driven shadows from the directional light.
Do not add projected disk or tire blobs under either. The static pavement
and façade ambient occlusion below is unaffected. On Mac,
`Tests/check-actor-shadows.sh` checks that actor meshes are valid scene-light casters and the retired
shadow geometry is absent.

### Static vertex AO

All blocks sample the surrounding buildings when assembling their pavement.
At each vertex, 32 horizontal rays determine the skyline within an 8 m
hemisphere. Each ray integrates the cosine-weighted elevation arc using
sin² of its elevation. The highest horizon masks overlapping buildings.
A raised porch preserves the open interval beneath its lintel. The same
10.5% bounce floor applies to walls and pavement.

The slab grid follows lot edges. Intervals up to 4 m across have samples
at most 0.5 m apart. Wider intervals use a maximum 1.25 m step. Adjacent
cells reuse vertices. The original rounded curb outline, world-space UVs,
foot height and collision stay fixed. Vertex colors are baked once at
scene construction. Directional shadows remain independent.

Run `Tests/check-street-ao-render.sh` on a Mac with Metal to compare the same
alley shot with and without vertex colors and with sun shadows disabled.

Façades use a separate directional sky estimate. A vertical façade samples 15
weighted directions **in front of it** and integrates the visible sky above the
nearest building silhouettes. An opposing wall three metres away blocks much
more than a distant one across a street. A building behind the receiver casts
no ambient shade on that face. A low bounce floor retains texture detail rather
than blacking out enclosed passages. Face colors are baked into both detail
levels, including the procedural walls and window trim on the authored block;
photography and the sunlight settings stay unchanged. Wider panels are split
only to give the light gradient places to interpolate. The same renderer test
also compares alley and open-side walls with only ambient lighting enabled.

### What to borrow from Tessera's UFO: Aftermath town maps

Reference-only review: Tessera's native viewer renders the original
West Europe and Small Plain Town tilesets. Compare its
`renders/ufo-west-europe-4x4.png`, `ufo-small-town-3x3.png`, and the
matched lightmap/no-lightmap views. They're not Harbor asset sources.

- **Design a block's edges and frontage together.** Front doors, shop bays,
  workyards and curb frontage have a purpose. Tile connectors keep roads
  aligned; authored per-block groups keep the curb from becoming random
  scatter. Harbor should keep one stable set of placements per block.
- **Spend geometry on silhouette and parallax.** Cornices, bay returns and
  shutters survive a glance; minute detail belongs in photo crops. A low
  camera needs more geometry around a bench, stop, and entrance than the
  tactical overhead camera did. Use simpler silhouettes at distance.
- **Give objects a reason to be there.** Pair seating with a stop or a bin,
  put service objects near walls and loading bays, and keep doors and turns
  clear. Props should read as clusters with breathing room.
- **Keep lighting separate from material.** Tessera loads the original
  block lightmap as a distinct layer and batches geometry by material.
  Harbor can keep reusable CC0 photo textures, vertex AO and contact
  shadows today. Consider a separate low-resolution ambient bake only
  once several blocks need it, rather than baking each shadow into albedo.

The purpose is to learn placement and construction. Do not copy the original
game's meshes, atlases, lightmaps or placement coordinates into Harbor.

For the first prop palette, the evidence is the original block material
references, not simply look-alike public assets. In 51 Western Europe
blocks, 48 reference cardboard cartons, 46 trash bags, 33 benches and
five bus shelters. In 53 America blocks, 43 reference lamps, 43 bins and
42 street signs. These are counts of blocks that use the relevant texture,
not counts of placed objects. Western Europe `05_00.ublck` provides a
practical example: four benches along one edge in pairs with a gap, a
separate service cluster with drums and bags, and a shelter with bins
and a phone booth. Harbor's set uses those roles, not those placements.

Tessera's `viewer/UFOBlock.m` imports the original second UV set and
combines materials by block. Its modern light profile in `viewer/main.m`
uses a shared sun shadow map, ambient sky and ground bounce; that is
different from replaying the old baked lighting. Harbor has separate
road/prop materials and its own AO, so none of those lightmaps ship here.

## Coast

The coastal photographs in `Data/Coast` use the [Poly Haven CC0 license](https://polyhaven.com/license).

| File | Source | Preparation |
|---|---|---|
| grass.jpg | [Leafy Grass](https://polyhaven.com/a/leafy_grass) by Charlotte Baglioni, CC0 | Original 1K diffuse JPEG on the inland verges and the shoulders of the through roads |
| sand.jpg | [Aerial Beach 01](https://polyhaven.com/a/aerial_beach_01) by Rob Tuytel | Original 1K diffuse JPEG |
| canvas.jpg | [Fabric Pattern 07](https://polyhaven.com/a/fabric_pattern_07) by Rob Tuytel | 1K col_1 JPEG reduced to 256 × 256 for the parasols and towels |
| sky.jpg | [Kloofendal 48d Partly Cloudy (Pure Sky)](https://polyhaven.com/a/kloofendal_48d_partly_cloudy_puresky) by Greg Zaal and Jarod Guest | Equirectangular panorama reduced to 2048 × 1024, JPEG quality 89 |

Coast supplies the walking surface, shore mesh samples and water depth.
The ocean follows the camera beyond its far plane. Its shader samples the
panorama using world-space reflections and varies the surf with water depth.
The beach palms use the street bark and a dedicated palm photograph.
Both detail levels follow the same curved frond profiles.
The parasol poles, boats, liners and pier fittings reuse the
[Metal Plate 02 photograph documented in the facade catalog](FACADES.md).
The wake ribbons sample the same sky panorama as the water.

## Ship paint and street art

The two photographs below are CC0. The third file in `Data/Waterfront`,
`signs.jpg`, contains [six original ImageGen designs](Art/Waterfront/README.md)
used for lettering and emblems on separate storefront boards.

| Asset | Source | Preparation and use |
|---|---|---|
| blue-metal.jpg | [Blue Metal Plate](https://polyhaven.com/a/blue_metal_plate) by Rob Tuytel, [Poly Haven license](https://polyhaven.com/license) | Original 1K diffuse JPEG. The hull and superstructure use the plate seams and surface wear with separate paint colors, sky reflections and a wet waterline. |
| mural.jpg | [Colorful wall graffiti](https://commons.wikimedia.org/wiki/File:Colorful_wall_graffiti_(Unsplash).jpg) by Scott Webb, CC0 via Wikimedia Commons | Crop the original 3956 × 5934 photo at x 48, y 3610 to 3840 × 2048. Resize to 1024 × 512 at JPEG quality 90. The painted masonry fills selected ground-floor wall sections and the print in residential rooms. |

A placement's optional `muralSide` follows the same local side order as the
photo facade catalog. The entrance planner leaves that wall available for art.
