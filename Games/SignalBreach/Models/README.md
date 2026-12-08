# Signal Breach native character assets

## Enemy design and production

1. Study the enemy robots in the Cannon Spike stage packs. When the local
   reference export is available, look in `references/cannon-spike-usa/levels/meshes/`
   and match the materials to the stage's texture pages under `textures/png/`.
   The export's `mesh-index.tsv` and `textures/texture-index.tsv` identify parts,
   triangle counts, and texture sizes. The Titan draws on the angular housings,
   tapered limbs, and broad color panels in the stage meshes. Keep the
   reference export local and ship original or licensed meshes and textures.
2. Block out the silhouette at the game's oblique camera angle. Define the
   actor's footprint, forward axis, ground contacts, and joint pivots before
   building the armor. Use the mesh for big shapes such as the chassis, claws,
   and knees. Put smaller details such as vents, wear, and panel lines in the
   diffuse paint. Check that the player can read the enemy's facing and attack
   pose at gameplay scale.
3. Finish the low-poly mesh and bind pose, then unwrap it. Give important
   visible surfaces enough texel density and put seams along panel boundaries
   or existing facets. Render a paint guide directly from the actual UVs.
   The guide and the painted source must share the same coordinates.
4. Paint the high-resolution diffuse source against that guide. For the Titan,
   the guide was the positional reference for ImageGen and an earlier texture
   study supplied the weathered petrol-blue steel, gray edges, chipped ochre,
   and red optic. Keep the guide's island positions, sizes, and contours fixed.
   Paint slightly past the edges for seam coverage and keep fine details large
   enough to survive the final downsample. Save the finished source separately
   from the packed game atlas.
5. Pack the UV islands and transfer the paint from the high-resolution source.
   Rotate islands to fit and leave padding for mipmaps. If an island is too
   long to pack efficiently, split it at a mesh edge and transfer both halves
   from their original coordinates. Export the updated UVs and the rebaked
   atlas together so the game loads the matched pair.
6. Skin the mesh in its bind pose and exercise the full joint range. Give each
   rigid plate one bone and share weights where flexible parts span a joint.
   Choose baked animation clips for a fixed performance or drive the joints
   from game state when feet need to plant and replant relative to the world.
   Check several simultaneous instances so each deforms independently.

## Imported actors

The soldier, Scout, and Sentry use SceneKit-ready animated USDZ files derived from [Quaternius](https://quaternius.com/)'s [CC0 1.0 models](https://creativecommons.org/publicdomain/zero/1.0/). Blender 5.2 converted the artist's meshes, materials, skinning, and selected animation clips.

| Actor | Source (save as) | Original GLB | USDZ clips: idle, move, attack |
| --- | --- | --- | --- |
| Soldier | [SWAT](https://poly.pizza/m/Btfn3G5Xv4) (`swat.glb`) | [GLB](https://static.poly.pizza/713f6535-f4f3-4367-a4c6-ced126ae0936.glb) | Idle_Gun_Pointing, Run_Shoot, Idle_Gun_Shoot |
| Scout | [Robot Enemy Flying](https://poly.pizza/m/lF3jeRJwiH) (`scout.glb`) | [GLB](https://static.poly.pizza/abb31ff6-3e2d-43a6-bf13-dba39b0c596d.glb) | Idle, Run, Shoot |
| Striker | [Robot Enemy](https://poly.pizza/m/1gNo5ezvmr) (`striker.glb`) | [GLB](https://static.poly.pizza/9c45ab2b-c46a-4319-bc2a-88d6dbbc8e42.glb) | Idle, Run, Attack |

## Titan

`Titan.usdz` contains one original 888-triangle mesh, a 13-joint skeleton, and
a 256 × 256 diffuse atlas. [`build-titan.py`](../Tools/build-titan.py) is the
editable source for the mesh, bind pose, weights, and UV layout. Its chassis
and leg plates use rigid weights, and the ankle sleeves share weights between
the shin and foot. The rig uses +Z forward, Y up, and distances in units of the
Titan's collision radius.

| File | Purpose |
| --- | --- |
| [`Art/TitanPaint.png`](../Art/TitanPaint.png) | 1254 × 1254 paint source in the original UV layout. |
| [`Art/TitanUV.png`](../Art/TitanUV.png) | Guide for inspecting the final packed UV islands. |
| [`Art/TitanAtlas.png`](../Art/TitanAtlas.png) | 256 × 256 diffuse texture rebaked from the paint source. |
| [`Models/Titan.usdz`](Titan.usdz) | Packaged mesh, skeleton, packed UVs, and matching diffuse atlas. |

The builder reconstructs the original paint layout, splits the long carapace
belt along a facet edge, and packs the new islands with quarter-turn rotation
and two texels of color bleed. This raised UV coverage from about 32% to 54%
and density from 40 to 52 texels per model unit. Each destination patch samples
the high-resolution painting in the original UV coordinates. The original
guide used to paint it is in commit `57891e7` at
`Games/SignalBreach/Art/TitanUV.png`.

Run this from the Signal Breach folder with Pillow and the Xcode USD tools:

```sh
python3 Tools/build-titan.py --paint Art/TitanPaint.png \
  --atlas-output Art/TitanAtlas.png --guide Art/TitanUV.png --model Models/Titan.usdz
```

[`BreachMode.m`](../Native/BreachMode.m) loads the model once. Each Titan
clones its node hierarchy with its own skinner and gait. The skeleton has
one `Chassis` joint and `Upper_*`, `Lower_*`, and `Foot_*` joints for
each leg. The suffixes are `FL`, `RR`, `FR`, and `RL` in the gait's
diagonal-pair order. [`BreachSpiderGait.m`](../Native/BreachSpiderGait.m)
keeps planted contacts in world space, solves the knees, and lowers the
chassis during windup. [`BreachSpider.m`](../Native/BreachSpider.m) applies
those poses to the imported bind skeleton and supplies the same joint
positions to the floor shadow renderer.

Keep the actor's radius, health, attack timing, and spawn behavior in
[`BreachRules.m`](../Game/BreachRules.m). The native view uses those facts
to size the model and pose it. Spawn and render a new enemy through
`BreachMode` so it uses the usual actor lifecycle.

## USDZ export for the soldier, Scout, and Sentry

Save the three original files alongside one another, then run:

```bash
blender -b --factory-startup --python-exit-code 1 \
  --python Tools/export-characters.py -- /path/to/originals Models
xcrun swift Tools/check-character-models.swift Models
```

The smoke check needs access to a macOS Metal device for offscreen rendering. It verifies all three USDZ rigs, all nine clips, the native clone's skinning references, separate animation players and a visible change in the soldier's arm and legs during locomotion.

The model coordinate system is **Y up, –Z forward**. The ground biped feet are near local y = 0. The scout already hovers. Clip files share the same rig and differ only in the motion and start frame. Load the base scene from `<actor>-idle.usdz` and clone its root per entity; the cloned skinner's bones reference that clone. Load the other two clip files once, query their `Armature` node for its animation key, then create a fresh `SCNAnimationPlayer` on each cloned `Armature` when switching animations. If loading with `.playUsingSceneTimeBase`, advance the renderer's scene time. The soldier's separately skinned head, chest, legs and feet share a single armature. Use its `Wrist_R` node to attach held props.

## Check and package

- Inspect the texture on the model at close range and at the gameplay camera
  distance. Check wrapped surfaces and UV seams for misplaced paint, and inspect
  edges at distance for bleed from neighboring islands.
- Watch the enemy walk, stop, turn in place, and wind up an attack. For the
  Titan, look for planted claws, stable knees and ankle sleeves, and a floor
  shadow that follows the moving legs. Inspect two instances in different
  poses to check the skinning after a rig change.
- Run `./Tools/run-unit-checks.sh` from the repository root. The Titan gait
  checks cover leg lengths, alternating steps, planted contacts, turns,
  windup, and reset. The asset and animation checks above are manual.
- Build the iOS simulator app with `make ios-simulator GAME=SignalBreach`.
  The runtime model lives at `Games/SignalBreach/Models/Titan.usdz` inside
  the app bundle, and the authoring files stay in the repository's `Art/`
  folder. `xcrun usdzip -l - Games/SignalBreach/Models/Titan.usdz` lists the
  embedded USD geometry and texture. Play an encounter to check the packaged
  asset under the depot's own lighting.
