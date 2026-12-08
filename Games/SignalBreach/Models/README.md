# Signal Breach native character assets

These are SceneKit-ready animated USDZ files derived from [Quaternius](https://quaternius.com/)'s [CC0 1.0 models](https://creativecommons.org/publicdomain/zero/1.0/). The artist's meshes, materials, skinning, and motion are unchanged; Blender 5.2 converted the native file format and selected animation clips.

| Actor | Source (save as) | Original GLB | USDZ clips: idle, move, attack |
| --- | --- | --- | --- |
| Soldier | [SWAT](https://poly.pizza/m/Btfn3G5Xv4) (`swat.glb`) | [GLB](https://static.poly.pizza/713f6535-f4f3-4367-a4c6-ced126ae0936.glb) | Idle_Gun_Pointing, Run_Shoot, Idle_Gun_Shoot |
| Scout | [Robot Enemy Flying](https://poly.pizza/m/lF3jeRJwiH) (`scout.glb`) | [GLB](https://static.poly.pizza/abb31ff6-3e2d-43a6-bf13-dba39b0c596d.glb) | Idle, Run, Shoot |
| Striker | [Robot Enemy](https://poly.pizza/m/1gNo5ezvmr) (`striker.glb`) | [GLB](https://static.poly.pizza/9c45ab2b-c46a-4319-bc2a-88d6dbbc8e42.glb) | Idle, Run, Attack |
| Heavy | [Robot Enemy Large Gun](https://poly.pizza/m/mWojM4i2IH) (`heavy.glb`) | [GLB](https://static.poly.pizza/78e23275-cb6a-4ba3-ae5e-48a9b4ee2e65.glb) | Idle, Run, Shoot |

Save the four original files alongside one another, then run:

```bash
blender -b --factory-startup --python-exit-code 1 \
  --python Tools/export-characters.py -- /path/to/originals Models
xcrun swift Tools/check-character-models.swift Models
```

The smoke check needs access to a macOS Metal device for offscreen rendering. It verifies all four rigs, all 12 clips, the native clone's skinning references, separate animation players and a visible change in the soldier's arm and legs during locomotion.

The model coordinate system is **Y up, –Z forward**. The ground biped feet are near local y = 0. The scout already hovers. Clip files share the same rig and differ only in the motion and start frame. Load the base scene from `<actor>-idle.usdz` and clone its root per entity; the cloned skinner's bones reference that clone. Load the other two clip files once, query their `Armature` node for its animation key, then create a fresh `SCNAnimationPlayer` on each cloned `Armature` when switching animations. If loading with `.playUsingSceneTimeBase`, advance the renderer's scene time. The soldier's separately skinned head, chest, legs and feet share a single armature. Use its `Wrist_R` node to attach held props.
