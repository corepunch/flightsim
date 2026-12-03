# Terrain rendering references

Sources behind the procedural terrain in `Sources/Render/Terrain.m` and
`Resources/Shaders/Terrain*.metal`, and what shipped flight and air-combat games
have published about their own terrain. The Dawn Patrol flyover experiments at
the end record what we measured and how to reproduce the comparisons.

## What the current code is built on

| Reference | What it gives us |
|---|---|
| Losasso, Hoppe — *Geometry Clipmaps: Terrain Rendering Using Nested Regular Grids*, SIGGRAPH 2004. [hhoppe.com/proj/geomclipmap](https://hhoppe.com/proj/geomclipmap/) | Nested rings of one grid following the camera; the ring layout in `Terrain.m`. |
| Asirvatham, Hoppe — *Terrain Rendering Using GPU-Based Geometry Clipmaps*, GPU Gems 2 ch. 2, 2005. [developer.nvidia.com](https://developer.nvidia.com/gpugems/gpugems2/part-i-geometric-complexity/chapter-2-terrain-rendering-using-gpu-based-geometry), [PDF](https://hhoppe.com/gpugcm.pdf), [GDC 2005 slides](https://download.nvidia.com/developer/presentations/2005/GDC/Sponsored_Day/GPUTerrain.pdf), [sample code](https://github.com/QianMo/GPU-Gems-Book-Source-Code/tree/master/GPU-Gems-2-CD-Content/Geometric_Complexity/Ch_02_Terrain_Rendering_using_GPU-Based_Geometry_Clipmaps) | Vertex-shader displacement, the "finest ring ≈ half the camera height" rule. |
| Strugar — *Continuous Distance-Dependent Level of Detail for Rendering Heightmaps (CDLOD)*, 2010. [github.com/fstrugar/CDLOD](https://github.com/fstrugar/CDLOD) | The edge morph that removes seams and T-junctions between rings; the height morphs between map levels with it. |
| Tanner, Migdal, Jones — *The Clipmap: A Virtual Mipmap*, SIGGRAPH 1998. [PDF](https://dl.acm.org/doi/pdf/10.1145/280814.280855) | The ground maps: nested windows of a lit ground image and a height map, one per power-of-two spacing, held as tori that scroll with the camera; `groundBake` fills in the texels that come into view. The procedural surface runs once per texel, not per pixel per frame. |

## What flight and air-combat games published

### Ace Combat 04 — Namco

- Map lead Masato Kanno confirmed that Ace Combat 04 used satellite photographs
  for its terrain. The game credits Japan Space Imaging Corporation and Space
  Imaging LLC. The specific photographs used in Map 001 remain unidentified.
  [Developer interview](https://igda.jp/?p=1951) ·
  [In-game credits](https://www.mobygames.com/game/6192/ace-combat-04-shattered-skies/credits/ps2/)
- The extracted map format places 32 × 32 height patches on a 16 × 16 grid. The
  ground uses a separate placement grid which references groups of 64 × 64 indexed
  textures. Group entries can mirror a tile on either axis. Forest canopy is
  visible in the ground imagery. The map viewer draws markers for the separate
  scenery table, so its code does not establish how the original game draws
  standing trees or which textures those draws bind.
  [acanalysis map reader](https://github.com/ArthurRichard/acanalysis/blob/da3c9a76b4a9052f750556d42cb42e6e0707c1fc/AC4_3DWIN2/AC4Map.cpp)
- Map 001's extracted `tiles.png` is a 2048 × 1856 atlas laid out in storage
  order, so it reads as scattered pieces: a patch's 16 new tiles per row wrap
  inside the atlas's 32-tile rows, which shows the airfield twice side by side.
  The placement data lays out 908 stored tiles across 65,536 cells,
  yielding a 256 × 256 cell map. Reassembling the tiles puts the lake and
  airfield in their map locations and shows where the countryside repeats.
  Neither 2048-pixel image in `extracted/terrain/` is a texture the game
  holds: `tiles.png` is the extractor's sheet of the stored tiles, and
  `ground.jpg` is its own reassembly of the map at 8 pixels per tile.
  The exporter scales the whole map to `--size`, or writes a window of the
  16 × 16 patch grid; `--size 16384` keeps every source texel, 1024 pixels per
  patch. The second command is the reference to hold generated tiles against.
  [Overhead exporter](Tools/export-terrain-overhead.py)

  ```sh
  cd references/ace-combat-4
  python3 ../../Tools/export-terrain-overhead.py extracted/terrain/map-001/tiles.png \
    extracted/terrain-native/map-001.zip overhead/map-001-overhead-8k.png
  python3 ../../Tools/export-terrain-overhead.py extracted/terrain/map-001/tiles.png \
    extracted/terrain-native/map-001.zip overhead/map-001-hero-native.png \
    --size 16384 --patches 6 4 4 4
  ```
- In the captured Tango Line river stretch, seven consecutive river cells
  have zero elevation at all nine height samples per cell, including the land
  within those cells. The indexed texture carries alpha values of 128 for
  opaque land and 64 for half-blended water. The captured terrain draws had
  alpha testing disabled and used `D + (S - D) × As / 128` for the color
  blend, where `S` is the source color, `D` is the destination color and
  `As` is the source alpha byte. These observations apply to the sampled
  stretch and frame.
- The native port's renderer work found that distant terrain uses the smaller
  mip levels of the terrain texture cache.
  [Ace Combat 04 PC port notes](https://github.com/PresidentRaptor/Ace-Combat-04-PC-Port#what-was-fixed-for-ac4)

Local Ace Combat 04 references live under `references/ace-combat-4/`, which Git
ignores. `extracted/` holds the Downloads extraction, `gs/` holds frame dumps
and draw traces, `emulator-captures/` holds the original screenshots and dumps
from the emulator, and `overhead/` holds the reassembled overhead maps.

### War Thunder — Gaijin, Dagor Engine

- [Dagor Engine 5.0: New landscape creation technology](https://warthunder.com/en/news/5341-development-dagor-engine-5-0-new-landscape-creation-technology-en/) (2018). Heightmap plus per-material albedo, normal, roughness, AO and a ground-type map (grass, sand, dirt); displacement for ruts and puddles; works at every quality level including ultra-low.
- [Dagor Engine 5.0: Displacement mapping, mud and puddles](https://warthunder.com/en/news/5310-development-dagor-engine-5-0-displacement-mapping-mud-and-puddles-en).
- [Dagor Engine 5.0: Weather and environment: rain, fog, clouds and sun](https://warthunder.com/en/news/5318-in-development-dagor-engine-5-0-weather-and-environment-rain-fog-clouds-and-sun-en).
- [Dagor Engine 6.5: New surface rendering](https://warthunder.com/en/news/7585-development-dagor-engine-6-5-new-surface-rendering-en) (2022). Micro-shadows, reflectance and AO for ground materials, with before/after screenshots.
- [Dagor Engine documentation](https://gaijinentertainment.github.io/DagorEngine/index.html) — the engine is open source; landmesh, clipmap and shader code of a shipping air-combat game that also has a mobile client.

### Ace Combat 7 — Project Aces

- Masato Kanno, *Regarding Ace Combat 7's Revolution of the Sky*, CEDEC 2019. [English translation](https://www.skywardfm.com/post/cedec-2019-presentation-regarding-ace-combat-7-s-revolution-of-the-sky), [slides](https://www.skywardfm.com/cedec-2019-1). Unreal Engine 4 with trueSKY; authored terrain, the effort is in volumetric clouds.
- [Ace Combat 7 Dev Insight: Revolution of the Sky and Clouds](https://www.youtube.com/watch?v=Jwk3Ze2Onzs) (video).

### Microsoft Flight Simulator — Asobo

- Lionel Fuentes, *Designing the Terrain System of Flight Simulator: Representing the Earth*, GDC 2022. [GDC Vault](https://gdcvault.com/play/1027838/Advanced-Graphics-Summit-Designing-the), [slides PDF](https://media.gdcvault.com/GDC+2022/Speaker+Slides/Designing_Terrain_System_Fuentes_Lionel.pdf), [80.lv summary](https://80.lv/articles/gdc-designing-the-terrain-system-of-flight-simulator).

### Battlefield — DICE, Frostbite

- Johan Andersson, *Terrain Rendering in Frostbite Using Procedural Shader Splatting*, SIGGRAPH 2007. [PDF](https://media.contentapi.ea.com/content/dam/eacom/frostbite/files/chapter5-andersson-terrain-rendering-in-frostbite.pdf), [Frostbite page](https://careers.ea.com/frostbite/news/terrain-rendering-in-frostbite-using-procedural-shader-splatting). Closest to our approach — material decided in the shader — but driven by painted masks, heightmap slope and height, with procedural noise only breaking up tiling.

### IL-2 Sturmovik: Great Battles — 1C Game Studios

- [Developer diary index](https://forum.il2sturmovik.com/topic/168-developer-diary/), [Dev blog #332](https://il2sturmovik.com/news/765/dev-blog-332/) and later entries cover map and landscape work.

### Tiny Combat Arena — Why485

- [Devlog](https://why485.itch.io/tiny-combat-arena/devlog) — indie air-combat game; stylised terrain, written up by its single developer.

### Related terrain talks (not flight games)

- *Ghost Recon Wildlands: Terrain Tools and Technology*, GDC 2017. [GDC Vault](https://gdcvault.com/play/1024029/-Ghost-Recon-Wildlands-Terrain).
- *Terrain Rendering in Far Cry 5*, GDC 2018. [GDC Vault](https://www.gdcvault.com/play/1025480/Terrain-Rendering-in-Far-Cry).

## Reverse engineering

- Adrian Courrèges, [Graphics studies compilation](https://www.adriancourreges.com/blog/2020/12/29/graphics-studies-compilation/) — index of frame breakdowns of shipped games. No published frame analysis of an air-combat title was found.
- [RenderDoc](https://renderdoc.org/) — the tool those studies use; capture a frame of any of the above on PC to see draw order, terrain draws and texture inputs.

## The common pattern

Every shipped title above renders an **authored or measured heightmap** with a
**material/type map** and **tiled detail textures**, and uses procedural noise only
as a modifier: splat blending, micro-detail, displacement. `TerrainCommon.metal`
still computes landform, erosion, parcels, roads, forest and albedo from noise alone,
but into the clipmap's ground maps as they scroll, so a frame samples textures as
those games do; the finest map is a metre per texel, coarser ones blur with distance
where a tiled detail texture would keep them sharp.

## Dawn Patrol atlas flyover

The full-size river-valley prototype covers 5.12 × 5.12 km at our preview
scale. A 256 × 256 layout assigns one atlas slot to each 20 m cell. The 2K
atlas stores each generated tile once. The default seed uses 861 tile variants
across 65,536 cells. Neighboring tiles share their edge texels, and the atlas
adds gutters for filtering.
[GPU Gems 2: Tile-Based Texture Mapping](https://developer.nvidia.com/gpugems/gpugems2/part-ii-shading-lighting-and-shadows/chapter-12-tile-based-texture-mapping)

| Ground color on the full map | Pixels across a 20 m cell | Metres per texel |
|---|---:|---:|
| Single 2048 × 2048 image | 8 | 2.5 |
| Generated 2048 × 2048 atlas | 60 usable within each 64-pixel slot | 0.33 |
| Ace Combat 04 reference tile | 64 | 0.31 |

The initial comparison used identical terrain heights, camera, trees and
water mask. Reusing the atlas made the ground visibly sharper at the same
ground-color texture dimensions. This is a visual comparison. Atlas seams use
duplicate vertices in the preview mesh, and frame-time impact has yet to be
measured.

The current atlas flyover uses a shoreline mask at tile resolution. The shader blends
the authored water colors with the captured PS2 alpha weights in byte color
space. The brown bank varies in width and has gaps where grass reaches the
water. The river shares the flat floodplain height.

### Map authoring

Use seeded procedural generation for Dawn Patrol maps so we can make many
distinct layouts with low authoring cost. The generator produces the
heightmap, terrain tile atlas and placement table, shoreline mask and pine
placement data. The terrain tiles in this prototype are generated artwork.

France's IGN BD ORTHO offers 20 cm aerial orthophotos under Open Licence 2.0.
It is a source for reference or optional photo-derived artwork. Woodland,
farmland and exposed rock can be cropped and color-graded into reusable tiles
when a map calls for it. [IGN imagery and downloads](https://www.data.gouv.fr/datasets/bd-ortho-r)

### Reproduce the flyover

The [generator](Tools/generate-river-valley.py) needs Python, NumPy and Pillow.
Build Dawn Patrol to bake the SE5a model for the preview. From the repository
root, render the two versions with the same seed and camera.

```sh
make macos GAME=DawnPatrol
make build/tools/TerrainPreview
python3 Tools/generate-river-valley.py build/TerrainFlat
python3 Tools/generate-river-valley.py build/TerrainAtlas --atlas
build/tools/TerrainPreview reference build/TerrainFlat 1440 810 \
  build/TerrainFlat/terrain.glb '' build/TerrainFlat/look.json
build/tools/TerrainPreview reference build/TerrainAtlas 1440 810 \
  build/TerrainAtlas/terrain.glb '' build/TerrainAtlas/look.json
```

Each output folder contains `ac04-flyover.png` and a SceneKit scene
(`ac04-ground.scn`) that can be passed to the ship preview via `r_previewMap`.

## Satellite-style tile maps

[Tools/generate-satellite-map.py](Tools/generate-satellite-map.py) and the
[satmap](Tools/satmap) package generate a ground map in the Ace Combat 04
layout: a 256 × 256 cell placement table over an indexed atlas of 64 × 64
tiles, with a heightmap of two samples per cell. The imagery is generated
artwork; no photograph or extracted texel goes into it. The reference's
continuous overhead image supplied measurements only: tone quantiles, woodland
share and how woodland follows height.

### How the tiles are reused

Map 001 fills its 256 patch slots with 11 patches. Patch 2 is the commonest,
in 69 slots. Seven others differ from it in 39 to 148 of their 196 interior
tiles and share the rest. Three patches are used once: the airfield, the lake
below it and a depot. Texels are continuous across every patch border on the
map: the colour step across a seam is no larger than between neighbouring
texels inside a tile. The patches are not freely interchangeable, though. The
lake runs from the airfield patch into the one below, and patches 5 and 7
carry a feature across their bottom edge, so only patches 5 and 6 appear
beneath them; patch 2 in that place would nearly double the step. That is the
edge constraint of Wang tiles, with more than one colour on some edges.
[Wang Tiles for Image and Texture Generation](https://kops.uni-konstanz.de/server/api/core/bitstreams/f74fb7e3-333f-43ac-91a7-9cbd26527d60/content)

The generator uses the simplest case, one edge colour: every patch keeps the
base's ring of border tiles, so any patch can lie beside any other. Its
patches come from stamps: a hill, a ridge, a plain, new crops, a village, a
lake, an airfield. A stamp edits a layer, never the finished picture, and
never the ring. Stamps that keep out of
each other's way combine freely and cost their tiles once, so five stamps pay
for eight countryside patches. Each run checks that every patch kept the
base's border tiles and border heights and reassembles exactly from the atlas.

### Layers

| Layer | Method |
|---|---|
| Relief | Spectral noise with a ridge term; the lowest third is level plain, as in the reference's height samples. |
| Roads and blocks | Voronoi cells over jittered sites, found in warped coordinates so borders curve ([domain warping](https://iquilezles.org/articles/warp/)). Blocks never change between patches, so roads always meet. |
| Parcels | Each block is ruled into uneven strips cut across at uneven spacing, which gives only T-junctions, the property of the T-tessellation models of farmland. [Kiêu et al. 2013](https://arxiv.org/pdf/1302.1809) |
| Woodland | Height plus noise, then squared off to whole parcels where it meets farmland. |
| Settlements | Whole house plots near roads; farmyards in a few large parcels. |
| Colour | A parcel's tone is a quantile of the reference's farmland tones, correlated along its strip and within its block; drill rows, hedges with trees, tracks. |
| Light | Hillshade from the north-west, cast shadows from woods, hedges and houses, canopy shaded by slope. |
| Airfield | Drawn as a plan, then weathered by material: bare earth beside pavement, rubber on the runway, slab tones and stains on concrete. |
| Camera | Supersampled, blurred by 0.3 texel, sensor grain, then one 256-colour palette for the map with no dithering, which would stop equal tiles from being stored once. Water texels take their own palette entries with half alpha. |

### Measured against the reference

Both columns are the four by four patches around the airfield, at native
resolution. Colours are 8-bit RGB.

| | Map 001 | Generated, seed 4 |
|---|---|---|
| Stored tiles | 908 | 680 |
| Woodland share | 0.38 | 0.41 |
| Field tone, median | 80, 88, 60 | 82, 91, 62 |
| Field tone, 5th to 95th percentile | 53, 63, 45 to 108, 115, 81 | 54, 63, 43 to 130, 116, 85 |
| Canopy mean | 47, 58, 40 | 45, 56, 38 |
| Fine detail in farmland, luminance std | 15.6 | 11.8 |
| Fine detail in canopy, luminance std | 12.2 | 13.6 |
| Level share of height samples | 0.31 | 0.33 |

Known gaps: farmland has less fine detail than the photograph, villages are
sparser and simpler, roads ignore slope, there are no streams, and the whole
map shows the base patch's repeat more plainly than Map 001 does. The atlas
has no gutters, as the extracted one has none; `TerrainPreview` and the game
do not read these files yet.

### Reproduce

The generator needs Python, NumPy and Pillow; comparing needs only Pillow. A
run takes about a minute, or 12 seconds with `--supersample 1`.

```sh
python3 Tools/generate-satellite-map.py generate build/SatelliteMap --seed 4
python3 Tools/generate-satellite-map.py compare \
  references/ace-combat-4/overhead/map-001-hero-native.png \
  build/SatelliteMap/hero.png build/SatelliteMap/compare-hero.png
python3 Tools/generate-satellite-map.py compare \
  references/ace-combat-4/extracted/terrain/map-001/tiles.png \
  build/SatelliteMap/tiles.png build/SatelliteMap/compare-atlas.png
```

The output folder holds `tiles.png`, `layout.png` (16-bit entries: tile number,
bit 10 mirrors, bit 11 flips), `heightmap.png` (16-bit centimetres, 513 × 513),
`map.json`, and two previews: `hero.png` for the comparison above and
`overhead.png` for the whole map.

## Dawn Patrol fixed terrain comparison

The comparison uses Dawn Patrol's ground cover rules for both passes. The fixed
mode bakes world-centred height and colour maps once, with an 8 m finest texel.
The map carries forest cover at distance. Nearby trees use two alpha-cutout
textures baked from Dawn Patrol's own conifer and broadleaf shapes and a 10 m
finest placement grid. Both passes keep the geometry clipmap and sky. A production
map can bake the same height, ground colour and forest coverage into authored
tiles ahead of time, then sample a local detail texture near the aircraft.

`build/tools/TerrainPreview compare build/TerrainComparison 1280 720` captures the
same five camera poses and reports warmed terrain-and-sky frame times over small
camera steps. The timings exclude gameplay and the post-processing pass. In the
game, `r_terrainFixed 1` selects the comparison mode on the next terrain load.
