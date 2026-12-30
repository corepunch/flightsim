# Procedural foot planting and human locomotion

## Implemented scope

Harbor’s two patrol rigs now stand, turn, walk and stop without sampling animation tracks. [LocomotionBipedAdvance and LocomotionBipedEvaluate](client/Locomotion.m) plan support and solve the legs. [Humanoid](client/Humanoid.m) builds a full-body pose from the bind skeleton and fits the leg chains to the solved contacts. [Harbor’s adapter](../../games/harbor-district/cgame/HCharacterVisual.m) maps each rig by joint name, supplies resolved XZ and yaw, and supplies six measured points along each outsole for heel strike and toe-off. The shared solver estimates foot loading, shifts the pelvis and torso and plans clearance over changes in height. The [live and recorded review stage](review/README.md) supplies per-shoe terrain queries through the Harbor adapter. Ordinary city playback still uses a horizontal floor at actor elevation. City collision queries, running and pack removal remain future work.

[Sofia City’s controller](review/README.md#sources-and-implementation-leads) starts with animated body motion and corrects foot contacts. Here a filtered stride signal drives pelvis yaw, opposing shoulder rotation, elbow flexion and arm swing procedurally. It follows forward travel and gait phase through double support so a planted or retargeted shoe cannot pin a hand. The spine responds to loading, lateral weight shift and changes of elevation. The Harbor test checks hand and shoulder opposition at contact, both skinned shoes at transfer and the change in knee angle and hip height over 50 ms.

The [team’s animation references](https://docs.google.com/document/d/1_i_VsEaLOJelM0E-sPA9MqIhfzmyAiybQtkoDf2VHls/edit) compare Sofia City, Volta and Ride Around SF. The first implementation uses separate stance and swing, corrective steps at low speed and a reach limit. The Harbor check tracks the accumulated XZ travel of a skinned shoe vertex during each uninterrupted flat plant and measures minimum support height separately. It excludes pivot and swing intervals from the drift measurement.

Run `make -f plugins/Checks.mk locomotion` for state transitions, sync, masks, support, cadence and IK tests. Run `games/harbor-district/tests/check.sh character-actions character-animation` with the pinned local cast and Metal for both patrol rigs and CPU/direct parity. The following design includes later milestones.

## Ground controller

[EA's account of ANT in MMA](https://mcvuk.com/development-news/ea-diaries-how-we-built-mma/) describes layering controllers and state machines and applying contact corrections. The [shared flow evaluator](client/Flow.m) and [humanoid controller](client/Controller.m) implement that general approach with original data. Both patrol rigs use the same graph. No CBA reader, external motion, or EA runtime is linked to the game.

`LocomotionHumanoidAdvance` consumes the resolved root once per simulation advance. The biped reports a skipped sample, reset or normal update. Reset clears stale turn and blend state. The graph processes ordered required/blocked signals and follows immediate routing nodes (conduits) with a bounded cycle check. A new transition blends from the current mixture. A change of state never resets the feet.

| State | Entry and exit | Pose |
| --- | --- | --- |
| Idle | Enter once the feet have settled | Breathing and relaxed arms |
| Starting | Travel begins. The first new heel contact selects walking | Lean into the approach |
| Walking | Continue until travel stops | Counter-rotation and opposing arm swing |
| Braking | Travel or a pivot ends. A new request can interrupt | Recover against the approach direction while the feet settle |
| Turning | Rotate in place. Continued translation selects a moving state | Shift the arms and lead with the head |

Toe release and heel strike remap the active step to arm and torso timing. A separate masked turn layer distributes rotation between the spine, chest and level head, including through walking turns. Pose evaluation runs only when needed. The lower-body solve retains the contact anchors. The paired-foot planner used by the spider has independent state and never enters this graph.

## Evidence and scope

The likely NBA reference is the [NBA 2K21 PS4 and PS5 comparison video](https://www.youtube.com/watch?v=unyKn1U9nN4). In [Courtside Report #2, reproduced by Operation Sports](https://www.operationsports.com/nba-2k21-next-gen-gameplay-blog-part-2-of-3-movement-contact-impact-engine-more/), Mike Wang describes procedural adjustments during cuts, starts, stops and idle, alongside authored motion styles. That establishes the visible behavior. The report does not disclose their solver or demonstrate clip-free human movement.

[Kovar, Schreiner and Gleicher, Footskate Cleanup for Motion Capture Editing](https://research.cs.wisc.edu/graphics/Papers/Gleicher/Mocap/cleanup.pdf) separate heel and ball constraints, ankle placement, root adjustment and leg solving. Borrow that order for an online solver with limited prediction. Their input already has motion and plant intervals. We must generate both. [David Rosen’s GDC talk](https://www.youtube.com/watch?v=LNidsMesxSE) is a useful reference for building expressive movement from a small number of poses. Here the starting poses and curves would be original rig parameters, independent of recorded clips.

## Ownership

| Owner | Responsibility |
| --- | --- |
| [Locomotion](Locomotion.h) | World contact records, swing evaluation, analytic two-link solve and separate paired and biped planners. Pure value inputs and outputs, no renderer, pack or game dependency. |
| [Signal Breach](../../games/signal-breach/cgame/BreachSpiderGait.m) | Titan stance, diagonal ordering, proportions and attack response. [BreachArachnid](../../games/signal-breach/cgame/BreachArachnid.m) continues to bind the model. |
| [Harbor](../../games/harbor-district/cgame/HCharacterAnimation.m) | Action choice, actual post-collision root and heading, physical floor and walkable support queries. Retain the simulation’s authority over movement, jumps and interaction clocks. |
| [Shared skeletal runtime](../../sources/skeletal/CHARACTER_MOTION.md) | One timeline, pose source selection, parent-local blending, hierarchy evaluation and contact receipts. Accept a procedural source through a neutral interface so ordinary clip consumers have no locomotion dependency. |
| [Character pack](../character-pack/SkeletalLocalCharacterPack.m) | Validate rig calibration and permitted pose sources, bind semantic joints once, feed the resulting pose to the existing CPU and Metal paths. |

[The existing implementation](client/Locomotion.m) already locks world contacts, predicts landings, lifts pairs and bends two rigid segments. With two legs the only pair swings together. Its outward knee pole and reach correction that pulls a foot across the plane suit Titan. Keep the public paired update and its behavior. Factor out only common math behind tests. Give the two-link helper explicit hip, target, lengths and bend direction, and return reach status. Each planner decides how to handle an unreachable target. Avoid a general gait graph or eight-foot storage per pedestrian.

## Proposed data flow

1. **Bind once.** The cook exports an independently usable neutral hierarchy, joint axes, limb lengths, preferred bends, ankle-to-heel and ankle-to-ball offsets, sole width and optional toe pivot. Map pelvis, legs, feet, spine, head and arms to validated small joint indices. Share calibration by rig, with per-shoe offsets where measured soles differ. Verify against actual support vertices for both families and all variants. Reject missing chains, invalid lengths or incompatible axes at load. Never derive rest from frame zero of a removed take.
2. **Advance once per simulation interval.** A proposed `LocomotionBipedAdvance` accepts actor state, immutable profile, previous/current physical transforms, elapsed time, grounded/action flags, measured travel and the shared timeline phase. Derive velocity and wrapped heading change from the resolved transforms. Intent may guide anticipation but pushing against a wall cannot advance a walk. Convert Harbor’s −Z facing once with the shared facing convention. All targets use Y-up world metres, with model +Z forward and actor scale applied once.
3. **Request support only when planning.** Pass a caller-supplied query with candidate sole position, heading, current floor/layer and allowed step range. Return validity, point, normal and support identity. Query Harbor’s walkable collision on the actor’s own level. A deck above a road must never select the road by proximity. Test heel and ball at landing, reject excessive slope, height discontinuity or unsupported span, and try one shorter step. A flat fixture can supply a plane. Missing support stays unknown. Retain feasible support, release infeasible locks and report a miss. Never invent a floor or move the collision hull.
4. **Evaluate on demand.** A read-only `LocomotionBipedPose` returns pelvis offset, leg targets, sole frames, support weights and body phase. The procedural pose source writes into caller-owned joint storage, composes model-space matrices in the existing rig order and exposes the same pose to scene, shadow and inspection. Repeated reads cannot advance state, probe the world or emit another footfall.

The game adapter supplies the procedural source at composition time. Keep the existing clip path available to other games. No new dependency from the locomotion plugin to skeletal code or from shared code to Harbor.

## How a step works

| State | Active constraint | Exit |
| --- | --- | --- |
| Stand | Both soles fixed in world position and yaw | Weight shifts to the support leg when a step is needed |
| Double support | The back toe and incoming heel can both support the body while both shoes rotate | Release the trailing foot after the load crosses to the leading leg |
| Roll off | Trailing ball stays fixed while heel rises | Toe leaves after transfer |
| Swing | Free foot clears the surface and decelerates toward its landing | Valid heel or flat contact |
| Load | Hold the heel while the sole settles, then lock both points | Transfer to the next support or settle to idle |
| Flight | Neither foot locked | Scheduled running touchdown or confirmed gameplay landing |

**Timing.** Reuse the distance and stance transfer semantics of `SkeletalMotionTimeline`. Supply rest-derived, tunable stride distances and stance fractions in place of clip metadata. A stride is two steps. Walking stance occupies more than half a cycle per leg, running less than half. Allow overlap of swings only during running or airborne actions. Cross events in time order, consuming remaining frame time. At low speed, finish an initiated step on elapsed time even after travel stops. Reconcile phase at touchdown. Emit one contact per actual landing, never another from a parallel clip counter.

**Selection.** Predict each hip and neutral foot at touchdown from filtered velocity and capped yaw lead. Finish a rolling push-off before choosing a corrective step. Score planted feet by displacement from neutral, foot twist and predicted reach. Start before extension runs out. Use separate enter and settle thresholds to avoid chatter. Prefer the expected alternating foot, then the greater error for a stationary turn, then stable identity to break ties. Never lift the last walking support. For a 90° turn, leave one sole fixed, step the other toward the new heading within hip limits, transfer weight and bring the old support around. Repeat until both errors settle. Never rotate both planted shoes with the root.

**Landing.** Aim half a step beyond the predicted root at heel strike, with the calibrated lateral stance width. Clamp stride to reachable bounds at landing and late stance, keep left and right on their respective sides and shorten for braking. Project heading onto the support plane. Interpolate swing with zero endpoint velocity and add a smooth clearance arc above the higher surface. Check the path over a riser. Retarget early from the current position and velocity during a cut, commit late and schedule a recovery step. Preserve the active heel or ball pivot through roll using the rotated ankle-to-pivot offset.

**Body.** Generate a relaxed base from calibrated local rotations. Shift the pelvis toward support before lift, add bounded vertical motion and yaw from step phase, counter-rotate the chest, swing opposite arms and flex elbows with speed. Filter acceleration lean and keep gaze stable. Idle breathing affects the torso. Scale variation by profile and identity without changing lock positions. This layer supplies human motion even with no incoming animation.

**Reach.** For each supporting ankle at horizontal distance d from its hip, limit hip height above that ankle to at most √(L² − d²), where L is combined link length minus a small extension margin. Intersect the supporting legs’ feasible height intervals with pelvis limits, including minimum flexion reach. Limit the airborne ankle to available reach so it cannot pull down the pelvis. Choose the closest feasible height to the desired bob. If d exceeds L or the intersection is empty, shorten a planned step first, then release the lower-priority constraint into a recovery step. Flag any unavoidable slip. Solve knees toward calibrated forward poles, reuse the previous bend plane near singularities and guard zero distance. Keep bone lengths fixed. Convert solved directions back through bind axes, preserving twist limits.

## Integration hazards

- **Vertical placement has one owner.** The current pack applies a global correction from posed support vertices. For procedural stance, solve in the physical floor frame and bypass that second correction in both presentation paths. Use posed soles to measure residual error. During transitions blend the placement contribution once, then enforce the active contact on the blended pose. Keep authored support behavior for clip-only playback.
- **Action boundaries.** Blend from the actual outgoing pose, including interrupted blends. Fade arm swing into punch while preserving compatible support. Release locks before jump flight, seating or a switch to a vehicle anchor. Reacquire from the first valid grounded pose. Never blend world locks across incompatible anchors. Reinitialize after teleport, time discontinuity or changed world. Zero elapsed time holds state.
- **Visibility.** Keep identity, timeline, support side and event sequence advancing while suspended. Skip pose generation, skinning and terrain probes. Retire stale spatial locks and seed current support from phase and floor before first reveal, without a synthetic step sound. Preserve actual transition endpoints under the existing deferred playback contract. Never retain a hidden mesh to remember a foot.
- **Cost.** Use two fixed contact records per active biped and shared immutable profiles. Store world positions at simulation precision, local phases as floats and state flags as small integers. No per-step heap allocations or per-actor clip copies. Target at most four landing probes per planned step including retry, with clearance checks counted separately. Measure struct sizes, query counts and pose cost before expanding crowd coverage. No new skinning pass, vertex format, bone influences or draw calls.

## Adoption and exit criteria

1. **Preserve Titan.** Record current paired outputs for straight travel, turning, interrupted swings, crouch and reset. Extract common helpers. Run [locomotion fixtures](tests/LocomotionTests.c) and [spider tests](../../games/signal-breach/tests/BreachSpiderTests.m) at 30, 60 and 120 Hz. Require unchanged contact order, body pose and link lengths within existing tolerances.
2. **Prove clip-free walking.** Use a synthetic asymmetric biped and both patrol rigs with idle and walk sampling disabled explicitly. Exercise small yaw jitter, a stationary quarter turn, start, abrupt stop, blocked movement and reversal. Proposed gates are ≤5 mm world drift of the locked shoe point on static ground, ≤1 mm link error, zero unsupported walk frames and zero duplicate contacts. Measure the posed shoe, including final placement, independently of the stored target. Compare matched paths across frame rates and a dropped frame.
3. **Expand to running and crowds.** Test cuts, strides across walk/run boundaries, slopes, curbs, missing ground, stacked surfaces, teleport, remount and action interruptions. Check toe clearance, knee direction, silhouette, footfall timing and scene/shadow agreement. Use [Harbor reviews](../../games/harbor-district/tests/Checks.mk) for player actions, cast, pedestrian continuity and GPU skinning. Compare release CPU time, live heap, physical footprint and GPU allocations separately on matched routes before enabling by default.
4. **Retire tracks by capability.** Version the pack and its validators so each required action declares a clip or validated procedural provider. Update the cooker, pins and [cast contract](../../games/harbor-district/CHARACTERS.md) together. Prove a pack omitting idle, walk and run loads and plays with no fallback. Keep legacy packs strict. Removing motion tracks leaves the existing X Bot and Y Bot skeletons in place.
5. **Finish the Mixamo audit.** Replace standing and running jump tracks only after simulation owns an equivalent tested vertical trajectory and takeoff/landing timing. Preserve the current 70/30 s and 42/30 s intervals during migration. Check punch, vehicle and bench provenance individually. Build target-driven actions against hand, seat and door contacts where required, preserving authored gameplay paths. Verify the cooked dependency list and original source records before claiming zero Mixamo animation. Replacing the skeletons themselves would be a separate rigging and skinning project.
