# Tactics squad armor

The red Foundry corporal leads two green Mantis regulars and one marine
each in Bulwark, Relay, Riptide and Warden armor. The [approved source
suits](../Art/Marines) retain their 15-joint study rigs. The importer fits
each shell to the common 65-joint Mixamo bind, keeping the original
1,336 or 1,352 triangles, UVs and embedded 256 × 256 diffuse atlas.
The pauldrons follow the clavicles independently of the upper sleeves.

The idle package carries Mantis and the shared idle take. The corporal and
four other suits carry their own skinned bodies. All seven actors use the
same motion library with independent playback.

- `idle`: Adobe Mixamo, **Catwalk Idle 01** (Male Standing Idle 01).
- `move`: Adobe Mixamo, **Standard Run** (Standard Running). The 23
  samples form one in-place stride at 30 Hz (0.733 s); the original pace is
  4.416632 m/s and the left mid-stance phase is 0.39692.
- `ready`: Adobe Mixamo, **Rifle Aiming Idle** (Rifle Standing Aiming Idle).
- `attack`: Adobe Mixamo, **Firing Rifle** (Firing A Rifle While Standing).
- `hit`: Adobe Mixamo, **Hit Reaction** (Hit Reaction While Holding A Rifle).
- `death`: Adobe Mixamo, **Rifle Death** (Dying Reaction While Standing Holding A Rifle).

The base idle and run come from [Harbor's source
table](../../HarborDistrict/CHARACTERS.md#mixamo-sources). The standing combat
downloads use the same X Bot bind and are recorded separately in
[`tactics-combat-sources.json`](tactics-combat-sources.json).
All takes retain their sampled rotations; only horizontal combat placement
is made relative to the starting cell. Raw FBX and intermediate BVH files
stay out of the bundle.

Fit the six bodies to the shared animation rig from the repository root.

```sh
python3 Games/SignalBreach/Tools/build-tactics-soldier.py --body-only
swift Games/SignalBreach/Tools/check-tactics-soldier.swift Games/SignalBreach/Models
```

The check uses SceneKit's actual armature import path but does not render or
validate the on-screen stance, blend, weapon alignment, or touch controls.

## Armed and reaction slots

Optional `ready`, `hit` and `death` packages share the armor bind. The
`attack` slot can be replaced without recooking the armor. Author the
combat set on Adobe Mixamo's X Bot, FBX Binary / Without Skin / 30 fps /
no keyframe reduction. Keep raw downloads outside the repo. For example:

```sh
uv run --with numpy python Games/SignalBreach/Tools/cook-tactics-combat.py \
  --clip ready "/path/to/Rifle Aiming Idle.fbx" \
  --clip attack "/path/to/Firing Rifle.fbx" \
  --clip hit "/path/to/Hit Reaction.fbx" \
  --clip death "/path/to/Rifle Death.fbx"
swift Games/SignalBreach/Tools/check-tactics-soldier.swift Games/SignalBreach/Models --require-combat
```

The importer uses Scener's existing FBX-to-BVH converter. It verifies the
exact joint hierarchy and bind offsets, then writes only the selected
animation packages and records each original FBX hash. To rebuild the
armor later, pass `--body-only` to avoid overwriting the combat takes.
Absent optional slots do not invent or label a substitute as Mixamo.
