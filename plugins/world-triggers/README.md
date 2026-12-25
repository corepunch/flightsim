# World triggers
Optional server-side package for named sensors and moving solids. No renderer,
BSP reader, scripts, Foundation, physics timers or per-actor object lists. A
map importer (including a future Quake BSP entity adapter) supplies stable
IDs, local integer coordinates and already-resolved target programs.

1. At load, supply nondegenerate trigger boxes and sorted, unique bound target
   IDs to `WTWorldCreate`. Duplicate IDs and missing targets reject the map. A
   value-record BVH, contiguous live records and bounded work arrays are owned
   per simulation world. No allocation per frame or movement order.
2. Only committed collision-resolved movement enters `WTWorldMove`. Integer
   ticks are owned by the game. Swept pass-through counts, merely touching or
   standing still does not. A team's bit must match. Entries sort by crossing
   fraction, then stable ID; delayed targets sort by due tick then ID. A once
   rule is consumed when accepted, not when a delayed callback finally runs.
3. Targets are host actions, not a second language. `event-actions` binds an
   ordered list of registered names once. Simulation actions set mover goals or
   request a named encounter. Never hand a renderer the authority to move actors.
4. `WTMoverStep` advances the same bounds used by presentation, swept hull/ray
   traces, and navigation. The host can hold/reverse blocked motion. Platforms
   require a real carry/support/elevation adapter; a changing height alone is
   **not** a working elevator. Plain movers do not automatically carry riders.
5. The WT01 little-endian checkpoint validates its authored layout before
   replacing consumed/queued/cooldown state. The tactical adapter checkpoints
   the kernel, mover phases and pending groups alongside the host unit state.
   No session writes a user save unless the owning game already does so.

## First map: Signal Breach / Cold Return
`environment/cold-return/world-events.json` binds the real intake jamb (gate
0) to a 6 m pressure bulkhead and its original numbered thermal patrol. Player
and enemy movement go through the same authoritative order adapter. An atomic
order uses one collision pose; actions advance the next pose at the order
boundary, before the next decision/shot. Idle frames and path previews do
not consume simulation ticks. The authored gate blocks hulls, tactical grid
edges, and LOS until the named pressure volume opens it. Pending occupied
spawn groups retry without overwriting actors or resurrecting casualties.

Run `python3 games/signal-breach/tests/test_world_events.py` on macOS for
the native Foundation-only gameplay/restore regression. For real native GPU
frames, build Signal Breach and run `make -f games/signal-breach/tests/BSPChecks.mk
GAME=signal-breach check-world-events-native` after staging its app resources.

## Continuous occupancy: Driftline
A region-only world allocates no per-trigger activation, hit-sort or pending-timer arrays.
The same value/BVH index can observe the resolved sole of an actor instead of a
swept activation. Occupancy includes faces; the lowest authored priority (then
stable ID) wins overlaps. Four bytes of host contact state remember the last
target. Adjacent volumes naming one room do not duplicate the entry, and zero
means departure from every room. Driftline's actual zone target records a career
discovery. It never boards, purchases, operates the helm, or takes a terminal
action without the existing deliberate input. Its comparison keys preserve
every finite IEEE binary32 threshold exactly; they are for containment only,
never distances or sweeps. Outside authored volumes the old broad HUD label
remains a display fallback and does not invent a discovery.
