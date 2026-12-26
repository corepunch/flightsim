# Cold Return · Doors and firing lanes

**Prototype a two-leaf pressure door beside a longer service passage.**
Give the squad enough room to form up, a low barricade to shoot over and
a tall rack to disappear behind. Opening the door should save a turn at
the cost of exposing the squad to a beetle. Test that choice before
reworking all four checkpoints.

## Workshop experiment

This original 11 × 9 plan uses Cold Return's 1.5 m cells. The objective
is to reach J3 beside the control desk at J2. The heavy partition lies
**between** rows 4 and 5. Its E–F door spans two edges. J stays open.

```text
      A B C D E F G H I J K
   1  · · · · · · · · · · ·
   2  · · · █ · B · · · T ·
   3  · · · · · · · █ █ ◎ ·
   4  · · · · · · · · · · ·
     ━━━━━━━━╡ D ╞━━━━━  ━━
   5  · · · · · M · · █ · ·
   6  · · █ █ · · · · █ · ·
   7  · · · · · ▬ ▬ · · · ·
   8  · · · · · · · · · · ·
   9  · · · · · · · · · · ·

M marine    B beetle    T desk    ◎ destination
█ tall rack or post     ▬ low freight case
```

I ran [GridSearch and GridHasSight](../../plugins/grid/game/Grid.m)
on this plan with one stationary beetle at F2. Both the desk and racks
block movement and sight. Cases block movement. The result counts
exposure from that one position, without predicting enemy turns or hits.

| Route from F5 | Shortest path to the desk | Cost at 4 AP per turn | Visible stops after leaving F5 |
|---|---|---|---|
| Open the door | F4 → G4 → H4 → I4 → J4 → J3 | 1 proposed open action + 6 steps, 2 turns | F4, G4, H4 |
| Stay sealed | G5 → H6 → H7 → I7 → J7 → J6 → J5 → J4 → J3 | 9 steps, 3 turns | None |

The tricky stop is **H4**. Spending one point to open and three to move
ends the first turn in sight. The marine could instead open, fire for
two points and use the last point to step aside to G5. On the long route
the squad can advance behind the I-column rack. The far rack at H3–I3
protects the last approach to the console. Remove it and the same bypass
needs a fresh sight check.

For a second angle, station a rifleman at F8. With the door open, F8 can
trade shots over the case at F7 and takes one damage on a hit. F5 takes
two. D7 behind the rack cannot be targeted from F2. This gives each
prop a job that the player can predict from its silhouette.

## What the reference shows

TapFire describes [Rift Legends: Hero Escape](https://play.google.com/store/apps/details?id=com.tapfire.wild.league.rift.legends)
as a room-clearing action shooter. The two supplied stills match the
[Kunal Plays 2.0 walkthrough](https://www.youtube.com/watch?v=OLFQuEua5ik).
The power panel sits beside a brightly framed door. In the second view
the workbench faces a gap in the shelving. Clear floor around the machine
makes the approach readable. Neither still establishes a cover bonus.

I checked the Android 1.0.2 package (`com.tapfire.wild.league.rift.legends`,
version code 2) against [APKPure's SHA-256](https://apkpure.net/rift-legends-hero-escape/com.tapfire.wild.league.rift.legends).
The following are static observations from Unity scene `level1`, mesh UV
spans and material bindings. They do not establish trigger timing, AI
rules or the number of unique connections between rooms.

| Evidence | What to use in Signal Breach |
|---|---|
| The art hierarchy has 19 room groups and 7 corridor groups. Six growing racks form three back-to-back pairs. | Compose a room around a task. Turn repeatable props into islands, leave cross-aisles, then check each approach from enemy eye level. |
| 38 instances each of `IR_SlidingDoor`, `AutoRoomDoor`, `DoorLockSign` and `IR_DoorStatusLight`. Door assemblies have left and right leaves and front and back indicators. | One reusable opening with separate frame, leaves and state cues on both faces. Use an explicit action so moving a scout cannot accidentally expose the squad. |
| 27 floor renderers share a metal-panel material. All 27 named floor meshes span about 8 local units per UV repeat on both axes. The base and bump maps are each 1024². | Hold panel scale and UV phase across adjacent pieces. Give work areas a rim and a different finish. Keep the centre quiet for paths and AP markers. |
| Panels, pipes, vents, consoles and pillars share a room-wall material with 2048² base and emission maps. Corridor walls use a separate pair. There are also see-through variants. | Reuse a structural bay with different inserts. Separate camera obstruction from combat sight. A faded foreground wall still stops a shot. |
| Racks, crates and terminals bind a common prop atlas with 4096² base and 2048² emission. Door status and pool textures are only 128² each. | Put detail on the top and front edges of equipment. Reserve small, independently switchable lights for usable objects. |

No reference assets are needed for this proposal.

## Why the current gates stay open

[The deck plan](tools/cold-return.json) describes four openings of 6,
6, 6 and 6.5 m. [The builder](tools/cold_return.py) puts a lintel,
sign, lamps and posts around each gap. [The compiler](tools/cold_return_tactics.py)
selects a destination beyond each threshold and exports fixed movement
and sight masks. [The game](game/BreachTactics.m) advances checkpoints
and has no door action or leaves to animate.

The compiled 57 × 36 plan already contains **115 low-cover cells**.
All four gate spans have four walkable crossings apiece. A door across
the middle two would leave two open. There is also a sight-only crossing
beside Intake at folded x = 21 m and beside Recovery at x = 64.5 m.
Both connect low-cover cells. The side solids stop at 1.22 m, below
the 1.26 m sight test. Check the entire partition when sealing a room.

## How to build the first bay

1. **Author the opening once.** Try Pressure Lock first. Retain the outer
   frame and fill the outer lanes with full-height returns. Align the
   inner clear width to two grid lanes. At z = −8 m, try jambs at x = −6.75
   and −3.75 m. The lanes at −6 and −4.5 m each leave 0.27 m beyond a
   0.48 m unit radius. This shifts the centre 0.25 m right of the old
   sign. Recenter the sign and lamp. Store ID, span, facing and state in the
   plan. Transform the span with the deck through [both folds](tools/cold_return_fold.py).
   Emit crossed edge pairs from the final world coordinates. Keep the
   underlying deck continuous. Bake and validate reachability with the
   leaves open. A service loop must rejoin at the required checkpoint.
2. **Make opening deliberate.** Start closed. A marine on either adjacent
   threshold cell can spend 1 AP to open. Keep it open until retry.
   Show an amber seam and closed bars, then separated leaves, a clear
   sill and inward-facing guide marks. For a later powered variant, put
   the switch on the reachable side and show a distinct broken-circuit
   symbol. Keep the objective separate from the door state.
3. **Share the rules.** Keep immutable base masks and a per-mission copy
   for [movement and sight](game/BreachTactics.h). Overlay every closed
   span on both masks. Rebuild from the base on change so opening cannot
   erase a wall. Block new orders during travel of the leaves. Once clear,
   update both masks, shared fog, shot targets, enemy decisions and route
   badges together. Check both directions, corner shots and diagonals.
   Movement requires both corner paths. Sight needs only one.
4. **Give cover a readable height.** Use a 0.9 m case with a broad flat
   lid for low cover. Use a solid 2.1 m rack with a deep cap for concealment.
   Mark the actual solid footprint. Leave at least one clear cell past
   each end and verify the swept path. Low cover halves damage only for
   an adjacent target on the protected side. Foreground cutaways should
   preserve the base, door indicators and tactical collision.

## Texture and lighting pass

| Surface | Authoring recipe |
|---|---|
| Deck | Use the existing [metre-based UV projection](cgame/BreachDepotMesh.m). The [current constants](cgame/BreachDepotMesh.h) give a 4 m repeat. Keep that scale for the first pass. Align seams across cuts and use [fixed-aspect trim](tools/cold_return_floor.py) around the console pad. Paint screws and fine grooves into the base. Model only channels deep enough to cast a visible shadow. |
| Wall bay | Build a recessed centre, two proud ribs and a top cap. Alternate a plain insert with a service panel, pipe bank or vent. Use repeating metal on broad faces and a fitted UV rectangle for a unique face. Sample existing service-sheet cells for small panels. Put bevels on the silhouette. |
| Door | Bake the fixed jambs and pockets. Keep each sliding leaf on a separate moving node, outside the static lightmap. Fit the face once per leaf so the seam meets in the middle. Swap a small masked status strip and local floor glow with the state. Keep coloured spill out of the permanent bake. |
| Props | Reuse [painted prop meshes](tools/cold_return_props.py), their baked vertex lighting and shared 256² detail map. Give low cases a pale top lip and tall racks dark vertical uprights. Keep saturated cyan on usable controls. Check the tops from both camera directions. |

The [material loader](cgame/BreachDepot.m) repeats ordinary diffuse maps,
clamps paired lamp maps and uses a separate UV set for the deck lightmap.
Keep the current baked lighting for the first pass. A floor normal or
reflection pass would need its own shader and performance check. Judge it
later against readability of silhouettes, fog and move markers.

**Acceptance checks for a prototype** — Closed leaves stop routes, shots
and new visibility from either side. Opening charges once and permits a
shot in the same turn. Retry restores the seal. A second closed door and
nearby walls stay blocked. Check the reversed middle leg, every checkpoint,
the lift, flanking damage and an enemy's route after a breach. At portrait
zoom the player should distinguish a solid rack, low case and operable door
before selecting a unit.
