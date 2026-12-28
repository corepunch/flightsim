# Compiling static worlds

Each game provides a brush exporter or an authored map. The engine consumes
Quake III and Quake II BSPs through `BSPWorld`, a provider in `WorldScene`.
A game supplies its materials, gameplay collision, and moving objects.

## Quake III

The exporter writes an editable Quake III `.map` plus materials and runs
q3map2 for BSP, visibility and light. The resulting IBSP v46 stores its
128 × 128 RGB lightmaps in lump 14.

```sh
python3 tools/bsp/compile_q3_world.py world.json world.bsp --textures /path/to/textures --q3map2 /path/to/q3map2
```

Add `--export-dir /tmp/depot-baseq3` to retain the staged `maps`, `scripts`
and `textures` for Radiant. A material such as `industrial/zinc` resolves
to `textures/industrial/zinc` and is listed in `scripts/industrial.shader`.
The source texture directory contains the set folders and their JPEGs or PNGs.
Each optional entry in `patches` contains a
`material` and a rectangular `points` grid. Grid dimensions are odd and at
least three. Each point is `[x,y,z,u,v]` in metres with +Z up. Adjacent
quadratic spans share their end control points. Build lighting and
visibility again after editing the exported map in Radiant.

The optional `surface_lights` object maps material names to Q3Map2
`q3map_surfacelight` values. Each material listed there needs a matching
`-emit` texture, which supplies the area light colour and the additive
shader stage in the Radiant export.

Optional `ambient` and `minlight` write Quake III worldspawn fill so
enclosed rooms keep a readable bounce instead of crushed black. Values
at or below 1 are treated as 0–1 fractions. Optional `brightness` scales
the finished lightmaps. Point lights stay `[x, y, z, radius, r, g, b]`
and may add an eighth intensity value; dict lights can set `intensity`
separately from falloff radius.

Optional `spotlights` entries contain `origin` and `target` vectors in
map metres, a full cone angle in degrees as `cone`, a Q3Map2 light
`strength`, and an RGB `color`. Each emits a light and its target
entity in the exported map.

Optional `clip_boxes` contain `min` and `max` corners in map metres and a
`kind`. `playerclip` blocks player hulls. `solidclip` blocks player hulls and
shot traces. Both let q3map2 light the mesh inside the invisible brush.
The compiler emits `surfaceparm trans` for `solidclip` and `collisionOnly`
solids. Quake III's `playerclip` already passes light.

Quake III's draw vertices carry diffuse and lightmap UVs, a normal, and RGBA.
Its triangle surfaces can use vertex lighting and its moving entities query a
separate light grid. The game renderer reads static surfaces and can use
the baked vertex colors on surfaces without a lightmap. [Quake III BSP surface and vertex records](https://github.com/id-Software/Quake-III-Arena/blob/master/code/qcommon/qfiles.h)

## Quake II

The legacy toolchain runs qbsp3 for plane clipping and CSG, qvis3 for
cluster visibility, and qrad3 for direct and bounced light.

```sh
python3 tools/build-q2-tools.py /path/to/Quake-2-Tools build/tools/quake2
python3 tools/bsp/compile_world.py world.json world.bsp --textures /path/to/textures --tools build/tools/quake2
```

Pass `--lightmap-density 2` to double samples per metre. This halves the
distance between samples on each axis and leaves the authored texture
coordinates at their original scale. Use the repository's tool build
for maps whose RGB light lump exceeds the original qrad3 buffer of 2 MiB.

Pass `--lightmap-format jpeg` to store the baked samples in the optional
BSPX `LIGHTJPEG` extension when it saves space. Each chart starts on its own JPEG block with
edge padding, so neighboring charts do not bleed into one another during
encoding. The runtime restores the RGB samples and builds its usual RGBA
atlas. JPEG reduces the disk and bundle size. The atlas still needs RGBA
pixels and gutters while the scene is loaded. Use `--lightmap-format raw`
for standard Quake II lighting data that external tools can read.

The brush input uses metres with +Z up. Each item in `solids` contains a
`material` name and a list of polygon `faces` defining a closed convex
volume. A solid can override `detail` and `lightmap_scale`. Each corner has `[x,y,z,u,v,detailU,detailV]`. Coplanar polygons
can partition the same brush side for a material seam or different edge
wear. The file contains a player `start` vector and `lights` rows
`[x,y,z,range,r,g,b]`. Optional `colors` are hex sRGB values indexed by
material name for flat surfaces. Optional `ambient` sets qrad3's
ambient term. Optional `sun` contains the direction toward the sun,
qrad3 intensity, and RGB, in that order. Materials may use slash-delimited
names with corresponding filenames in the texture directory.

The BSP model, faces, and visibility use standard Quake II records. With
raw lighting, Quake II tools can read the original RGB samples directly.
The optional BSPX `MATERIALVERTS` v1
lump begins with a 32-bit version and face count. Each face has a 32-bit
first vertex and vertex count, followed by the shared array of seven
32-bit float components per corner. Its positions use Quake map units.
Corners arrive in triangle order. The standard BSP face supplies the
normal and the lightmap projection. Runtime channels are diffuse UV,
lightmap UV, then detail UV. Materials can reserve the third channel
for any game-specific detail texture.

- [Quake II BSP records](https://github.com/id-Software/Quake-2/blob/master/qcommon/qfiles.h)
- [Quake III BSP surface and vertex records](https://github.com/id-Software/Quake-III-Arena/blob/master/code/qcommon/qfiles.h)
- [Quake III surface loading and vertex colors](https://github.com/id-Software/Quake-III-Arena/blob/master/code/renderer/tr_bsp.c)
