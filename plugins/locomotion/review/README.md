# Locomotion review stage

The shared stage has a 50 × 50 m floor at Y = 0, metre lines, 10 cm subdivisions and a moving shadow light. Each recording camera follows translation with a fixed world orientation so the viewer can see the body turn. The host supplies the character, advances it once per tick and renders every view from that pose. Only the Harbor test host depends on Harbor assets.

## Live controls

Build and launch from the repository root on macOS with the local Harbor character pack.

```sh
make -j4 -f games/harbor-district/tests/LocomotionReview.mk locomotion-play
build/HarborChecks/locomotion-play --check-orbit
build/HarborChecks/locomotion-play
```

Use WASD or arrows to walk, Shift to walk briskly, drag to orbit and scroll to zoom. The camera uses world yaw and local pitch with zero roll. The orbit check sweeps four turns and verifies both the horizon and the target. Keys 1–4 select flat ground, stairs, ramp and platforms. Tab swaps officers, B toggles diagnostics in place, R resets the route and camera, and Escape closes the window.

## Inspect authored foot contacts

The [local clip player](../../../tools/animation/ant/README.md#review-both-officers-with-foot-ik) can use the same flat stage to inspect ankle and toe curves. Start with `--nba --foot-ik`. Pause with Space, step with the arrows and press **I** to compare raw and planted poses. **V** switches cameras, **Tab** isolates a rig, **S** changes speed and **L** loops the take. The player runs the supplied clips only in the local test tool.

## Repeat a comparison

Run from the repository root on macOS with the Harbor character pack available. Use a new private directory for each run. Keep captures and CSVs outside Git.

```sh
make -f plugins/Checks.mk locomotion
make -j4 -f games/harbor-district/tests/LocomotionReview.mk locomotion-review
review=build/HarborChecks/locomotion-review
out="$(mktemp -d)"
echo "$out"
for rig in male female
do
    "$review" "$out/$rig" "$rig" patrol three-quarter side feet
    LOCOMOTION_DEBUG=1 "$review" "$out/$rig-debug" "$rig" patrol front rear overhead
    "$review" "$out/$rig-extended" "$rig" extended side
    for course in stairs ramp platforms
    do
        "$review" "$out/$rig-$course" "$rig" "$course" three-quarter side feet
    done
done
```

Omit the view names for a trace alone. The driver requires a visible procedural pose at every tick. It writes motion.csv at 60 Hz and one 640 × 960 MP4 per selected view at 30 fps. Cyan lines trace the leg joints. Green indicates a flat shoe, blue a heel or toe pivot and yellow a free foot. The orange ring marks the landing target. Pink marks the projected body proxy and purple the weighted contact centre.

The trace includes the active `motion_node` (0 idle, 1 starting, 2 walking, 3 braking, 4 turning), its current `motion_weight` and the contact-synchronized `step_phase`. A braking node can outlast the movement command while the trailing foot settles. The weight describes the controller blend. `left_load` estimates actual support sharing between shoes.

| Course | Motion |
| --- | --- |
| patrol | Idle for 2 s, walk at 1.4 m/s, stop at 4.6 s, turn 90° at 5.9 s, return at 7 s, walk again at 7.6 s and stop at 8.9 s. |
| extended | Idle, change speed from 0.8 to 1.6 m/s, turn 45° and back, reverse 180°, walk, brake, turn and follow a figure eight from 14 to 20 s. |
| stairs | Three 12 cm rises, a landing at 36 cm and three 12 cm drops. |
| ramp | Climb 36 cm over 1.9 m, cross the top and descend. |
| platforms | Cross five surfaces at 12, 22, 15, 26 and 13 cm above the floor. |

The three terrain courses follow the same 8 m route at 0.9 m/s with pauses at both ends. The surface profiles drive the visible mesh and exact shoe queries. The root follows a spatial average of each profile. The stage is for inspecting walkable surfaces and does not model wall collision or falling from the sides.

## Balance and contact

The [solver](../client/Locomotion.m) estimates the load on each foot from confirmed contact and phase. A swinging foot accepts load after heel contact, with transfer complete at the opposite toe-off. During a settled stop both feet share the load. The load guides lateral sway. The solver predicts where the pelvis will cross the interval between the rear toe and the leading heel, biases the transfer towards the higher foot and adjusts step time when a tread changes the landing. The projected pelvis and torso proxy accounts for trunk lean. Neither quantity is a force measurement or a full rigid-body simulation.

The planner predicts the turning path through mid-stance, checks heel and forefoot support and repositions a shoe that straddles a break. On ascent the toe rises before advancing across the riser. On descent the heel clears the edge before lowering. The shoe rolls over measured outsole points. Leg reach at lift and landing shapes pelvic height, and the trailing heel rises during weight transfer. The solver limits upward speed and subtracts elevation already supplied by the root.

The CSV records the world root height, estimated left load, projected balance point, weighted support point and pelvis offsets in metres. The drift columns accumulate horizontal travel of one skinned low point per shoe during uninterrupted flat plants. The solver reports the slip flag, flat locks in `planted_mask` and all supporting contacts in `support_mask`. Bit zero is left and bit one is right. The pivot columns use 0 for no pivot, 1 for heel and 2 for toe. The per-foot coordinates identify the active support point or the moving sole origin. Terrain penetration and gap compare posed vertices with the exact terrain at their world positions. Both shoes can be on the ground even when `planted_mask` is zero.

## Recorded checks

Both patrol rigs retained support across 7,920 ticks at 60 Hz on the flat patrol, figure eight, stairs, ramp and platforms. No slip flags fired. Peak measured drift, penetration and gap were each below 0.01 mm on those paths. The synthetic checks compare the lead-foot load and body projection on level and ±16% grades at 30, 60 and 120 Hz. Harbor’s native check follows heel and toe vertices on each rig at 1.05 m/s. It checks where the hips cross between the two touchdown points after 50 ms, then checks continuous knee and pelvis motion through the stop.

## Sources and implementation leads

- [FIFA animation warping](https://www.gdcvault.com/play/1012342/Animation-Warping-for-Responsiveness-in) discusses adapting timing and direction. Here root motion comes from gameplay and step timing adjusts to measured acceleration and steering.
- [Franz, Lyddon and Kram](https://pubmed.ncbi.nlm.nih.gov/22099148/) measured the distinct roles of both legs during double support on inclines. The grade response here is a kinematic approximation. Its coefficients are tuning choices.

- [Sofia City](https://sofiacity.pages.dev/) credits [Mixamo, CMU, 100STYLE and Rocketbox](https://sofiacity.pages.dev/assets/credits.json). Its [published client](https://sofiacity.pages.dev/assets/main-BHNktYOn.js) combines sampled poses with heel and forefoot contacts, locked pivots, heel lift and pelvis adjustments. The credits leave the origin of the foot solver open.
- [three-procedural-locomotion](https://github.com/PabloMesquida/three-procedural-locomotion) is a clip-free reference. Study its [weighted support and damped lateral shift](https://github.com/PabloMesquida/three-procedural-locomotion/blob/v0.12.0/src/body/BodyController.ts#L395-L418), [turn prediction](https://github.com/PabloMesquida/three-procedural-locomotion/blob/v0.12.0/src/locomotion/LocomotionController.ts#L2233-L2260) and [turn measurements](https://github.com/PabloMesquida/three-procedural-locomotion/blob/v0.12.0/tests/helpers/turnAnalysis.ts).
- Volta demonstrates [corrective steps at low speed](https://github.com/jcllobet/volta/blob/d78d07af602aa2295417fef90162f32a3bea2702/src/play/feet.js#L43-L81) and [raising the trailing heel around a fixed forefoot](https://github.com/jcllobet/volta/blob/d78d07af602aa2295417fef90162f32a3bea2702/src/play/gait.js#L82-L108).
- [Johansen's thesis](https://runevision.com/thesis/rune_skovbo_johansen_thesis.pdf#page=69) describes predicting curved trajectories. [Curved walking research](https://journals.physiology.org/doi/full/10.1152/jn.00817.2003) motivates measuring inside and outside strides separately.
- [Stair negotiation phases](https://austinpublishinggroup.com/physical-medicine/fulltext/pmr-v2-id1057.pdf#page=2) and [centre-of-mass acceleration during stair ambulation](https://pubmed.ncbi.nlm.nih.gov/25498364/) explain why weight acceptance, lift and forward progress need distinct timing.
