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
4.0, with this attribution and the [source notice](data/characters/bench.json).
No endorsement by the source institutions is implied.

The authoring process trimmed E1 frames 792–1404 and sampled every fourth
frame at 30 Hz. The recorded descent, quiet seated loop and forward rise
were adapted for the target rigs and fitted to the physical HPR5 bench,
preserving foot and thigh support. The seated loop repeats its measured
root path until the rise begins.

The private pack builder reads the prepared tracks from
`animations/<family>/actions/bench/`. Each family's action index pins
the files and bind pose. The game reads the matching horizontal path from
[bench.json](data/characters/bench.json). An invalid source, fixture checksum
or role path disables that seating path. All civilian roles require a
corresponding seated clip in the installed character pack.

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

To review the installed cast on macOS, run these commands from the engine root.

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
