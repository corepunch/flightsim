# Cold Return trooper armor studies

The [Sentry production notes](../models/README.md#enemy-design-and-production) are the
reference for this pass. Its diffuse starts from detailed ImageGen paint,
unlike the initial marine builder's flat material colors and procedural
speckle. Keep major volumes in the mesh and keep seams, chipped enamel and
markings in the diffuse. These are review assets; they do not replace the
runtime squad.

| Study | Shape change | Finish |
| --- | --- | --- |
| Bulwark | Broad shells, wide rectangular radiator pack | Brick red, cream service stripe |
| Warden | Compact corporal armor, comms mast and side receiver | Olive enamel, unit ticks |
| Breaker | Six-sided armor, split visor, twin heavy canisters | Rust red, amber chevrons |
| Medic | Rounded shell, broad glass and rescue pack | Wine red, pale service stripe |
| Specter | Narrow chamfered armor and shallow battery | Oxide red, graphite band |
| Forge | Heavy dome, twin cooling chimneys and chest exchanger | Burnt red, yellow safety stripe |

Geometry is built around the canonical 65-joint Mixamo bind. Each rigid
piece is attached to one joint and each suit is privately packaged with its
own packed 512 × 512 diffuse. The generator is independent of the runtime
marine cooker. It uses the same lofts, real UV islands, packing, edge
bleed and USD export as the robot builders. No Blender or new skeleton.

[The high-resolution paint source](../art/TrooperStudiesPaint.jpg) was made
with built-in ImageGen, using original Sentry paint as a style reference.
It is a six-field flat material sheet, not a rendered body or a projection.
The generator maps enamel and large markings separately, samples the
original Sentry paint for dark hardware, grilles and optics, clips to the
actual chart polygons, and bleeds each chart before embedding. This pass
uses material swatches mapped into the guide, not bespoke whole-unwrap
paint for every suit. No StarCraft assets or insignia are included.

ImageGen brief: square 3×2 flat albedo sheet; no gutter, labels, perspective
or lighting; use irregular chipped enamel, exposed metal and scratches
with broad painted stripes or ticks. In row order: brick red/cream, olive,
rust red/ochre, wine/cream, oxide/graphite, burnt red/yellow.

From the repo root, with Pillow, Apple's USD tools, and an authorized local Mixamo cache containing the pinned idle package:

```sh
python3 games/signal-breach/tools/build-trooper-studies.py \
  --paint games/signal-breach/art/TrooperStudiesPaint.jpg \
  --out /tmp/ColdReturnTrooperStudies \
  --mixamo-cache /path/to/authorized-mixamo-cache
```

Pass `--only bulwark` (or any study name) to build one review asset.
The current comparison posed all six in the imported Mixamo Rifle Aiming
Idle using SceneKit. This is not a full animation or hardware playtest.
