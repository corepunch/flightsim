# Waterfront art studies

The following stand-alone Scener studies live in the art library outside
the app. They have no world placement, collision or boarding role.

## Pier decks

The [launch](../scener/prefabs/coast/launchPier.blk) and
[liner](../scener/prefabs/coast/linerPier.blk) each use one continuous deck.
The top is a strip of triangles between two straight edges in plan.
Vary the left and right heights independently by up to 4 cm and keep both
ends level. Each diagonal goes from the right corner of the seaward row
to the left corner of the next row. The original light teak material draws
the 25 cm joints and fades them as they approach pixel size.

| Pier | Pile pairs | Top triangles, near / far | Whole pier triangles, near / far |
|---|---:|---:|---:|
| Launch | 4 | 6 / 2 | 172 / 92 |
| Liner | 6 | 12 / 4 | 268 / 140 |

At 38 m the [posts](../scener/piers.xml) keep their positions and height.
A painted top face replaces each cap. Both levels share three material
sections and the same photo. Together the piers use 440 triangles up
close and 232 at distance.

Run `python3 -B ../../plugins/city/tools/props/pack_piers.py` from games/harbor-district after editing.
The cooker writes both meshes and extracts the walking surface from the
near decks into [decks.json](../../../../games/harbor-district/Art/Waterfront/decks.json). Add `--check`
to verify all three files.

### San Andreas jetty reference

These are measurements from the local PC disc. Streamed IPL records link
to the listed distant models through the corresponding text IPL. Counts
in the top column cover only the walkable upper faces. Whole models also
include sides, bottom faces and fittings.

| Model IDs | Deck | Top triangles, near / far | Whole model triangles, near / far | TXD tile, near / far |
|---|---|---:|---:|---|
| 11495 / 11619, `des_ranchjetty` | 22 × 1.8 m | 6 / 2 | 168 / 60 | `beachwalkway` 128² / `beachwalkwayLOD` 32² |
| 12990 / 13483, `sw_jetty` | 30 × 5 m | 12 / 8 | 356 / 86 | `cratetop128` 128² / `cratetop128LOD` 32² |
| 11496, `des_wjetty` | 16 × 7.04 m | 2 / — | 142 / — | `boardwalk_la` 128² |

The ranch jetty in `countryn_stream1.ipl` has three flat spans. Its
near deck uses 28 triangles including sides and underside. The diffuse
tile carries five plank bands and repeats about 7.7 times down the deck.
The distant deck is a single 12-triangle box. The jetty in
`countrye_stream12.ipl` varies the elevation of the two edges at 5 m
intervals. Harbor uses the same broad spans with gentler changes in height.

## Priorities for the next sets

Reference counts come from primary placements in the local San Andreas
PC map. The model ID precedes the count. Linked distant meshes are
excluded. The zones cover different amounts of land, water and streets.
Use the counts to distinguish a repeated kit from a single landmark.

| Priority | Observed reference | Proposed Harbor use |
|---|---|---|
| 1. Promenade | Verona Beach has benches 1280 × 45 and planted boxes 638 × 16. Santa Maria Beach has low lights 1215 × 26. | Reuse the open bench and bin in two small bays. Put low lights along the edge and plant existing shrubs in raised troughs. Preserve the walking lane behind the seats. |
| 2. Beach hut | Santa Maria Beach has hut 3615 × 8. | Try one raised lookout on the east beach, clear of the picnic aisle and waterline patrol. Check its silhouette from the sea. |
| 3. Working marina | Bayside Marina has coastal lamps 1223 × 9, boat offices 9361 and 9362, three box piles across 1431 and 1440, five bags 1264 and a dumpster 1227. | Put a small office and a lit entrance by the long pier. Group deliveries on the land side. Keep the deck and passenger disembarkation clear. |
| 4. Food and exercise | Verona Beach and Santa Maria each have one food cart 1340. Verona has a gym 6066 and individual exercise props 2629–2632. | Place a single food cart beside a picnic area. Reserve a separate beach for a small exercise court. |
| 5. Landmark | Bayside has one lighthouse 9237. Santa Maria has a Ferris wheel 6298 and 10 seats 3752. | A navigation light at a headland would suit Harbor's shipping lanes. A recreation pier would need a separate layout. |

The volleyball net 1639 and beach ball 1598 appear in the model
definitions. Neither appears as a primary placement in the coastal
inventory. Treat them as optional ideas. See the [district reference](SAN_ANDREAS_PROPS.md)
and [prop workflow](STREET_PROPS.md) for model budgets and review steps.
