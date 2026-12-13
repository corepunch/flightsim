# Harbor District planting sources and production

The foliage atlas uses cropped, rotated and layered versions of the
following photo cutouts. The underlying subject textures are all CC0; no
GTA, SpeedTree, or third-party models are included.

| Source input name | Creator / original | License |
|---|---|---|
| `branch_10.png` | [para (paramecij), vegetation_tree_branch_10.png](https://opengameart.org/node/15583) | [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) |
| `branch_14.png` | [para (paramecij), vegetation_tree_branch_14.png](https://opengameart.org/node/15568) | CC0 1.0 |
| `branch_16b.png` | [para (paramecij), vegetation_tree_branch_16b.png](https://opengameart.org/node/15585) | CC0 1.0 |
| `tree_bark_03.jpg` | [Rob Tuytel, Tree Bark 03](https://polyhaven.com/a/tree_bark_03), 1K diffuse JPG | CC0 1.0 |

Put the downloaded files in an offline authoring directory using the
short names above, then run with Python and Pillow:

```sh
python3 Games/HarborDistrict/Tools/cook-block-foliage.py /path/to/sources Games/HarborDistrict/Data/Foliage
```

The game loads only cooked textures (one 512px RGBA atlas and two small
JPGs). Dirt uses a toned bark sample; it is not stock soil imagery.
Transparent texels retain nearby foliage color, and alpha-tested custom
card geometry writes depth without transparency sorting. The trunk and
true three-level branching are seeded and share positions between LODs.
Sparse shrubs use the same material, different photo composite, and
lower, smaller intersecting cards. Nearby and distant crowns each
render as one batch per tree or shrub. All city blocks share this renderer. The authored schedule replaces generated
spots where present. The foliage test checks 22 trees and 8 shrubs at both LODs.
