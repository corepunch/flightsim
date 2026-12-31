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

## Clip-driven ground movement

[Ground.m](client/Ground.m) turns a clip bank into player footwork. It needs one standing take, forward gaits that share left contact at phase zero, and in-place pivots. It measures each take's role, speed, stride and turn, so names carry no meaning.

- **Gaits** — One phase advances by distance travelled. Between standing and the slowest walk, steps shorten at a constant cadence and keep the walk's own footfalls.
- **Pivots** — Controls can turn faster than feet. The body keeps the take's turn, scaled to the angle wanted, and `lag` reports how far it trails the resolved facing. Add it to the facing before planting. The walk then leaves on the foot the turn set down last. Pass the sampled `pivot` share to `LocomotionPlantInput.pivot`. The solver then holds a nearly flat shoe until the take lifts it, because these takes swivel on the ground. At zero, stops and gaits release it as usual.
- **Corrective steps** — Set `LocomotionPlantInput.step` to let [FootPlant.m](client/FootPlant.m) lift one resting shoe at a time back under the body, finish a swing that a stop interrupted, pin a landing shoe where it touches, and release a foothold left out of reach. A shoe near the ground never moves faster than its take, so blends and snaps become an offset that the next lift clears. Zero seconds disables all of it.
- **Heel strikes** — With steps enabled, a shoe that lands toe up is judged by its posed heel, because the ankle keeps swinging over a heel that has already stopped. The swing keeps its clearance until the heel slows. The planted shoe then rolls over its lowest sole point.

Cook the private bank with `python3 -B tools/animation/ant/cook_ground.py SOURCE OUTPUT`. Its takes stay in local packs, outside Git and every distributed build. Harbor pins the file in [ground-motion.json](../../games/harbor-district/data/characters/ground-motion.json) and uses the generated gait when it is missing. `games/harbor-district/tests/check.sh footwork` measures shoe slide on the skinned mesh. Set `FOOTWORK_DETAIL=1` for each part of the course and `FOOTWORK_PREVIOUS=1` for the generated gait.
