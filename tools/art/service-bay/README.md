# Service bay study

A standalone Blender 5.3 lighting and geometry study. Both scenes instance the
same three-metre parts. The games do not load these files.

From the repository root, run

```sh
blender -b -t 6 --factory-startup --python-exit-code 1 \
  --python tools/art/service-bay/study.py -- build/service-bay Passage Cutaway
```

The folder receives `Service Bay.blend` and a PNG per named scene. Omit the
scene names to build only the editable master. The materials and vapour are
procedural and need no external textures.

- **Passage** looks down four bays towards the pressure door.
- **Cutaway** uses the last two bays with the ceiling, upper pipes, vapour
  and near wall removed. The near sill stays in place.

One repeat runs from Y = 0 to 3 m in Blender, with Z up. Rotate a copy by
180° around Z and translate it by 3 m along Y to build the opposite side.
The sill reaches 1.075 m above the deck. A full pair of walls leaves 2.97 m
clear at the narrowest point. The `Lock` collection closes the end at Y = 9 m.

The hose jackets and collars are modelled for close-ups. Before using these
parts in a level, simplify the rings, bake surface detail and check the
existing sight lines, collision volumes and lighting for the intended map.
