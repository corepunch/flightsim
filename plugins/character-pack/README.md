# Character pack

[SkeletalLocalCharacterPack.h](SkeletalLocalCharacterPack.h) validates owner-local manifests, builds materials and skins characters on Metal. Animation belongs to [skeletal](../skeletal/README.md) and placement rules to [locomotion](../locomotion/README.md).

- Harbor's live renderer submits changed poses to Metal on the scene queue. Each mounted actor shares one deformable vertex buffer across scene and shadow passes. CPU-only reviews retain the reference evaluator.
- Playback clocks advance even while geometry is suspended.
- Characters can mark contact geometry with `groundSupport` and planted cycles with `continuousGroundContact`. This library finds the lowest posed support vertex. Placement stays in the terrain frame and preserves motion keys.
- [SkeletalGroundClipMotion](SkeletalGroundClipMotion.m) drives idle, walk, run and pivots from one shared [clip bank](../locomotion/README.md#clip-driven-ground-movement) and plants the shoes. A game passes the resolved position, facing, speed and the turn its controls still want. Rigs need the bank's joint names and bind coordinates in metres.
- [Harbor District](../../games/harbor-district/CHARACTERS.md) requires its checksum-pinned cast. Male and female actors use separate native rigs and authored dimensions. Harbor selects the standing or running jump at takeoff and uses the vertical movement in the track. Driftline controls its own roster selection.

Run `make -f games/harbor-district/tests/Checks.mk character-pack-check` with the local pack installed.
