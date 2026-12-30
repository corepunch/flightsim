# Locomotion review stage

The shared offline stage has a 50 × 50 m floor at Y = 0, metre lines, 10 cm subdivisions and a moving shadow light. Each camera follows translation with a fixed world orientation so the viewer can see the body turn. The host supplies the character, advances it once per tick and renders every view from that pose. Only the Harbor test host depends on Harbor assets.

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
done
```

Omit the view names for a trace alone. The driver requires a visible procedural pose at every tick. It writes motion.csv at 60 Hz and one 640 × 960 MP4 per selected view at 30 fps. Cyan lines trace the leg joints. Green means flat plant, yellow means swing or pivot and the orange ring marks the landing target.

| Course | Motion |
| --- | --- |
| patrol | Idle for 2 s, walk at 1.4 m/s, stop at 4.6 s, turn 90° at 5.9 s, return at 7 s, walk again at 7.6 s and stop at 8.9 s. |
| extended | Idle, change speed from 0.8 to 1.6 m/s, turn 45° and back, reverse 180°, walk, brake, turn and follow a figure eight from 14 to 20 s. |

The drift columns accumulate horizontal travel of one skinned low point per shoe during each uninterrupted flat plant. The mask and slip flag come from the solver. Gap and penetration use the lowest posed support relative to the floor. A zero mask alone cannot distinguish a toe pivot from an airborne character. Check the gap and video as well. These measurements do not measure foot forces or whole-body balance.

## What the two patrol rigs revealed

On the standard course each rig kept at least one flat plant on all 600 ticks. Measured plant drift and penetration stayed below 0.001 mm. The tight bends exposed a loss of support around 15.3–15.5 s. Both rigs followed identical root paths.

| Figure eight, 360 ticks per rig | Ticks without a flat plant | Peak gap | Experimental ticks without a flat plant | Experimental peak gap |
| --- | ---: | ---: | ---: | ---: |
| Male | 12 | 11.79 mm | 3 | 10.11 mm |
| Female | 9 | 9.45 mm | 2 | 3.13 mm |

The experiment changed only the landing forecast in an isolated build. For horizon h (swing duration plus half the stance duration), rotate horizontal velocity by a = yaw rate × h / 2 and scale by h × sin(a) / a, using the limit at zero. Subtract the existing linear swing displacement to get the new lead before clamping. The standard course retained its 20 and 19 contact events respectively. The male rig still lifted by a centimetre on the bend. The recorded baseline and shipping solver retain the original forecast.

## Weight transfer and steps

[The current solver](../client/Locomotion.m) sways toward the stance side with swing phase and clamps pelvic height to leg reach. It lacks continuous left and right load estimates. A higher landing target alone gives no evidence that the leg is carrying weight.

For a step-up test, track the following stages in the shared solver before leg IK.

1. Clear the riser with the leading shoe while the lower foot supports the body. Allow forward trunk lean in preparation.
2. On confirmed upper contact, ramp load onto the leading leg while the trailing forefoot pushes off. Use the load-weighted contact point to guide lateral shift. Keep the centre of mass free to move forward with momentum.
3. Raise the body as the loaded knee and hip extend. Account for elevation already applied by the movement controller. Limit the residual pelvis correction by reach and allow the trailing heel to lift about its planted forefoot.
4. Release the trailing toe and bring that leg through. Test the reverse descent separately, with the upper leg controlling the lowering.

Start with a pelvis and torso proxy for centre of mass. Show its ground projection separately from the weighted support point. Test both lead legs on a single riser and a stop with split foot heights. Check for premature rise, support loss, knee snapping and double application of root height at several time steps. The flat courses cannot validate stair motion.

## Sources and implementation leads

- [Sofia City](https://sofiacity.pages.dev/) credits [Mixamo, CMU, 100STYLE and Rocketbox](https://sofiacity.pages.dev/assets/credits.json). Its [published client](https://sofiacity.pages.dev/assets/main-BHNktYOn.js) combines sampled poses with heel and forefoot contacts, locked pivots, heel lift and pelvis adjustments. The credits leave the origin of the foot solver open.
- [three-procedural-locomotion](https://github.com/PabloMesquida/three-procedural-locomotion) is a clip-free reference. Study its [weighted support and damped lateral shift](https://github.com/PabloMesquida/three-procedural-locomotion/blob/v0.12.0/src/body/BodyController.ts#L395-L418), [turn prediction](https://github.com/PabloMesquida/three-procedural-locomotion/blob/v0.12.0/src/locomotion/LocomotionController.ts#L2233-L2260) and [turn measurements](https://github.com/PabloMesquida/three-procedural-locomotion/blob/v0.12.0/tests/helpers/turnAnalysis.ts).
- Volta demonstrates [corrective steps at low speed](https://github.com/jcllobet/volta/blob/d78d07af602aa2295417fef90162f32a3bea2702/src/play/feet.js#L43-L81) and [raising the trailing heel around a fixed forefoot](https://github.com/jcllobet/volta/blob/d78d07af602aa2295417fef90162f32a3bea2702/src/play/gait.js#L82-L108).
- [Johansen's thesis](https://runevision.com/thesis/rune_skovbo_johansen_thesis.pdf#page=69) describes predicting curved trajectories. [Curved walking research](https://journals.physiology.org/doi/full/10.1152/jn.00817.2003) motivates measuring inside and outside strides separately.
- [Stair negotiation phases](https://austinpublishinggroup.com/physical-medicine/fulltext/pmr-v2-id1057.pdf#page=2) and [centre-of-mass acceleration during stair ambulation](https://pubmed.ncbi.nlm.nih.gov/25498364/) explain why weight acceptance, lift and forward progress need distinct timing.
