# World triggers
Optional server-side library. Games select `world-triggers` in their package lists. The compiled simulation has no Foundation, SceneKit, BSP, grid or flight dependencies.

Compile sorted, stable nonzero target IDs, then create a world from authored axis-aligned volumes. Each target identifies a prevalidated host action program, not a class name or another script interpreter. Each volume has its own stable ID, accepted team bits, enter-once/repeat behavior and optional integer cooldown/delay ticks. Definitions are copied and spatially indexed once. Duplicate IDs, unknown targets, degenerate bounds and invalid team masks fail the load.

Use a map-local fixed coordinate system consistently (for example millimetres). Real-time worlds submit every collision-resolved movement segment, not a single endpoint-to-endpoint chord across a bent route. Turn-based games submit the ordered *committed* steps, never a hover, candidate route or animation sample. Call advance on a simulation tick even in the absence of movement when delayed events should execute. Actors already inside do not fire on loading. Triggers fire on entering their open interior; tangencies don't fire. Actor handles are stable, and the host decides a deterministic actor order. Within a segment execution follows entry fraction then trigger ID. Delayed events run in due-tick/ID order. Callbacks must not re-enter or destroy the trigger world.

State belongs to each game session and is serialized explicitly in little endian. Restore rejects a different trigger definition, invalid queue data, noncanonical flags and truncated files without affecting live state. Save the world state alongside the host's actor, door, lift and mission state; the trigger library does not own those objects. Save only between simulation transactions. Don't serialize BVH pointers or animation sample times.

Run the portable contract tests from the project root:
```sh
cc -std=c11 -O2 -Wall -Wextra -Werror plugins/world-triggers/game/WorldTriggers.c plugins/world-triggers/tests/WorldTriggerTests.c -o /tmp/world-trigger-tests && /tmp/world-trigger-tests
```
