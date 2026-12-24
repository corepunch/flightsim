# Contact-aware action authoring

Ordinary Harbor character clocks are driven by the live simulation's distance
or time. Special actions use typed normalized progress and physical anchors;
character appearance and skin identity do not change between them.

`action_retarget.py` is an offline rigid-matrix kernel for **caller-owned**
source action data. It requires proper rotations, a topologically sorted
skeleton and explicit semantic mappings. It aligns anatomical rest bone axes,
retargets actual rotations, keeps the target rig's own local bone lengths, and
solves explicit two-segment endpoint constraints with a measured bend plane.
Unreachable constraints return a residual; they are not reported as success.
`smooth_state_path` selects the lowest-deviation continuous path through
caller-measured feasible articulation states with fixed endpoints and a bounded
change per authored sample. The caller can exclude a transition edge that fails
actual interpolated triangle contact while retaining its separately feasible
endpoint poses. If no path exists, it returns no result rather than weakening
a physical contact constraint.
`transfer_relative_rotation` handles corresponding small-chain local rotation
deltas without treating different joint axes or digit spreads as identical.

`action_geometry.py` audits actual deformed triangle surfaces in a common
metric coordinate frame. It includes a triangle-pair overlap test (including
coplanar contacts) and exact vertical clearance on projected support triangles.
The spatial broad phase is not a substitute for the surface test.

For an external owner-local character preview:

* A compatible model provider supplies the full named hierarchy, exact rigid
  bind, skin records and actual source motion. Ordinary gait clips stay intact.
* For exceptional vehicle actions, use the existing authored and
  physically certified `car-entry`, `seat-driver` and `seat-passenger`
  motion families as the single source, not a second ordinary locomotion
  library. Decode the source rig and local articulation, align the explicit
  homologous joints to the target rig, preserve target bone lengths, then
  solve measured sole/grip/cushion contacts. The source character mesh is
  never needed by the runtime. In particular, do not mix independently
  timed get-in/door-close motions while following the certified root path.
* `HCarTracks` and `HWorld` own the physical root, actual fitted door hinges,
  floor and seat anchor. The external action document contains normalized
  finite poses in that anchor, not replacement vehicle or player movement.
  A jump likewise separates its captured vertical root from the simulation's
  existing ballistic height; a strike targets the real gameplay contact,
  and a bench follows its existing licensed physical approach/seat schedule.
  The authored source/target provenance belongs in the local action document.
* A clip must preserve the terminal seat anchor exactly, so the same entry
  sampled in reverse exits continuously. A physically fitted height/contact
  profile may supply special-action overrides; idle/walk/run remain shared.
  The same rig, identity and geometry must remain on a mission rider during
  board, seated transport and return to walking, just as on the driver.
* The optional `groundBlendInEnd` (normalized phase) and
  `groundBlendOutSeconds` (duration) describe bounded same-ground transitions
  into/out of a finite action. A blend must end before its physical event.
  The door and seat coordinate frames must never be blended together. An
  exact source ordinary gait, its named keys and its physical distance
  clock are unchanged by this private exceptional-action authoring.
* Interpolated samples between source keys are also physical poses. Test them
  using local rigid interpolation, not just endpoint positions or an analytic
  capsule. Compare real rendered meshes before approving any model/clip pair.

These generic helpers contain no proprietary source meshes, textures, bind
matrices, weights, animation records or fitted private motion packets. A
licensed or owner-authorized external provider must be selected independently;
private reference inputs/results do not belong in released assets or CI.

Run the independent synthetic tests with NumPy available:

```sh
cd games/harbor-district/tools/characters
python -m unittest -v test_action_retarget.py test_action_geometry.py
```

## Native owner-local review

The shared character package is an explicit opt-in, not a shipping source of
retail assets. Build review targets from `tests/Checks.mk`, using the actual
cooked map and the same ordinary session/renderer as normal play. The review
option `HARBOR_LOCAL_CHARACTER_PACK` points to a locally authorized, verified
manifest; absent that option the independent release path remains intact.

* `PlayerActionsReview <map> <out> locomotion|left|right|right-exit` exercises
  actual native controls, identity continuity, real doors, car drive and
  jump/strike progress. `right-exit` reports an unavailable natural fixture
  instead of inventing a blocker. A left/right review starts only the player
  at a surveyed clear stance of an existing parked car.
* `PlayerActionsReview <map> <out> mission-ride <pack.json> <fixtures.json>`
  uses the existing `examples/late-shift-ride.js` through `cook-quests.sh`
  and `tests/ride-plan.py`. The ordinary native session must retain the real
  player and passenger model/node through a genuine board, continuous drive
  and actual drop. Relative passenger anchor is measured from the real
  driver and passenger world matrices.
* `CharacterDoorReview <out> [appearance variant [capture-profile]]` verifies
  each actual vehicle entry/exit pose (the player by default, or an explicit
  existing cast recipe and its assigned clothing variant). The optional
  capture profile limits images only, not the native numeric gate.
  It checks the seat anchor with the same model geometry, including quarter
  samples of the original physical track (true interpolation between
  adjacent adapted keys). Renderer-only studio views are separate from
  gameplay footage.
* `BenchSeatingReview <out> <seconds> --render <fixture>` follows a natural
  park visitor. Both providers verify the same model node and source phase;
  the exact-offset provider also measures its actual published sole contact
  without requiring a legacy SceneKit skeleton node. `--native` runs the
  same numeric renderer witness without making diagnostic images.

`HARBOR_ACTIONS_NO_CAPTURE=1` suppresses optional images; real simulation and
native numeric assertions still run. `HARBOR_ACTIONS_TRACE_PRIVATE=1` opts into
local detailed raw pose traces for verification. Keep those data and all
private pictures/videos out of repository commits and hosted CI artifacts.

For expensive offline physical surface queries, `smooth_state_path_lazy`
accepts a measured feasibility callback instead of a precomputed Boolean
grid. It searches the identical fixed-endpoint bounded-step graph and
excludes the same measured swept edges. Only visited states are evaluated;
all selected states still require actual geometry feasibility and the caller
must audit real interpolated poses. This is purely an authoring optimization,
not a runtime animation correction or model-specific rule.

For the independently licensed shipping fallback, run `PlayerActionsReview`
with `HARBOR_ACTIONS_STOCK=1` and no local pack selected. The witness checks
that the actual selected provider is stock with a real skinned geometry,
retains the same node, and executes the same simulation/action assertions.
The ordinary private external review continues to require exact nonlegacy
geometry and world-pose buffers. Stock review cannot export private traces.
