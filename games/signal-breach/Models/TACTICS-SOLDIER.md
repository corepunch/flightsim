# Tactics squad armor

The red Foundry corporal leads two green Mantis regulars and one marine
each in Bulwark, Relay, Riptide and Warden armor. The [approved source
suits](../Art/marines) retain their 15-joint study rigs. The importer fits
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
table](../../harbor-district/CHARACTERS.md#mixamo-sources). The standing combat
downloads use the same X Bot bind and are recorded separately in
[`tactics-combat-sources.json`](tactics-combat-sources.json).
All takes retain their sampled rotations; only horizontal combat placement
is made relative to the starting cell. Raw FBX and intermediate BVH files
stay out of the bundle.

[Armor fitting](../Tools/build-tactics-soldier.py) and
[motion import](../Tools/cook-tactics-combat.py) produce the squad assets. The game loads the cooked USDZ files
directly. To check the common skeleton and all six motion slots, run

```sh
swift games/signal-breach/Tools/check-tactics-soldier.swift games/signal-breach/Models --require-combat
```
