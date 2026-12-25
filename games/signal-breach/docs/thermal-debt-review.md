# Thermal Debt — Mission 04, terraced plant review

Original level, not a reconstruction of another game's map. The player reads
the cold-feed console (1 AP), secures the named Titan and its objective cell,
assembles two living marines at the return manifold, and reaches the spillway
threshold. There is also a longer western compressor/workshop route. The
first flat design was rejected: the open rooms looked too arena-like and its
floor field was too uniform. It is not the shipping candidate or the basis
for visual acceptance.

## Real architecture and tactics

The revised plan uses ten distinct compartments and a continuous physical
deck at three principal elevations: the lower work deck at 0, return terrace
at 0.60 m and upper cold-controls gallery at 1.20 m. Three 15 cm-high treads
in each authored stair cell, a real balcony above the lower inspection lane,
deep heat-exchanger wells, guardrails, exposed retaining fascias, narrowed
bulkhead passages and flush textured stair nosings give actual architectural
depth. The height is not painted onto the map. This is one logical deck,
with true physical differing heights; not stacked walkable floors.

The shared compiler uses one authoring plan for actual walkable surfaces,
cover, vision blockers, collision and vent positions. Structural Q3 brush
surfaces carry baked lightmaps. Fitted equipment and fixed props are Q3
static vertex-lit geometry, with matching physical clip footprints where
occupiable space is blocked. No separate set of runtime scenery props.
Existing original/CC0 industrial texture roles and trims produce the cool
ceramic/metal control floor, dark grating, warm furnace, recessed channels,
finished pressure lock and different work-area inlays. No copyrighted
reference images or donor geometry are packaged.

The held Titan is a real two-cell enemy with a reserved square footprint
and genuine physical sweep clearance. Its finite regional arrival wakes it
behind the furnace, not falsely from a one-cell duct. All other arrivals are
visible, authored vents with a response turn. Crawler and Titan attack
through real contact, never by firing a projectile, while Skitter is mobile
ranged. The optional western reserve may remain dormant when the normal
route is taken. Role stats and attack families come from
[balance.json](../config/balance.json), not from the map.

## Screenshot-driven review log

All intermediate frames are honest **offline renders of the compiled BSP's
real triangles, albedo UVs, baked RGB vertex lighting and lightmaps**, not
native gameplay or concept art. Direct-light preview cooking made the eleven
consecutive revisions fast enough to inspect each before changing the next
one. The production candidate is separately baked with two radiosity bounces,
then independently verified in the ordinary native game. The initial rejected
flat gallery is recorded separately as a negative reference, not a finished level.

| Pass | Looked wrong in the actual preview | Concrete next change |
|---|---|---|
| 00 | New compact terraced baseline: dark grate stairs disappeared, sign and upper/lower levels were hard to distinguish; first large spawn did not physically fit. | Retain actual stepped architecture, ten chambers, recessed thermal wells. Reject the initial inaccessible Titan anchor. |
| 01 | Cold approach and raised stairs blended into the surrounding floor; wall label was too crowded. | Put bright zinc tread faces and separate textured lanes against the dark recessed trench; clear signs, inset legal wide spawn. 3/3 trial wins, movement still insufficient. |
| 02 | Solid stair sides hid the drop and dark floor read as one uniform strip. | Open guardrails, distinctive floor fields, widen the lower avenue. Wide-anchor component still constrained; don't call it ready. |
| 03 | The furnace geometry left the Titan in an isolated southern pocket; the top walls were unnecessarily black. | Make a genuinely wide passage around a permanent service core and coherent wall caps. Five complete wins in 20–22 turns; Titan moved in every seed. |
| 04 | Low-angle frame lacked visible riser depth. | Integrate physically mounted cyan/amber guard lamps with actual light sources at stair edges; inspect the visible descent, not a light-only claim. |
| 05 | The decorative raised nosing strips intruded into real body clearance. | Make distinct trim bands part of the actual flush stair brushes, not overlays. Preserve tread height and actual trim texture. |
| 06 | Raised controls and lower work deck were separated by a wall rather than an interesting observable difference. | Open a real high balcony over the low inspection lane, add open rails/fascia, tighter floor markings and clear label. The actual close view shows three distinct elevations. |
| 07 | Upper cold feed still looked like an empty room around one tiny terminal. | Add a two-cell operator island, screen controls, contrasting working floor and exposed supply pipes on the balcony fascia; its blocked footprint is real. |
| 08 | Optional western compressor and maintenance rooms looked like unrelated little turbines on empty slabs. A floating stripe on a stair approach intersected a physical tread. | Add a three-cell compressor vessel assembly and actual workshop bench, with distinct inset materials; remove redundant mid-tread threshold overlay. The independent physical audit found no remaining intersection. |
| 09 | The newly modeled equipment was partially hidden behind the near wall in the normal review camera. | Move both fixtures into the visible working bays, maintain real approaches, add physically mounted lamps. Low bench height now matches the low-cover contract. |
| 10 | Upper east inspection and lower auxiliary return still looked like generic rooms. | Create an original inspection instrument bank and horizontal return-pump manifold, different finished/grated floor fields, backed wall-written INSPECT/PUMPS stencils. |
| 11 | Exit was a broad empty slab which did not read as a pressure lock. | Add two real physical inspection cabinets, grated side inspection strips, differentiated central pressure floor and clear unobstructed three-cell escape corridor. Inspect actual frame: machines visible, path intact, shading distinct. |

The initial estimate for human playtime is 20–30 minutes, not a stopwatch
result. Each complete simulation replays accepted moves, real shots, actual
trigger releases, AP/HP and enemy routing; it does not skip gameplay.
Measure distinct complete real human playthroughs before asserting a
human duration.

## Verification obligations / scope

- The ground profile uses a bounded optional byte per one-deck tile, not a
  duplicate mesh or inflated path array. Old null-profile maps are unchanged.
- Single-cell movement uses real height-limited steps; diagonals cannot cut
  a stair shoulder or unequal heights. Large actors must fit a flat square
  across every occupied/swept physical cell. A closed physical clip plane is
  an obstruction even if a naive count of floor tiles looks sufficient.
- Low cover uses the complete segment/cover-box intersection and lowest
  actual ray height through it, not just the midpoint. Both sight directions
  agree. Older flat visibility and replay hashes are pinned.
- The independent clearance gate examines actual compiled BSP brushes and
  rendered model triangles along physical tread spans. No material exemptions.
- Native actual actor carrier positions, tread support rays, forward and
  backward height-changing movements, physical projected tread picking,
  real objective and vent captures, a moving Titan before a legal attack,
  and a complete ordinary mission must pass. Off-screen compiled
  previews cannot substitute for this native gate.
- No new storage or playback policy for legacy levels. No newly unqualified
  following maps are in the chooser.

## Exact final offline acceptance

- Full two-bounce production IBSP46: **3,621,332 B**, 38,170 compiled
  triangles, 406 visibility clusters, five lightmaps, 34 shader aliases to
  14 existing original/CC0 material roles, seven original wall stencils.
  Paired BSP SHA-256:
  `1a127b31fd6f91e5850a2cf125052955af29bdb5a348209ff2669cb210835acb`.
- **642** genuinely supported walkable tile centres (previous flat rejected
  design had 1,010), 1,760 independent actual brush/body-clear legal
  segments and 40 elevation-crossing legal edges. Twenty-six authored stair
  cells each have three physical treads. The independent physical audit
  found zero original .48m body-envelope intersections against 33,170
  rendered prop triangles. 2×2 census: 108 valid anchors, 404 directed swept
  steps, 534 rejected floor anchors; 3×3 census: 31 valid, 89 directed,
  611 rejected. No false fit near clipped walls or mixed-height shoulders.
- **32/32** completed legal independent Thermal trials, 20–23 turns (median
  21), 72–87 accepted movement orders (median 77.5), 16–36 actual player
  shots (median 24). Each Titan actually moved 2–4 wide steps (92 total),
  delivered five genuine contact hits and never emitted a projectile. All
  stages completed; optional western reserve remained dormant on that route.
  The tests record completed tactical decisions, not human playtime.
- Final direct-light preview and full radiosity BSP have **3,983 identical
  complete accepted movement, action, AP/HP, held/spawn and RNG records**
  across 32 paired seeds. Exact trace SHA-256:
  `209284f59af95a1f7614fdda3a1d52e9fe2ce5d0f877fd2edb3e9698d15352f4`.
  Recreate this comparison with `--compare path/to/preview/thermal-plant`
  on `test_campaign.py thermal-plant --seeds 32`.
- Legacy Dead Freight and Perihelion replay hashes remain exact: 3,638 and
  3,355 records respectively. Old authored Freight `package()` world,
  battlefield, ASE, events and stats independently match the art/rules base.
  No old geometry assets changed and no new textures are duplicated.
- [Every actual iteration, the rejected-flat versus final redesign comparison
  and final full-radiosity geometry/room galleries](https://github.com/corepunch/flightsim/tree/1c8959c463e78f0e803e08588fcd3a0300793f94/qa/thermal-debt-terraces-154)
  live on a separate QA branch. Native actual-game screenshots and the exact
  game acceptance remain the release gate, not these compiled previews.
- Portable suite: 85 discovered, 83 passed (including the two pure-C
  Perihelion tests rerun using the available GCC after a missing-Clang
  environment error), 2 external/local-only skips. Canonical balance,
  1/2/3-cell physical replays and strict elevation fixture also pass.
  Apple Objective-C WorldEvents and actual SceneKit/Metal gameplay are
  delegated to the hosted native acceptance; no Linux-native claim.

## Native self-review and wall mount correction

First exact native run (9a341a48) completed the real game: 70 movement orders,
32 shots, actual console/vent/Titan target and four wide-anchor steps.
Native physical census exactly matched portable. It sampled 5,881 true
carrier ground frames (maximum root/support error printed as 0.0000m),
24 rises/16 descents, 35 raised picks and 248 actual tread picks (37 real
occlusions). The native portrait frames showed the real stair runs and the
pressure exit. They also exposed a **floating RETURN decal on the approach**.
Independent brush backing samples confirmed that 21 of its original 27
samples were unbacked; three samples at the old SPILLWAY edge also missed the
wall. This is a geometry/placement mistake, not a font/brightness preference.
RETURN now sits on the actual contiguous adjacent north-facing wall at
logical (37.5, 16.52), and SPILLWAY is fitted to the actual wall extent at
(38.2, 4.52). All 7 rebuilt Thermal and 4 older Freight wall decals are
physically backed and their fronts are outside real BSP solids over 17×3
samples each. The cooker rejects unbacked fixed wall text at authoring.
The actual static world, ASE, events, grid and **BSP SHA remain identical**;
only wall decal positions/width changed. All 3,983 paired action records are
still exactly pinned. This additional visible correction merits another native
capture and new exact gate. The revised witness also records a genuine
visible continuous Titan walk during ordinary enemy playback, never an
off-screen snap or staged pose. Native acceptance must be repeated at the
updated candidate, not inherited from the earlier visual defect.
