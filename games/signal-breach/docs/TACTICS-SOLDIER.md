# Tactics squad armor

The red Foundry corporal and a green Mantis marine deploy with Bulwark and
Relay on Cold Return. The [approved source
suits](../art/marines) retain their 15-joint study rigs. The importer fits
each shell to the common 65-joint Mixamo bind, keeping the original
1,336 or 1,352 triangles, UVs and embedded 256 × 256 diffuse atlas.
The pauldrons follow the clavicles independently of the upper sleeves.

The idle package carries Mantis and the shared idle take. The corporal and
four other suits carry their own skinned bodies. All four actors use the
same motion library with independent playback.

- `idle`: Adobe Mixamo, **Catwalk Idle 01** (Male Standing Idle 01).
- `move`: Adobe Mixamo, **Standard Run** (Standard Running). The 23
  samples form one in-place stride at 30 Hz (0.733 s); the original pace is
  4.416632 m/s and the left mid-stance phase is 0.39692.
- `ready`: Adobe Mixamo, **Rifle Aiming Idle** (Rifle Standing Aiming Idle).
- `attack`: Adobe Mixamo, **Firing Rifle** (Firing A Rifle While Standing).
- `hit`: Adobe Mixamo, **Hit Reaction** (Hit Reaction While Holding A Rifle).
- `death`: Adobe Mixamo, **Rifle Death** (Dying Reaction While Standing Holding A Rifle).

The base idle and run use owner-authorized Mixamo exports pinned by SHA-256 in
[`tactics-mixamo-source.json`](../tools/tactics-mixamo-source.json). Keep
the two source packages in a separate local cache and pass its path explicitly
to each builder. The standing combat downloads use the same X Bot bind and are
recorded separately in [`tactics-combat-sources.json`](../data/people/tactics-combat-sources.json).
All takes retain their sampled rotations; only horizontal combat placement
is made relative to the starting cell. Raw FBX and intermediate BVH files
stay out of the bundle.

[Armor fitting](../tools/build-tactics-soldier.py) and
[motion import](../tools/cook-tactics-combat.py) produce the squad assets. The game loads the cooked USDZ files
directly. To check the robot models, the common squad skeleton and all six motion slots, run

```sh
make -f tools/UnitChecks.mk check-breach-models
```


For local source builds, pass an authorized cache containing the two source
files named in `tactics-mixamo-source.json`:

```sh
python3 games/signal-breach/tools/build-tactics-soldier.py --mixamo-cache /path/to/authorized-mixamo-cache
python3 games/signal-breach/tools/build-trooper-studies.py --paint /path/to/paint-sheet.png --out /path/to/review --mixamo-cache /path/to/authorized-mixamo-cache
```

The combat motion importer also takes `--mixamo-cache` because it uses the same
canonical idle bind. The source cache remains outside the repository.
