# Locomotion

Foot planting in plain C with no renderer, rig or game types. Everything is declared in [Locomotion.h](Locomotion.h).

| Section | File | Used by |
|---|---|---|
| Paired foot gait | [Locomotion.m](client/Locomotion.m) | Signal Breach. Feet lock in world space, swing in pairs and bend with two-bone IK. |
| Stride timing | [Stride.m](client/Stride.m) | [skeletal](../skeletal/README.md). Gait phase follows measured travel, so clips keep pace with the ground. |
| Sole placement | [SolePlacement.m](client/SolePlacement.m) | [character-pack](../character-pack/README.md). The body moves vertically until its lowest sole meets the actor plane. |
| Waypoints | [Locomotion.m](client/Locomotion.m) | Signal Breach movement. |

The caller owns root position, facing and terrain height. Neither technique samples ground height under each foot. Characters have no per-foot lock or IK.

Run `make -f plugins/Checks.mk locomotion`. It needs no game data.
