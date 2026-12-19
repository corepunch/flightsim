# Tactics squad armor

The original soldier uses the same section profiles, packed UV islands and skinned
USD output as the Signal Breach robots. Form and material separate the helmet,
visor, plate carrier, shoulders, pack, and knee pads at tactical camera distance.
The atlas is painted into the actual UV islands, with banding, seams, fasteners,
edge highlights and fabric weave. The separate movement packages carry only the
armature and tracks; the idle package supplies the shared textured mesh.

- `idle`: Adobe Mixamo, **Catwalk Idle 01** (Male Standing Idle 01).
- `move`: Adobe Mixamo, **Standard Run** (Standard Running). The 23
  samples form one in-place stride at 30 Hz (0.733 s); the original pace is
  4.416632 m/s and the left mid-stance phase is 0.39692.
- `attack`: original short recoil animation on the same bind. No licensed rifle
  take was available in the local clip bank. The swap-in target is a 30 Hz X Bot
  rifle-fire take on the same bind, without skin.

The first two takes come from Harbor's cooked animation bank. See
[Harbor's source table](../../HarborDistrict/CHARACTERS.md#mixamo-sources) for
source FBX hashes. The output preserves their bind transforms and samples; the
few aliases used by BreachActor are applied consistently to skeleton and clip.
Raw FBX and intermediate source USD are not bundled.

Rebuild the mesh and packed texture using the robot pipeline, with no DCC app:

```sh
python3 Games/SignalBreach/Tools/build-tactics-soldier.py
swift Games/SignalBreach/Tools/check-tactics-soldier.swift Games/SignalBreach/Models
```

The check uses SceneKit's actual armature import path but does not render or
validate the on-screen stance, blend, weapon alignment, or touch controls.
