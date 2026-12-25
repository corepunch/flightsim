# Harbor District

A local-only prototype running in the FlightSim host, in its own mode and
bundle. It does not modify the Kestrel or Arcline game modes or releases.

```sh
make run-harbor-district
make tvos-device GAME=harbor-district
```

**Mac:** Click the game view for mouse-look; Escape releases the cursor.
WASD moves on foot and drives on the road. Press Space to jump while standing
or moving. Face a window within arm’s reach and left-click to punch it.
A car impact above 4 m/s can also break the glass. The frame stays solid
and each broken pane stays broken until you restart. Return interacts and boards/exits. T opens photo mode, where
Space takes the picture. The arrows do not rotate the
camera.

On a gamepad the left stick moves or steers, the right stick looks, A interacts, B jumps,
RT/LT accelerate and brake, Y opens photo mode and X punches or takes a picture.

**Map:** Press M or gamepad Menu/Options (R1 also opens it), or tap the HUD's
MAP button/radar on a touch screen. The city pauses, and the full north-up map
shows your actual visible mission markers, last vehicle and current briefing.
Tap/click a destination, or move the cursor with arrows/stick/d-pad and confirm
with Return/A. A blue route to the personal pin (or gold to the current visible
objective) follows the actual directed roads, including the ridge tunnel,
ramps and suspension bridge. Named districts become readable as you zoom.
The map shows road distance and approximate time at the signed speed limits,
not an arrival guarantee with live traffic. A pin off the road may have a
separate road access distance; water without a deck and unreachable targets
show no road route. Older cooked maps without navigation retain the direct
pin distance. Pan and zoom with dragging and scroll/pinch, the +/− controls,
or Tab/Shift-Tab. Space/X clears a personal pin; Resume, M or Menu/B returns to
the game. Quest markers and the mission clock are unaffected by your pin.

## Port Fortune

Run [Play-PortFortune.command](Play-PortFortune.command) on Mac or open the built app.
Start on Market Street next to a parked car. Press Return to board, accelerate
with W and steer with A and D. Brake with S and press Return at rest to get out.
Follow Central south to the elevated trains on Union. Three stations span
the district. Garage shutters rise as you approach the entrance.

The [district plan](maps/Smena.json) covers four square kilometres (2 km × 2 km), including the original core,
hillside villas, working-class housing, downtown, a working port, beach,
parks and roads with real turning heads.
See [street authoring](STREETS.md) to edit the terrain, roads, paths,
buildings, parks and railway.

## Checks and quests

Follow the gold diamond to Nell on Market Street. On foot, press Return
or gamepad A beside her to begin **The Tip**. You can also ignore the marker
and explore. Photograph the witness, give them a lift in **The Last Train**,
then race back to Market in **Stop the Press**. The 60-second run starts
when you stop at the pickup on Union. Return there to retry if time runs out.
[The Second Edition](SECOND_EDITION.md) continues the story at the newsroom.
Interview both sellers, find the returns car and photograph the exchange
when the bracket turns green. If the Cayo gets stuck, stop in a car and
press T or gamepad Y during the search or returns run to tow it back to Market.

Choose where Kit goes on record by stopping at the gold or mint marker.
At that press, stop and press Space or gamepad X to load. Deliver to two
different crowds in the same car. Press Space or X to finish or try the
third drop before the whistle. Story progress saves at each completed mission.
On the next launch, the last completed boundary is restored with the actual
player car, relevant contacts/passengers and chosen publisher. An unfinished
mission (including a timed delivery) starts again at its first step. To begin
a new story, open the city map and confirm **Restart story** (or R/Y twice);
the current run remains playable, and the next launch starts fresh.

[Write a custom quest in JavaScript](QUESTS.md) and try it on Mac without
rebuilding the game. The runtime reads the validated JSON output, not scripts.

```sh
make terrain-assets GAME=harbor-district
games/harbor-district/tests/check.sh
```

The headless checks need access to a Metal device for SceneKit vehicle physics.
If a sandbox hides the device, run the checks from a local Mac terminal.
The checks cover the street network, buildings, player movement,
vehicle handling, traffic and mission objectives.

[Architecture review and re3 comparison](ARCHITECTURE.md) covers pedestrian
states, the shared motion set, city placement, renderer ownership and priorities.

## Local maps

The Mac option `+set cl_harborMap /path/to/map` loads a local district
at startup. Supply the compiled district, map images, `missions.json` and
`layout.json` in that directory. The layout keeps the stable package identifier
`Smena` in `city`, shows the city name and attribution in `credit` and gives the player’s
`position` and `yaw` in `player`. See [the map workflow](STREETS.md).

## Art rules

- **No visible untextured polygons.** Every visible surface gets a texture,
  including boxes, cylinders, roof returns, recess walls, trim, soffits and
  distant models. Use tint, roughness and emission in addition to a textured
  material, not as a substitute. Invisible collision geometry is exempt.
  Geometry-first cars have an explicit exception: use solid paint, lens,
  glass and trim materials with baked vertex AO; texture only the wheels
  and upholstery. This exception does not apply to buildings.
- **Use scripts to build and convert assets.** Harbor's model pipeline
  must not require Blender or ship editable DCC assets. Keep source
  photos, reference models, and authoring scripts outside runtime data.
- **Build street props and furniture as [Scener prefabs](../../plugins/city/tools/props/STREET_PROPS.md).**
  Keep metric UVs for the entire model, including decorative lettering.
  Map shared full-colour materials at 160 texels per metre. Repeat grain along
  boards. Pack printed graphics once across both levels of detail. Reserve
  vertex colour for grayscale visibility so copies can shade independently.
- **Use real fonts for text printed on models.** For book titles, labels
  and other surface lettering, rasterize the type at its final size inside
  the existing UVs. Preserve the font's proportions and spacing. Never
  enlarge a tiny bitmap alphabet to fill a panel. Follow the
  [printed texture workflow](../../plugins/city/tools/props/STREET_PROPS.md#printed-text-on-models)
  and check the baked text in the game camera.
- **Use verified CC0 photographic textures for environments.** No generated art, painted
  swatches, procedural bricks, fake window atlases, or texture generators
  in code, including for alley walls, generic buildings and distant LODs.
  Exceptions cover the approved 32-room projection sheet and the procedural
  finishes on the [street and furniture kit](../../plugins/city/tools/props/STREET_PROPS.md).
  Missing photos are asset errors, not an invitation to draw a replacement.
  Record source, author and license in [FACADES.md](FACADES.md) or
  [STREETS.md](STREETS.md). Offline cropping, rectification, grading, UV
  wrapping and packing photos are fine. Shading, vertex AO and alpha masks
  are separate from surface color. Raised letters use geometry. The six
  [waterfront sign graphics](art/waterfront/README.md) use the requested
  original artwork on separate boards. Character faces and
  garments use the authored character atlases described in
  [the character art workflow](CHARACTERS.md#character-art-and-atlas).
- **Keep buildings simple for now.** Build only forms the current photo
  façade and material workflow already handles: straightforward footprints,
  roof silhouettes and repeatable bays. Do not add bespoke vestibules or
  complex compound forms in this pass. Revisit them when there is a proven
  texture workflow for all surfaces, not just the façade facing the road.
- **Verify multi-view textures from an angle.** Match side and top landmarks
  in model space before baking, including the roof corners and windshield
  and rear-window edges. Compare three-quarter views at both distance
  tiers; individually plausible flat views are not an acceptance test.

[Character sources and the script-only cooker](CHARACTERS.md) document the player and pedestrian cast.

## City geometry

See the [city guide](CITY_GUIDE.md), [facade workflow](FACADE_WORKFLOW.md)
and [photo sources](FACADES.md). The [vehicle asset pipeline](VEHICLES.md)
documents the sedan, paint variants and detail checks.

## Native city regression checkpoint (2026-12-24)

The industrial facade, villa, promenade and mission refinements are verified on
actual macOS Metal gameplay, not stand-in previews. The matched native route
profile uses the same cooked map and three repeats per implementation: 1,154
calls, 45 completed trips, 17,176.508 m travelled and identical digest
`ae4b55f552cfc93f`. Median run statistics improved from 2.0332 to 0.9086 ms
mean, 4.2041 to 2.0678 ms p95, 6.6764 to 4.3540 ms p99 and 13.1495 to
7.5728 ms maximum. The native regression, CPU/cooked-map audits, and unsigned
Harbor iPhone/Apple TV and Crosswind iPhone builds pass in
[run 51486048326](https://github.com/corepunch/flightsim/actions/runs/51486048326).
Only source and required compact runtime assets are tracked; optional review
captures have one-day retention and standard CI publishes no artifacts.

### Runtime resource packaging

The editable `maps/` plans, `guides/` and required authoring scripts remain
in the source tree; unused art study masters stay local. App resources include only districts declared in `maps/`,
with the cooker's runtime file list (including `terrain.plan`, `buildings.plan`,
`routes.json`, `layout.json`), authored `missions.json`, and optional
`shelter-posters.jpg` if present. Unknown local
map previews, scratch caches and deleted districts are not staged, even when
reusing an existing bundle. Runtime textures, geometry, animations, catalogs,
strings, and the engine's bundled `CREDITS.md` are not filtered by this map rule.

### Verified weather, city boundary and transit signage

The actual native matched weather review uses existing clear and independently
pinned CC0 overcast photographs, with exact clear/noon and a deterministic
coastal-haze cycle. The dry industrial perimeter adds 43 textured visual-only
warehouse silhouettes (602 triangles total, max 28 per loaded tile); the ocean
control and playable terrain/navigation/collision remain unchanged. Actual bus
service boards use eight shared sign triangles per coach across both LODs and
three genuine service names; all 20 real scheduled stop references resolve to
seven actual street names. Boarding was disabled in that signage-only build; see Scheduled passengers below.
Native matched views: weather [51490274634](https://github.com/corepunch/flightsim/actions/runs/51490274634),
industrial horizon [51489119587](https://github.com/corepunch/flightsim/actions/runs/51489119587),
and bus signs [51491063558](https://github.com/corepunch/flightsim/actions/runs/51491063558).

Combined native core and unsigned Harbor iPhone/Apple TV and Crosswind iPhone
builds passed without upload artifacts in [run 51493409427](https://github.com/corepunch/flightsim/actions/runs/51493409427).
The unchanged city produced 44 completed visits / 16.790 km dynamically and
45 / 17.176 km at fixed noon, with zero body overlaps, static blockages or
visible promotions. The historical larger-map regression was investigated separately before integrating
the following validated expansion.


### Expanded Port Fortune city checkpoint

The integrated 2 × 2 km map has 1,444 building volumes in 25 districts,
including 67 additional volumes, two new local residential extensions, 29
fitted carports, 150 measured working-yard storage props, 14 legal sidewalk
work goals, and distinct quiet-road paint, court greens, dry beach sports
and scrub, concrete yard hardstands, and far dry woodland. Actual standard
map output plus authored missions is 8,068,053 bytes uncompressed; generated
maps, screenshot reviews and unused art masters are not committed.

The expanded native pedestrian graph contains 50,080 nodes, 98,724 links,
1,642 typed places (including 14 public work goals), and two connected areas.
The original legacy draw changed when point indices shifted. The opt-in
`spatial-mm-v1` coordinate identity schema retains immutable graph IDs and
unchanged local scores under reindexing; the earlier and expanded actual maps
return identical matched spatial native 210-second movement/visit digests
(31/31 visits dynamically; 36/36 at fixed noon) in
[run 51494529349](https://github.com/corepunch/flightsim/actions/runs/51494529349).
The full integrated standard native simulations, including the independent
body-blocked retreat recovery, now give **47 visits / 17,938.6 m** dynamically
and **43 visits / 16,956.5 m** at fixed noon, with zero body overlaps, blocked
positions or visible activations. Real route and collision gates are retained.

The complete integrated CPU/actual Metal and unsigned Harbor iPhone/Apple TV
and Crosswind iPhone executable checks passed in
[run 51497868526](https://github.com/corepunch/flightsim/actions/runs/51497868526).
The optional authoring-only taxi pickup/drop-off has measured actual vehicle
and curb conditions; the stock campaign is unchanged. That build did not yet demonstrate real passenger bus journeys or natural private industrial arrivals. Sustained performance on physical iPhone/Apple TV hardware is a separate measurement.

### Secondary facades and nighttime storefronts

25 genuinely exposed street-facing return wall runs now use the existing
calibrated photo/window model (221 measured windows, 3,578 additional
close-detail triangles across 18 plans). True party walls and recessed
returns are retained, and the complete city recook differs only in the
building plan (111 bytes), not collision, streets, traffic or navigation.
Actual matched native evidence: [run 51496166928](https://github.com/corepunch/flightsim/actions/runs/51496166928).

Two measured, dark storefront marquee photo records gain bounded cream-glyph
night emission driven by the existing city clock; no new textures, extra
triangles, light objects or daytime changes. Real midnight comparison brightens
only the sign glyphs, fixed noon is pixel-identical. Three closer physical
yard captures verify existing new paint/concrete around actual cargo perimeter
assets while keeping the old freight maneuvering asphalt.
[Combined actual matched visual review](https://github.com/corepunch/flightsim/actions/runs/51498090992).

The expanded facade and night integration passed complete native core/Metal
and unsigned Apple targets in [run 51499547070](https://github.com/corepunch/flightsim/actions/runs/51499547070),
with the same 47 dynamic /43 noon visits and zero overlap/blocked/visible jumps.

### Industrial and residential detail; actual traffic turn recovery

Three measured industrial dispatch offices, with 26 append-only associated
fixtures and eight added pedestrian graph nodes / three actual typed work
goals, preserve the original factory corrections, murals, roads, parking and
all prior routes. Thirteen real villa parcels gain 61 fitted low photo-textured
shrubs (1,220 near / 488 far triangles total), without blocking any surveyed
entrances, driveway sweeps or pedestrian graph. The 1,447-volume city has
50,088 pedestrian nodes, 98,732 links and 1,645 typed places. Its actual map
plus authored missions is 8,082,556 bytes uncompressed.

The real stalled downtown coach approach was traced to an ordinary through-flow
turn with inadequate steering radius, not a bus scheduling workaround. One
explicit physical tangent fit replaces that short section: rounded minimum
radius 5.523m, nine original spawn slots retained, one downstream stop station
mapped to the original physical signal. All other flow, signal, PWN and map
records remain unchanged in a paired source cook. The independent physical
oracle verified 5,980 full-fleet fitted poses and 12,147 logged actual native
poses (body plus .12m) in the original 1,200-second natural queue witness:
no opposing overlap, road departure, static collision or mutual standstill;
both original cars exit and the two coaches resume genuine scheduled openings.
[Actual native queue evidence](https://github.com/corepunch/flightsim/actions/runs/51500969924).

The isolated office/planting/turn integration with prior shipped pedestrian
crossing policy passes all actual native core/Metal and unsigned Apple target
checks in [run 51505625559](https://github.com/corepunch/flightsim/actions/runs/51505625559).
Standard native crowd visits exactly retain 47 dynamic /43 fixed noon and
17,938.6 /16,956.5 metres, zero overlap/blocked/visible jumps.
A wider experimental zebra/whole-edge safety policy passed focused physical
tests but lowered actual standard visits to 34/34, so is **not included**.
Real industrial ambient arrival/curb/leaf retry issues remain separate, not
fabricated by the office work labels. The passenger pilot was off in that build.

### Elevated station access and atomic pedestrian destination state

The player can walk from either street stair to the same-side platform at
Market, Central and Depot. Real horizontal treads determine foot height;
railings and platform edges contain the player. Cars cannot select this
layer. Cold resume checks the exact tread or landing, not the street below.
Elevated trains do not take passengers. Scheduled **bus** passengers are described below.
See [elevated station access](MARKET_RAIL_ACCESS.md).

A failed street-path renewal now retains the existing actual typed destination
rather than relabeling it as Street before a new route exists. One production
assignment moves after successful path and focus proof; no movement policy,
route budget, retry or dwell changes. Controlled native failures preserve
identity/goal/addresses/gates/patrol/trips; a clear real primary route commits
and completes normally. The stable city's actual standard trips and distances
remain exactly 47 /43 and 17,938.6 /16,956.5m with zero overlap/blocked/visible
activations; only the actual typed label counts are corrected. Real natural
industrial arrivals remain a separate unresolved problem. The legal Old Town QA
observer replaces an invalid test relocation inside a solid, with no change to
shipping camera collision. Actual native population and both full camera booms
verified [run 51506261884](https://github.com/corepunch/flightsim/actions/runs/51506261884).

The full integrated actual core/Metal, CPU and unsigned Harbor iPhone/Apple TV
and Crosswind iPhone executables pass in
[run 51510580087](https://github.com/corepunch/flightsim/actions/runs/51510580087).
Experimental broad crossing/retreat/retry/appearance and passenger pilot code was
not included in that build. Actual native host profiling found an isolated cold vehicle
simulation hitch inside HCarPhysics.step, not proven persistent map memory
growth; physical mobile performance and exact inner cause remain under review.

Old Town's public grass now has two restrained groups of three low existing
photo-material shrubs; the real promenade, passing strips and entrances remain
clear. Same-source paired actual city packs preserve every old fixture, wire,
route, parking, terrain, collision and facade packet; only 150 world bytes and
885 layout bytes are added. Full native and Apple checks, matched capture
review and exact 47/43 trip replay passed in
[run 51512104249](https://github.com/corepunch/flightsim/actions/runs/51512104249).

### Scheduled passengers

A normal Harbor session now starts the original scheduled coaches with passenger service enabled. Coach boards show the authored line and call; public signs identify the lines that actually stop there. A resident walks to the public approach before reserving a free, physically certified waiting place. They must board the correct stationary coach through its real doorway during its normal dwell, keep their identity on board, and leave at their contracted signed stop. One transfer/vestibule is simulated at a time; this does not model a busload.

Ordinary station trips still use the next compatible stop. A worker can take a through ride to an existing workplace after both directions and first/last-mile routes pass the travel-cost check. Known addresses are not reassigned. The original work/home goal survives the ride and continues on foot. A streamed-out commuter does not receive a free arrival at the office.

[Stock native 60 Hz street witnesses](https://github.com/corepunch/flightsim/actions/runs/51618356383) measured a **162.00 m** one-stop trip and a **1,387.47 m** work trip through three intermediate stops. Both riders physically boarded, alighted at the signed destination, then walked again. The stationary origin viewpoint did not witness entering the workplace. The `[harbor-scheduled-service]` verification includes real-session passage, route signs, clear curb approaches, physical continuity and comparative CPU timings.


### Real shoreline waiting rooms

The authored terminal waiting recipe is fitted only inside its existing dry
yard. It uses the original native shelters, benches, vendor, dock furniture
and physical liner-pier deck; new raised walking surfaces and 2.4m promenades
must clear every original route, parking bay and obstacle. No ferry timetable,
bus stop, traffic spawn or new resident household is invented. A single
connected visit-only public tree appends real leisure/shop leaves; the PWN1
origin-prefix contract preserves every existing logical resident address,
saved home/work and canonical clothing. Each leaf has a real native facing
target and an independently supported path. Sheltered seating is fitted
against the native shelter's physical back panel, not its overhead canopy;
the ten existing bench attachments retain their original records.

Narrow signed curb mouths may have a useful wider ordinary approach on the
same actual sidewalk. The optional source-stamped dry approach rooms come
from the final packed WALK/ROAD surfaces and real vehicle, fixture, building
and transport footprints. They never add a graph edge, new crossing or queue
reservation. The unchanged local passing strip has first priority; only an
actual mutual ordinary body blockage can use the certified dry cover. If both
original route endpoints remain occupied, the existing lower-priority
resident may use a physically clear shoulder and then return along that
connector to its unchanged route, without changing its destination or gate.
The native world verifies every cooked room against actual ground and walking
collision, including the original and fitted parked bodies.

The optional [harbor-terminal-waiting] native review cooks the same authored
city with and without this single recipe in disposable worktrees, compares all
old roads, traffic, parked identities, public graph, private queue-pad
positions, wardrobe, fixtures, utility spans and physical terrain, checks each
new native footway/deck, then uses ordinary player input and observes existing
resident arrivals, dwell and departure. The paired views and genuine event
photographs are native game captures, not generated concept images.


### Residential and neighborhood parking

The public street sample, its stable mission slots, live commuter destinations,
bus/civic/service bays, and existing movement geometry remain original. An
optional fitted parking appendix adds cars only to already built residential
aprons and unusually long runs of verified vacant legal curb stalls. A fixed
spatial address, rather than a slot's ordinal, keys finish and acquired-car
identity. Some homes do not own a car; some cars are unavailable during an
offscreen weekday window. Additional shopping/office cars are mostly
available in the daytime. A streamed area's presence decision remains
unchanged until it is genuinely outside the existing 205m retention radius:
parking never becomes a fake visible departure/arrival. Actual public
commuters continue to use their original directed routes and real drivers.

Every added residential stall has an original driveway, complete physical
body and ground/ingress clearance, and a clear side-door foot approach.
Additional public stalls preserve many empty bays and reject actual bus,
private service, turning, junction, crossing, walking and loading envelopes.
The cooker writes counts/rejection reasons to layout rather than inventing
new parking imagery or changing the street graph. Native checks exercise
source validation, all fitted body poses, the original public identities
and the actual player interaction. Real hosted input drives from a fitted
private staging point onto the public road and immediately returns; actual
traffic remains live: independent ordinary inputs use the real predictive
per-step hazard gate, actual oriented body overlap, tracking and damage
limits. A separate `--forecast` review requires the complete or outbound
conservative projected road window from that same private staging point.
Its possible safe refusal on a busy road is reported independently, never
counted as a completed maneuver. Neither review changes a traffic route,
vehicle position, speed, signal or resident after the original ingress.
