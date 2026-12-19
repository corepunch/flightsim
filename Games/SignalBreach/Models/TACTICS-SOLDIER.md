# Tactics squad armor

The original expedition marine keeps the Signal Breach robots' section lofts,
packed UV islands and skinned USD export. The 1,952-triangle suit is built
around a broad ceramic cuirass and clavicle-mounted pauldrons, a recessed
sea-glass visor, twin radiator packs, external thigh shields and armored boots.
One safety-orange shoulder and pale field-ID blocks keep the silhouette
readable from overhead. The 256×256 atlas paints abrasion, seams and fasteners
onto the actual islands; no insignia or other game assets were taken from
references. Red brick enamel identifies the standard marines against the
blue deck lighting. The corporal's separate woodland-green atlas shares the
exact same UVs and worn finish, with identical glass, ID markings, and
hardware. The movement packages contain only the shared armature and tracks;
the idle package supplies the textured red mesh.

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

Rebuild the mesh and packed texture using the robot pipeline, with no DCC app:

```sh
# Regenerate ship-ready red/green art without touching the other animations.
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
