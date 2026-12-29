# Baked patch grids for Q3 maps

Run `python3 tools/bsp/patch_grids.py <map>.bsp -o <map>.q3grid` after the final Q3 compile/light pass. The units-per-metre option must match the game (default 32). Commit the sibling packet only for a map that benefits; maps without patches need nothing. The original BSP continues to own collision, visibility, materials and baked lighting. Editing or replacing a BSP invalidates its packet. On an absent, wrong-scale, stale or damaged packet the renderer uses the original 8×8-per-span path.

The extra file is 80 header bytes plus one byte per quadratic span in the world model. Each byte stores two small subdivision counts. The map asset retains the tiny packet for renderer reconstruction; neither the fitting data nor the packet is consulted when drawing frames. Position, diffuse/lightmap UV, normal and colour streams are generated using the original control vertices, not stored a second time. No adaptive screen-space rendering, new shader, lower-resolution lightmaps or run-time seam search is involved.

The offline cook evaluates the actual reference triangles and proposed grid on their common refinement, including where their diagonals cross. It bounds maximum positional difference to 3 mm, UV difference to half a texel at 512, lightmap difference to 0.35 luxel, normal-vector difference to 0.025, and RGBA difference to one encoded level. Shared and reversed edges agree on the subdivision along the edge; ambiguous or subdivided border matches retain the old 8 steps. Final choices are checked again after seam constraints propagate. This preserves existing seams rather than welding unrelated surfaces or claiming to repair pre-existing cracks.

For example, the Grand Meridian has 624 quadratic spans in six round columns. The cook keeps up to eight subdivisions where the bases need them, but the long straight pillar shafts need only one along their height. Curve triangles fall from 79,872 to 31,488, with no change to the authored controls or collision. These are geometry counts, not measured process memory or frame rate.

Design background: the original Quake III renderer separated [curve subdivision](https://github.com/id-Software/Quake-III-Arena/blob/master/code/renderer/tr_curve.c) from [map loading and grid stitching](https://github.com/id-Software/Quake-III-Arena/blob/master/code/renderer/tr_bsp.c). This experiment instead certifies the difference against our existing renderer at cook time so a small room does no planning on the player's device.

## Native results from the shipped scene loaders

[Hosted macOS/Metal comparison](https://github.com/corepunch/flightsim/actions/runs/51826770764) uses the same compiled engine twice, changing only the optional packet. Harbor enters through the street door, takes the six ordinary indoor stops, and restores the 42,933-byte city state. The [full registered views and actual vertex/index accounting](tests/evidence/patch-grid/native-grid-report.json) and [column crop including an amplified pixel difference](tests/evidence/patch-grid/registered-column.jpg) are review evidence, not game resources.

| Grand Meridian installed world | Original | Certified |
| --- | ---: | ---: |
| Triangles | 92,192 | 43,808 |
| Vertices | 64,508 | 36,764 |
| Interleaved vertex bytes | 3,612,448 | 2,058,784 |
| Index bytes | 553,152 | 262,848 |
| Draw nodes | 38 | 38 |

The vertex and index streams together lose 1,843,968 bytes. The maximum mean absolute RGB difference across the six 1280×768 frames was 0.0101 on an 8-bit scale. Small per-pixel changes at the marble base are visible in the difference panel; these are not identical renders. The lounge frame is pixel-identical. The optimisation does not imply a matching process-footprint or frame-time change.

In the [packaged Driftline station check](tests/evidence/patch-grid/driftline-worlds.json), the Drift station went from 51,557 to 50,661 triangles and Helix from 29,863 to 29,095, with 493 and 297 draw nodes respectively in both runs. The ordinary transition via cabin and space and the original lighting assertions passed unchanged. Only these two stations and this hotel receive packets (994 bytes combined).
