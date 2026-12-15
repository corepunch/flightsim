# Harbor waterfront inventory

Use the [map workflow](WATERFRONT-MAPS.md) to compare Harbor with the two
Los Santos beaches at one scale. Run the [road generator](../STREETS.md)
when adjusting the access routes.

## What is on the map

Counts describe the resolved starting layout. Each placed object counts
once, including models that have two levels of detail.

| Area | Distinct designs and current use |
|---|---|
| Six [beaches](../Swift/Coast.swift) | One parasol in two canvas colours, 16 red and eight blue. Nineteen have towels. Five have a pair of loungers, one low and one raised. The west beach keeps its towels. |
| Picnic areas | One uncovered table with integrated benches, three on the northwest beach, three on the east beach and two at the island stops. |
| [Pier approaches](../Swift/Fleet.swift) | Two [Scener piers](#pier-decks) with capped posts and a life ring beside each approach. A launch and a liner start next to the piers. |
| Shore planting | Three variants each of palms, trees and shrubs. The mainland and island have 27 palms, 16 broad trees and 75 shrubs. |
| [Street furniture](../Swift/DistrictDefinition.swift) | Eight benches across three designs, eight bins across two designs and 30 lamps. All sit inside the street grid. The two pier-style benches are on the avenue at (−5.99, −74.70) and (−5.99, 69.30) metres. |
| Signed waterfront businesses | Two hotels, two restaurants and two real estate offices. The shop signs face the approach streets. |

The sand starts at the city boundary, 120 m from the centre on either
axis. The outermost streetlamp centre is at 90.03 m. The closest street
bench to the sand is 45.3 m inland. The picnic seats serve two local
groups, leaving long stretches without a seaward-facing bench. The
western runway occupies x = −115.5 to −102.5 m for z = −108 to 108 m.
Keep that approach clear.

## Pier furniture

The launch and liner serve as boarding jetties. Their dimensions follow
the small jetty references below. Santa Maria and Verona are large public
piers whose approaches alone occupy much of a Harbor street block. Use
their furniture mix and keep the boarding areas clear.

| Location | Benches | Lights | Life rings |
|---|---:|---:|---:|
| Santa Maria deck | 15 | 43 | 5 |
| Verona deck | 27 | 26 | 19 |
| Harbor launch, 22 × 3.2 m | 1 | 2 | 1 |
| Harbor liner, 29 × 4 m | 2 | 3 | 1 |

The two additional rings on sand belong to the approaches. The decks
reuse the Scener pier bench and life ring from the street kit. The new
[bollard light](PIER-LIGHT.md) uses 56 triangles nearby and 26 at distance.
Each placement uses a distance along the pier and an offset from the edge.
The deck profile supplies its height. Foot collision follows the model's
oriented footprint. Test walking down the centre and getting off both
ships after moving a prop.

## Pier decks

The [launch](Scener/prefabs/coast/launchPier.blk) and
[liner](Scener/prefabs/coast/linerPier.blk) each use one continuous deck.
The top is a strip of triangles between two straight edges in plan.
Vary the left and right heights independently by up to 4 cm and keep both
ends level. Each diagonal goes from the right corner of the seaward row
to the left corner of the next row. The original light teak material draws
the 25 cm joints and fades them as they approach pixel size.

| Pier | Pile pairs | Top triangles, near / far | Whole pier triangles, near / far |
|---|---:|---:|---:|
| Launch | 4 | 6 / 2 | 172 / 92 |
| Liner | 6 | 12 / 4 | 268 / 140 |

At 38 m the [posts](Scener/piers.xml) keep their positions and height.
A painted top face replaces each cap. Both levels share three material
sections and the same photo. Together the piers use 440 triangles up
close and 232 at distance.

Run `python3 -B Tools/pack_piers.py` from Games/HarborDistrict after editing.
The cooker writes both meshes and extracts the walking surface from the
near decks into [decks.json](../Data/Waterfront/decks.json). Add `--check`
to verify all three files. The street prop review compares foot heights to
the rendered triangles and captures both approaches at both distances.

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
