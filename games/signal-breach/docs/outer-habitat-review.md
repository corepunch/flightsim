# Outer Habitat review

The squad brings the residential ring back online after leaving Vector
Interchange. Amber floor markers lead across the raised sun deck. Cyan
markers lead through the lower water-service bypass, where the tank island
breaks sight lines. Both reach the same coupler and both can be traversed
in the reverse direction. From the coupler, the squad climbs to reserve
power, descends to atmosphere watch, musters and crosses the shelter
bulkhead to extract.

## Ten cooked inspection cycles

The baseline and ten revisions were captured from compiled Q3 geometry
with the actual embedded lightmaps and vertex colors. The diagnostic camera
uses orthographic projection and flat material tints. These previews do not
draw live actors or the moving door panel. The native witness records those
with the regular tactical camera and fog. Intermediate BSPs, before/after
images and logs are preserved separately from the release source.

| Cycle | Before → after | Observation and verified change |
| --- | --- | --- |
| 1 | 01 → 02 | The north stairs overlapped their lower landing and the watch used the same cell for secure and rally. Trimmed the overlapping floor and moved muster to the adjacent watch forecourt. The cooked stair and objective checks passed. |
| 2 | 02 → 03 | The split was readable from above but the paths had no visual continuity at the approaches. Added amber and cyan inset dashes from bus isolation toward the coupler. Both four-seed replay policies still chose their own branch. |
| 3 | 03 → 04 | The open shelter corridor offered no distinct end to the power route. Installed a wall-backed lintel and a moving shelter bulkhead that opens from the watch approach. Both route replays crossed the actual door lane. |
| 4 | 04 → 05 | The sun-deck fixtures read as utility crates. Replaced their tops with compact terracotta hydroponic beds with actual stems and leaf clusters. The existing low-cover hulls and both approaches remained usable. |
| 5 | 05 → 06 | The low branch offered cover but few decisions before the coupler. Added a water-service crawler duct and moved the coupler vent off its direct approach. Both branches reached the objective, cleared all finite slots and kept their route separation. |
| 6 | 06 → 07 | The southern face of the tank island was hard to read. Added copper feed pipes and two wall-supported task lights along the bypass. The cooked support, hull, sign and vent probes passed. |
| 7 | 07 → 08 | The sun deck still resembled an exposed utility gallery. Fitted steel-framed glazing cassettes to its pressure walls, leaving the duct opening and sign backing clear. Both paths and all sign probes passed. |
| 8 | 08 → 09 | Reserve equipment was a set of plain cabinets. Added insulator towers, recessed status lights and paired floor bus strips that terminate at the reserve console. Cover levels and all console approaches passed. |
| 9 | 09 → 10 | The storm shelter lacked a refuge silhouette. Added two recessed cots, edge runners and paired fixtures on the corridor's real wall. The gate remained the only access and both runs extracted through it. |
| 10 | 10 → 11 | The final approach to some risers was hard to distinguish from the zinc deck. Added segmented markers on four real landings and cooked the two-bounce release lighting. Support and clearance were checked again at the actual treads. |

## Qualification

The runtime uses one elevation-coded tactical board with four traversable
stair runs and two separate upper decks. The shared trigger adapter validates
the flat shelter mount, updates its movement and sight masks as it opens,
and holds each reinforcement while its actual arrival cell is occupied.
The signed simulator package and native gameplay witness are covered by
the Signal Breach campaign acceptance workflow.

The native playback measurement is the elapsed wall time of actual gameplay
orders, capture and checks. The human playtime target of 35–45 minutes is a
design estimate for deliberate play.
