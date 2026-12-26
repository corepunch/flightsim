# Vector Interchange review

The courier from The Archive arrives at a transit interchange where a false
beacon is being fed into the service system. The squad reads the decoder,
isolates the relay, cuts the raised amplifier, secures the array against a
Lantern, holds the junction and boards the service lift. The exit resolves
when a marine reaches the lift car. The mission ends at boarding.

The east path crosses the raised amplifier and descends into the antenna
rotunda. The low service spine intersects the rotunda from the west and
connects back to the junction through a second corridor. The alternative
replay explicitly visits the spine before mustering. Both sequences complete
the same six objectives.

## Compiled revisions

The visual studies use actual compiled BSP triangles, vertex colors and
embedded lightmaps with a diagnostic orthographic camera and flat material
tints. Native gameplay captures use the regular player camera in CI.
Exploratory PNGs and intermediate BSPs stay outside Git.

| Study | Finding and change |
| --- | --- |
| 1 | Tested the transit deck, amplifier stairs and a heavy guard. The normal replay could eliminate the guard before it took a step. Replaced that encounter with the Lantern specialist and moved its release to the amplifier approach. |
| 2 | The first Lantern route produced four wins and four actual Lantern projectile attacks. Added the physically bordered lift floor and linked its scan strips to the boarding route. |
| 3 | The bare antenna rectangle hid the array's purpose. Chamfered its outline and fitted a stepped reflector, three bearings and an inlaid service apron around the assembly. |
| 4 | The low return corridor went dark between its stations. Fitted supported task luminaires and separate lane dashes along the usable centerline. Four voluntary service-route replays reached the alternate corridor and completed the same objectives. |
| 5 | The decoder was a console in a broad undifferentiated floor. Added a dry island with three aligned inspection scopes and clear access around its sides. |
| 6 | The upper gallery lacked a recognizable power plant. Installed a bank of three tall ribbed amplifiers on a single foundry platform while preserving both stair connections. |
| 7 | The arrival bay read as a generic room. Added a wall-mounted courier collar, paired capstans and a clear docking stripe toward the decoder. |
| 8 | The calibration run needed a middle landmark and a choice of approaches. Added two separated pairs of cover-height calibrators, with clear flanks and a maintenance crossing between them. |
| 9 | The junction had few readable features near the rally marker. Added a protected console bank facing a clear muster area and separated the real northern vent from the squad's station. |
| 10 | The lift bay needed a recognizable physical threshold. Replaced the generic cabinets with two tall split guide towers and illuminated carrier points around the original flush boarding floor. |

The shipping package uses the two-bounce compiler mode. The game retains the
same authoritative grid, trigger runtime, tactical inputs and renderer as the
previous missions.

## Portable playback

The final two-bounce package contains 530 visibility clusters and five
embedded RGB lightmap pages in 3,121,132 bytes. The compiled geometry
oracle verified 1,363 walkable cell centers, 4,317 legal hull transitions,
40 true stair traversals and full wall backing for all eight signs.

The final package produced 32 ordinary wins in 33–37 turns and 32
service-spine wins in 35–40 turns. Each play kept all four marines alive,
completed all six objectives, used all three consoles and released all
seven finite waves. The Lantern fired 28 projectiles during each set of
32 plays. The ordinary direct-light and two-bounce versions produced
6,379 identical replay records. These are deterministic engine turns.
The 35–45 minute human target remains a design estimate.
