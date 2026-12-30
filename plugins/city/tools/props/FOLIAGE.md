# Harbor District planting sources and production

The foliage atlas layers cropped and rotated twigs from a CC0 photograph.
Harbor uses original models and the following photo sources.

| Source input name | Creator / original | License |
|---|---|---|
| `branch_10.png` | [para (paramecij), vegetation_tree_branch_10.png](https://opengameart.org/node/15583) | [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) |
| `tree_bark_03.jpg` | [Rob Tuytel, Tree Bark 03](https://polyhaven.com/a/tree_bark_03), 1K diffuse JPG | CC0 1.0 |
| `Palm_fronds.jpg` | [Palm fronds, Mark Buckawicki](https://commons.wikimedia.org/wiki/File:Palm_fronds.jpg), original 960 × 720 photo | CC0 1.0 |

Put the downloaded files in an offline authoring directory using the
short names above. Use Python with Pillow for the atlas and the Objective-C cooker on macOS for the frond.

```sh
python3 plugins/city/tools/props/cook-block-foliage.py /path/to/sources games/harbor-district/data/foliage
make build/tools/cook-palm
build/tools/cook-palm /path/to/sources/Palm_fronds.jpg games/harbor-district/data/foliage/palm-frond.png
```

The 512 × 512 atlas holds three tree clumps and one shrub clump. Keep the
twigs at a consistent scale and leave gaps between their tips. Use
`--atlas-only` to rebuild from `branch_10.png` alone. Repack the models
whenever the atlas changes because the cooker reads its alpha channel.
The 128 × 256 frond uses strips cut along six folds in the palm photograph.
Its base is at the bottom. Dirt uses a toned bark sample.

## Generate the models

The [plant library](../scener/foliage.xml) gives matching wood and leaf nodes the
same dimensions and seed. Edit the [nine prefabs](../scener/prefabs/foliage)
in centimetres, +Y up, with the ground at zero. The Scener foliage generator
runs offline. The viewport displays the support geometry. Harbor applies
the cutouts, so review the final silhouettes in the game renderer.

Run from games/harbor-district with the sibling Orion checkout.

```sh
ui=$(cd ../../../mapview/ui && pwd)
make -C "$ui" scener
export DYLD_LIBRARY_PATH="$ui/build/lib"
export SCENER_GENERATOR_PATH="$ui/build/generators"
export SCENER_EXPORTER_PATH="$ui/build/exporters"
python3 -B ../../plugins/city/tools/props/pack_foliage.py --scener "$ui/build/bin/scener"
python3 -B ../../plugins/city/tools/props/pack_foliage.py --scener "$ui/build/bin/scener" --check
bash ../../plugins/city/tests/check-foliage-render.sh /path/to/review
```

[The cooker](pack_foliage.py) asks Scener for both levels from each preset,
validates them and exports OBJ to a temporary directory. Each HPR5 stores
wood in slot 0 and cutouts in slot 1. The game shares geometry and materials
across placements. It switches out at 43 m and back in at 34 m.

| Family | Triangles near / far | Design |
|---|---:|---|
| Shade tree | 116 / 40 | Tapered limbs and 18 / 8 crown cards |
| Palm | 124 / 80 | 14 curved frond strips with three / two spans |
| Bush | 20 / 8 | 10 / 4 tilted cards sharing a low crown |

On the local San Andreas PC disc, palm 620 has 44 trunk triangles and
two intersecting crown cards.
Bush 647 has 16 cards, with darker vertices toward the ground. Bush 759
uses 22 cards across two images. Street tree 792 includes a damaged mesh.
The intact geometry has 38 bark, 36 leaf and two grate triangles. The
damaged geometry adds 48 triangles to the file total. Harbor spends more
on rounded wood and arches so the forms hold up from below and in flight.

## Light the crown

Scener supplies smooth normals. The direction at a point on a spherical
shrub starts with its offset from the shrub centre. For a wide or tall
crown, divide each component by the corresponding squared radius, add a
small upward bias and normalize. Trees blend the whole crown centre
with the branch cluster centre (68% and 32%). All cards in a cluster
share that centre across both levels. Palm normals follow the midrib
tangent and twist. Preserve the exported normals through cooking.

[BlockPlantRenderer](../../render/BlockPlantRenderer.m) transforms these
directions with the normal matrix before face orientation can flip them.
A double-sided foliage material clips alpha below 0.435, writes depth,
wraps diffuse light around the canopy and transmits a fraction of backlight.

### Skylight inside the crown

For trees and shrubs the cooker samples 64 directions across the sky at
each vertex, using the near crown as the occluder for both levels. A ray
passes through gaps in the alpha mask. Each sample on a card moves inward
from the transparent corner toward the leaves. Wood uses the actual vertex
position. The squared fraction of visible sky with a 14% bounce floor gives
a grayscale vertex colour. This lets two branches at the same height have
different brightness. The game pays no ray tracing cost. Palms retain a
base-to-tip gradient on each frond.

### Sun shadows

Each detail level uses one mesh with separate materials for wood and
leaves. The fragment modifier discards transparent texels in both the
camera and shadow passes. In SceneKit on Metal, moving that discard to
the surface modifier leaves a rectangular shadow. The untextured Scener
preview disables card shadows because it lacks the game mask.

[The render review](../../tests/FoliageReview.m) projects a real frond
onto a wall and tests both the shaded midrib and clear corners. Check
the Shade, Reverse and Shrubs views for gaps, dark inner branches and
exposed tips. The Metal volume pass projects each card along sunlight
and samples the same diffuse alpha at the visible receiver. The extrusion
ends just below the lowest streamed terrain.

### Rendering references

- SpeedTree describes [leaf and frond normals](https://docs.unity.com/en-us/speedtree-modeler/10/lighting-leaves-and-fronds)
  and [interior ambient occlusion](https://docs.unity.com/en-us/speedtree-modeler/10/ambient-lighting)
  separately. Harbor uses its own sampling pattern and brightness curve.
- The [GTA III and Vice City IDE flag tables](https://www.grandtheftwiki.com/IDE#IDE_Flags)
  list trees among late-drawn objects and document separate shadow
  geometry in Vice City. [Multi Theft Auto’s San Andreas notes](https://wiki.multitheftauto.com/wiki/GTA%3ASA_Rendering_System)
  discuss sorting artifacts when transparent leaves overlap.
- For GTA IV, [FusionFix](https://github.com/ThirteenAG/GTAIV.EFLC.FusionFix/blob/master/readme.md)
  documents PC and console choices for leaf lighting and alpha testing.
  Its dynamic tree shadow option is a mod feature.
- [Adrian Courrèges’ GTA V frame analysis](https://www.adriancourreges.com/blog/2015/11/02/gta-v-graphics-study/)
  identifies foliage in the render buffers, shows stippling during LOD
  transitions and describes four sun shadow cascades. Harbor uses stencil volumes
  within the directional light range.

## Placement

[Street generation](../city/district.py) alternates trees and lamps along
walkable curbs. [Street activity](../city/play.py) keeps trees clear of rail supports.
The runtime
shares three tree and three palm variants. [FoliageReview](../../tests/FoliageReview.m)
checks placement, detail levels and the frond shadow. Shrub studies and the soil
sample are kept with the art sources outside the app.
