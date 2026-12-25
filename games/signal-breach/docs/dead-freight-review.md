# Dead Freight: visual and tactical acceptance

Mission 03 is a cargo operation: read the manifest, assemble two marines at the crane, then board the service tug. Its first mobile ranged Skitter follows two Sentry-only missions. Other experimental decks are not included in the catalog.

## How to read the evidence

Each intermediate contact sheet renders the *actual new Quake III BSP* from four fixed cameras with its compiled vertices, materials, UVs and baked lightmaps. This is not a native gameplay screenshot: intermediate geometry review has no actors, HUD or fog. Native game captures are a separate final gate. The portable combat witness issues legal commands in the production tactical simulation with swept WorldTriggers; successes and losses are both retained. A human 15–20 minute playtime is a design target, not a stopwatch result.

|Revision|BSP SHA-256 prefix|Visual review and decision|Playable cells / clear hull traversals|Two fixed combat seeds|
|---|---|---|---|---|
|Baseline|f9ccdd44a083|The map reads as a grid of near-identical mustard rooms. Dominant zigzags on every floor compete with routes; two small opposite props repeat.| | |
|1: identify work zones|4f10f31e74c6|Neutral sill plates in boarding and a warmer narrow cargo stripe instead of blanket hazard paint improve the route. Similar-sized bays still look interchangeable.|897 / 2,876|wins in 23, 22 turns|
|2: reshape the apron|b946004a36ba|F/G are one open double-length freight shed; E/H open out into a loading apron. Real chamfers mark entry/exit. Repeating prefab storage pockets still undermine the place.|856 / 2,747|wins in 20, 21 turns|
|3: fit freight equipment| contact sheet |A mooring winch, staggered strapped freight, Dewars and a manifest console stand on their actual cover cells. Boarding and manifest are distinguishable; still no convincing crane silhouette from the muster point.|858 / 2,775|loss at 15 (1/3 steps); win at 24|

|4: working gantry|39e6dbf48916|Changed the crane from a thin object behind the boundary into a backstayed portal over the actual muster point, with rails, bridge, trolley and hook. Next issue: existing vent looked like ordinary wall furniture.|858 / 2,775|loss 15; win 24|
|5: cut duct mouths|c1bcd180cd64|Cut recesses through the front layer of the real wall. Reveals, dark backstop, open louvers, amber frame and threshold marks read as an emergence opening. Local backstop and nearby player hull sweeps remain solid/correct.|858 / 2,775|loss 15; win 24; broader 19 wins / 20|
|6: fixture-led work lights|14286538beee|New bulkhead booms, visible lamp faces and contrasting cool arrivals / warm handling lights replace generic room-center lights. The first vent was partly hidden by a projecting fixture from the squad-camera angle.|858 / 2,775|loss 15; win 24|
|7: actual conveyor trench|49ee796ce05b|Moved the light away from the vent. Sunk working rollers through the handling bay with real gap cells and solid, crossable bridges. The objective now has a function. Both fixed seeds lost; this layout did not pass combat acceptance.|830 / 2,594|losses at 15 (1/3) and 18 (2/3)|
|8: service route + cover|4509cecb9ca2|A direct manifest→freight doorway avoids walking back through receiving; original route remains valid. Shoulder cover at the crossway and new, local vent triggers remove the concentrated ambush without altering the test or unit HP.|836 / 2,594|24/24 wins at 19–24 turns, no stalls|
|9: painted wayfinding|61d97bbb53a6|Four transparent, original wall stencils give room names without signboards or cast shadows. First view revealed two letters competing with projecting light fixtures. End zone was still empty despite “board the tug.”|836 / 2,594|wins 22, 21|
|10: actual boarding|8f306debba7e|Relocated paint away from light mounts. Built a four-seat crew coach, hitched the yard tractor, fitted the doorway/step and filled its real occupied cells. The objective marker now terminates at the physical boarding step; the deep door and handholds remain visible from above.|828 / 2,544|32/32 wins, 19–24 turns, median 20; no stalls|

### Final portable evidence

* 49 × 37 logical grid; 10 distinct spaces, one double-width central shed; 828 legal standing cells, 17 low-cover cells. All 2,544 valid orthogonal/diagonal marine hull sweeps checked against **compiled** BSP collision. Both open trenches are below floor level; their crossings physically support soldiers.
* 32 independent shot seeds. 67–95 accepted player moves (median 75), 9–25 shots (median 14), one explicit console use per winning run. 12–16 movement turns without a player shot (median 13); this is not time-to-think or elapsed human playtime. Optional routes can leave a vent dormant at extraction.
* Both earlier layouts with genuine losses and this final run use identical playable HP, AP, chance and simulation code. No scripted teleportation, wait-to-win, immunity, hidden enemy lookup or seed rerolls.
* 2,134,868-byte Q3 BSP (compiled production mesh, VIS, baked lightmaps). 19,986 rendered BSP triangles in the whole asset, not a simultaneous draw count. Four small 256×48 transparent painted labels. Phase-10 evidence is offline; native game frames remain a separate required gate.

## Mac playthrough and two follow-up art passes

The ordinary portrait entry on candidate `65369790` completed all three objectives on a real hosted Metal device: **83 accepted moves, 14 shots, one console interaction and a real vent release**. The first-shot recording has 18 distinct frames, not a held still. The route from the manifest office is a permanently open service doorway; the console reads the manifest and advances the operation, not a door-unlock command.

The genuine camera exposed two defects the wide intermediate images had missed.

|Revision|BSP SHA-256 prefix|Change and measurable result|
|---|---|---|
|11: clear the muster lane|`cc352a0342bb`|The pass-10 overhead gantry crossed the heads and torsos of marines. Rebuilt it as a counterweighted wall-mounted jib over the western belt; central crossings are open to the ceiling. At the production portrait camera, blocked upper-body samples changed from **27/180 to 0/180** across the 20 legal central lane cells. No camera, shader or depth override. Replaced the repeating pressure-hatch field with neutral steel; four service hatches remain at equipment stations. 32/32 extractions.|
|12: operating details and label|`647e914f84cb`|The boarding room now has a closed, locked, modeled pressure hatch with windows, locking dogs and controls. The full instruction remains in the HUD; the short localized stage counter sits above the target ring instead of clipping the sentence through the ring. 2,179,832-byte BSP. Across 2,544 legal movement edges, zero decorative intersections among 13,906 triangles within infantry height. 0/180 overhead sightline obstructions and 32/32 extractions in the same seed panel.|

The hosted gate uses the default portrait camera and ordinary orders all the way through extraction. It fails unless it photographs both the crew approach and a living marine standing on the actual muster square, as well as a real vent response, the manifest, first combat and coach.
