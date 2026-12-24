# Real public bench visits

A leisure stop can use a real bench if and only if a generic unit-scale HPR5
bench has a clear physical connection to that existing park dwell leaf. This
is not another destination or a synthetic sitting pose. Through circulation,
resident IDs, the existing choice/route logic and dwell duration are unchanged.
Other park stops (including a busy bench) retain their ordinary standing/gaze.

## Motion source and attribution

**HOLD: Humanoid Omniskill Loco-manipulation Dataset** (2026), RAI Institute
and Boston Dynamics; capture performer Jonathan Foster. The project's
[original repository](https://github.com/rai-opensource/hold) publishes
real optical Vicon captures under [Creative Commons Attribution 4.0
International](https://creativecommons.org/licenses/by/4.0/). The original
100%-scale `E1.bvh` is pinned to [commit f80b04d](https://github.com/rai-opensource/hold/tree/f80b04d384d4ec8922c88deada878c88597a3cf9), SHA-256
`1acd3e21201c577a182d2ac144d3f513ee5e6cb7e7510e3dfbce991a21817b63`.
No raw BVH, other capture takes, research visualizations or motion-capture
cache is shipped or committed. The **derived runtime animations** are CC BY
4.0, with this attribution and the embedded `bench-motion.json` source notice.
No endorsement by the source institutions is implied.

Changes: trim recorded frames 792–1404 of the actual 1696-frame E1 performance,
sample every fourth original frame to the existing 30 Hz wardrobe player, align
axes and retarget onto the existing 38-joint Harbor rigs. The original turn/down,
seated resting and actual rise phases remain distinct; nothing is a reversed
vehicle entry or newly animated synthetic pose. The matching sustained quiet
subrange is repeated with its measured root track, then the original recorded
rise plays forward. Preserve the existing Mixamo idle, walk and run sets.

A different-height bench and target proportions require physical contact
correction. The sampled source ankle/sole positions and knee bend plane are
preserved through two-link limb fitting. The captured wrist-to-thigh fraction
and radial direction keep the hands resting on the actual thigh instead of
floating after the leg/seat retarget. Fit the complete lower-body triangle
intersection over the actual HPR5 seat top at 0.455 m. The conservative full
triangle sweep checks the seat slab, backrest, arms and supports at every
sample and interpolated midpoint; independently reconstruct the packaged USD
skin transforms and repeat contact checks with the shipped quantized root.
Existing body meshes, textures, UVs and skeleton bindings are not rewritten.

The 11 converted civilian takes are each only the animation skeleton and
sampled keys (`Actor.usdc` in USDZ, no mesh or texture). The packed data is
approximately 2.02 MB, including the small authoritative motion metadata.
Source body hashes and the actual bench mesh hash are in the manifest; stale,
missing or corrupt optional input fails closed to the ordinary visit.

## Reproduction (authoring-only)

Download only the exact pinned original from the official source; keep it in
an external local cache. No network download occurs in the game or ordinary
asset cooker. Use Python 3.12 with NumPy 2.3.5, SciPy 1.17.0, USD Core 26.11
(the authoring versions used to generate the committed runtime bytes):

```sh
python3 games/harbor-district/tools/characters/cook-bench.py \
  --source /local/private/cache/HOLD-E1.bvh \
  --people games/harbor-district/data/people \
  --output /tmp/harbor-bench-cook
```

The destination must be new or empty. The authoring program verifies donor,
physical bench mesh, motion keys, genuine support, all poses, and reconstructed
packaged motion before output. Review its output and only replace the actual
runtime `bench-*.usdz` and `bench-motion.json` as one atomic logical set.
On independent reproduction all eleven normalized bind/rest matrices, 38 joint
paths, 154 translation/quaternion samples, scales, motion root tables and
license/provenance fields matched exactly. OpenUSD crate/archive serialization
can differ in container metadata such as timestamps, so the regenerated file
byte digests may change; its new paired manifest must always accompany it. The
checked-in binaries are the exact original native-tested files, not a later
unreviewed container copy.

## Actual map and game contract

`plugins/city/tools/city/public_seating.py` fits optional attachments using the
**final** VIL6/7/8 fixtures, VTP4 physical pavement, BLD2 solids, occupied
parking and the existing PWN1 ordinary through/park-leaf graph. Only one
fixture/leaf attachment is reserved; the entire approach, exit and contact
area must be paved, separated from roads, through movement and other solids,
and flat enough. The runtime verifies the exact fixture ordinal, kind, position,
yaw and native surface. Only the single identified bench may be excluded from
collision during its genuine contact; buildings, other furniture/rails, moving
people, vehicles and the actual player still block the visit. The ordinary
walk and stand-up rejoin the original graph leaf before the next original trip.

Native witness (M1): the exact 0874caea cooked Smena map has 173 generic
benches. Ten fit existing legal park dwell leaves after 25 grade and 138
connector rejections. Parsed original `routes.json` is identical after removing
only `pedestrians.benchSeating`; all other map files remain unchanged. Ten
ordinary 180 s HWorld player-observer runs produced six natural full cycles,
no artificially positioned or reassigned residents, no body overlap and
maximum 0.0401 m per 30 Hz frame. The other four had no actual arrival in the
window. Resident-12530 voluntarily used fixture 7692 (actual game capture of
lower, sit and rise); returned to its original leaf. A separate controlled
player-only blocking case refused seating while the natural visitor stayed at
its old leaf; a wrong body hash also prevented seating without losing the
actual visit. Standard dynamic and fixed-noon native crowd gates remained
47/43 trips, min gap .640 m, zero overlap, blocked or visible promotion.

Build a native review on an Apple computer:

```sh
make -f games/harbor-district/tests/Checks.mk review=BenchSeatingReview \
  build/HarborChecks/Reviews/BenchSeatingReview/review
HARBOR_TEST_MAP=/path/to/cooked/smena \
  build/HarborChecks/Reviews/BenchSeatingReview/review /tmp/captures 180 --render 7692
```

The review only moves the **observing player** to an existing safe graph point;
all actual positive-proof residents follow original production activity and
choose their own destinations. Its optional `--block` is an explicitly controlled
negative player-only intervention, never a positive seating witness.
