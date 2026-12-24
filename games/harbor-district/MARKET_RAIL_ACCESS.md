# Market elevated station — visual geometry pilot only

The Market station had four real street stairs that stopped at the old
y=4.66 mezzanine, 3.06 m below the y=7.72 platforms. The old mezzanine's
center crossing under the girder had only 1.11 m headroom. It was never
a playable station. This pilot corrects its **physical rendered geometry**,
not the player collision or NPC route graph. Do not advertise playable
rail access, station boarding, or a train ride until pedestrian-only
stepped support, rail exclusion and checkpoint handling are implemented.

## Exact authored and fitted scope

Only Market has the opt-in `sideAccess:true` in the Smena source plan.
The rail cooker fits its actual existing lower stair high ends, platform
canopy bays and the generated portal columns before emitting one compact
station-local geometry description. Central and Depot keep their original
station art. Track paths, steel portals, timings, street stairs, collision
and PWN route graph are not modified.

Market's frame uses longitudinal x along Union Street and lateral across
the tracks in actual world X/Z. Each side now has:

- A real 2 m wide outer landing corridor, lateral 9.2..11.2 m, longitudinal
  -3..3 m, top y=4.66. It joins the two existing lower flights exactly at
  their actual upper ends. There is **no** floor under the rail crossover.
- A separate 1.25 m long turning landing on the inner side, only after the
  actual center portal (longitudinal .65..1.9 m). The existing paired portal
  feet are at lateral ±8.4 m, longitudinal 0. The portal cap/crossbeam
  envelope is covered by neither the new inner landing nor the upper run;
  the ground stair entrance and ordinary outer sidewalk bypass stay exact.
- A real upper stair 1.5 m wide, center lateral ±8.0 m, longitudinal 1.9..8.7,
  with seventeen **horizontal** treads per side. 3.06 m rise, 6.8 m run,
  .18 m riser and .40 m tread. Two textured steel stringers, posts, continuous
  sloping handrails and photographed tread/board finish. No invisible ramp.
- Flat landing from lateral 6.5..8.75 m, longitudinal 8.7..10.5 m, at
  y=7.72. This is the actual clear canopy bay between supports at 7.2 and
  12 m. The existing tiled windscreen starts at 12 m. Only the guardrail
  in this fitted 1.8 m opening (1.65 m after end-post thickness) is cut; the rest of the platform railing
  and all existing data-derived station nameplates are preserved.

The exact center portal invalidated an earlier potential stair running
through longitudinal zero. The cooker rejects that location and any
further portal intersecting the run/landing, unusable canopy bay, invalid
human-scale treads or missing turning landing.

Independent actual sixth-wave packed-map fit:

| Clearance | Result |
| --- | ---: |
| Ground-facing outer lower corridor | 2.00 m |
| New inner turning landing | 1.25 m depth |
| Upper flight to existing lower canopy, includes .09 m rail | 0.180 m |
| Upper flight to platform canopy, includes rail | 0.455 m |
| New upper landing to swept train outer side | 3.240 m |
| Coach half-width / top of roof above ground (shipping loop-coach geometry) | 1.360 / 10.210 m |
| New road headroom (test target) | ≥4.30 m |

No new raw assets. All pieces use the actual shared rail materials and
the existing steelwork builder, contact AO and camera cover system.

## Verification

Run the exact cooker on the authored map. With the pinned city-tool
environment, the portable fit check reads the real cooked stations,
portals, and shipping train vertices. The optional `--before` map validates
that stripping only the Market access recipe restores identical prior
rail data and that the other physical world/route files match byte for byte.

```sh
uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python \
    --with-requirements plugins/city/tools/city/requirements.txt -- \
    python -B plugins/city/tests/check-market-rail-access.py --map COOKED_MAP --before BASELINE_MAP
```

The optional native review examines actual generated steel triangles,
including the existing portal and canopy, not an approximate box mockup.
Tests 34 horizontal upper tread tops, actual side/turning/upper landing
surfaces, sampled 2.10 m headroom, continuous handrails, retained platform
guards and actual clean opening, absence of center under-track floor,
unchanged ground collision and absent gameplay decks; verifies no new
station art below the 4.30 m ground-car envelope and exact sign geometry.
The added station geometry budget is ≤2,000 triangles, native counted.

```sh
make -s -j4 -f games/harbor-district/tests/Checks.mk review=MarketRailAccessReview build/HarborChecks/Reviews/MarketRailAccessReview/review
build/HarborChecks/Reviews/MarketRailAccessReview/review COOKED_MAP
```

For matched native visual review, copy the exact cooked map and remove
only the `sideAccess` key of Market in `elevated-rail.json`. Capture both
with `games/harbor-district/tools/capture-market-rail-access.sh MAP OUTPUT`:
same lower turning landing, upper platform and unchanged Central
street-level control (six captures total). Elevated review cameras are not in-game player access.

The follow-on **gameplay** issue remains open: share these real treads
and landings with a pedestrian-only, layer-aware walk support type; preserve
vehicle collision and existing road/bridge decks; enforce railings, track
exclusion and headroom; checkpoint only physically valid support; test
continuous input up/down and reject wrong floor and vehicle access. No
train dwell, fare, boarding or NPC routing changes in this pilot.

Native acceptance of the isolated pilot: run 51502694350, job
159164894892. All core native checks and the exact same-source comparison
passed; Market station steel geometry increased from 9,624 to 11,600
triangles (+1,976). Actual generated surfaces passed the full headroom,
tread and guardrail audit. The Central before/after control JPGs were
byte-identical. The two Market native captures show the actual new flight
and platform opening. This verifies the geometry only, not player or
passenger access.
