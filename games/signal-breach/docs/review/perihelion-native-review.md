# Perihelion Relay — native visual review

This document records the final public-safe, original mission already integrated at [5a4188fc](https://github.com/corepunch/flightsim/commit/5a4188fc2519bda95b7605260302c8e8305d3f7b). The attached boards are actual Apple M1 native Metal captures, not generated concept art. They are documentation only, excluded from game bundles.

## Environment (inspection cameras, tactical fog disabled)

![Receiver bridge, sensor crown, loading ring and deep reactor](perihelion-final-four-bounce-environment.jpg)

## Gameplay (ordinary tactical fog, actors, and HUD)

![Starting formation, firing order, telemetry, mission complete](perihelion-final-four-bounce-gameplay.jpg)

## Verification

- Exact compiled original four-bounce BSP: 4,200,824 B, SHA-256 `b985e29d00c2812add70c5c08db9543f88eb46196ab64bff1f1e2ad3a1fe8d02`.
- 310 PVS clusters, seven actual RGB lightmap pages; original stamped-metal deck surfaces and physical trims, static model vertex lighting and reusable orbital sky. No private vendor material pack is in the public build.
- 547 legal floor cells, 908 cardinal and 702 diagonal movement connections; exhaustive 38,730 clear and 110,601 blocked line-of-sight pairs, 119 exact zero-length corner grazes.
- A real native pointer-driven victory in 20 turns, 73 moves, 16 shots, all five objectives; wrong-role orders rejected. 26/32 wins in independent deterministic rule runs.
- [Hosted full product validation](https://github.com/corepunch/flightsim/actions/runs/51801096536): all five jobs passed, including original material role pins, gameplay, actual resource pruning, and the other game builds.

The mission itself is not changed by this documentation review.
