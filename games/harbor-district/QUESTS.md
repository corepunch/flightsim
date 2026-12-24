# Write a Harbor District quest

Start with the [mission design guide and brief](MISSION_DESIGN.md) for GTA III
examples, player choices, pacing and playtest questions.

Edit [Port Fortune’s missions.json](data/maps/smena/missions.json) for the
bundled campaign. This file lives alongside the generated streets and survives
district rebuilds. The array runs in order. An empty array starts in free roam.
Run `games/harbor-district/tests/check.sh playthrough` to check the campaign.

## Try a separate pack

For reusable routes or variations, write JavaScript whose final expression
is a mission array. The tool evaluates the script once and sends the JSON
through the same [mission rules](cgame/HMission.m) as the bundled campaign.
The game plays the pack first, then continues with the map's missions.

From the FlightSim folder on a Mac with Xcode tools:

```sh
games/harbor-district/tools/quests/cook-quests.sh \
  games/harbor-district/examples/market.js /tmp/harbor-market-pack.json

build/HarborDistrict.app/Contents/MacOS/KestrelFrontier \
  +set cl_harborQuestPack /tmp/harbor-market-pack.json
```

The Port Fortune example starts at the parked car on Market Street. Drive east,
photograph the marked pedestrian (`walker-150`), then return and show the
picture to `walker-125`. Restart without the override to play just the campaign.

### A cross-city contract: The Ridge Relay

The optional [ridge-relay.js](examples/ridge-relay.js) pack uses Port Fortune's
actual northern expressway, covered ridge tunnel and Atlantic suspension
crossing. Collect a spare relay battery at the West Belt marker while stopped
in any car. It starts a 225-second countdown. Deliver by stopping at the
Ocean Drive marker. The highway is the natural shortcut, not a required
sequence of intermediate checkpoints; choose your own route. Missing the
deadline restores the pickup marker without moving the player or car.

```sh
games/harbor-district/tools/quests/cook-quests.sh \
  games/harbor-district/examples/ridge-relay.js /tmp/harbor-ridge-relay.json
build/HarborDistrict.app/Contents/MacOS/KestrelFrontier \
  +set cl_harborQuestPack /tmp/harbor-ridge-relay.json
```

During city development, the authoring command accepts an optional third
argument, the cooked map directory, to validate against that exact draft
including its campaign and actor IDs. The stock campaign is unchanged;
completing the contract returns to its first mission.

The native driving regression uses actual steering, gas, braking and terrain
contact, not teleportation between markers. On the full Port Fortune
transport map it drove 2.359 km from pickup to delivery in 160.3 simulation
seconds without damage (973 m under cover, 443 m elevated), leaving 64.7 s.
That is a controlled clean run rather than a live-traffic guarantee.
The test also checks the driving and stop requirements, exact deadline,
and successful retry in a different car.

```sh
make -f games/harbor-district/tests/Checks.mk review=TransportDrive \
  build/HarborChecks/Reviews/TransportDrive/review
build/HarborChecks/Reviews/TransportDrive/review --quest /tmp/harbor-ridge-relay.json 22
```

## Objective vocabulary

Each quest needs a unique `id`, a `title`, and its ordered `steps`. Every step
needs a `kind` and an `objective`. Set `showPrompt` to `true` for a four-second
hint or `"always"` to show the title and instruction until the step ends.
The minimap shows up to three destinations in authored order. The nearest
gets a world marker. A search or a choice between unmarked doors can hide it.
Searches, vehicle checks, encounters, options and timed jobs keep their prompts visible.

| Kind | What advances it | Fields |
| --- | --- | --- |
| `drive` | Player enters a car | Optional `target` car ID; optional `boardOnComplete` passenger |
| `arrive` | Player arrives inside a map zone | `zone: [x,z]` in metres; optional `radius`, `requireVehicle`, `stop`, `requirePassenger`, `dropOnComplete`, explicit `pickupAt` or `dropAt` |
| `board` | Player stops near an NPC to pick them up | `target` NPC ID; optional `radius` |
| `talk` | Player interacts with the on-foot NPC | `target` NPC ID |
| `photo` | The shot contains the NPC in front of the camera, with no building occluding them | `target` NPC ID |

Use the IDs in [HWorld population](cgame/HWorld.m). Each `walker-i` or
`parked-i` identifies an entry in the selected city's walks or parking list.
The authoring tool checks references against the starting population.

## Linked objectives

See [missions 4–8](data/maps/smena/missions.json) for working examples.

- A `talk` step can stage a contact at `place: [x,z]`. To interview two or
  three people in either order, replace `target` with `options` containing
  distinct `{target, text}` entries. The HUD shows the latest clue.
- A targeted `drive` with `search: [x,z]` hides the marker until two wrong
  entries or the car moves away. Use `moved` for the updated clue.
  On `arrive`, `requireCar` checks the actual driver’s car. `wrongZone` marks
  a decoy loading bay and `rejoin` supplies the reminder after a car swap.
- An `exchange` at a `zone` stages Ward and Pike. The camera starts an
  eight-second loop. The envelope is visible from second two to six.
  The bracket and shutter check the same two subjects, timing and angle.
- An `arrive` step can replace `zone` with two or three distinct
  `{zone, text}` options. The first valid stop selects the press and headline.
  A passenger drop commits the choice only when there's room to get out.

## Timed routes

Set `timeLimit` in seconds on the mission. The first checkpoint starts the
clock. Every later checkpoint shares that deadline. The HUD keeps the
instruction visible and counts down in simulation time. Missing the deadline
returns the marker to the first checkpoint and keeps earlier missions complete.
The player and car stay where they are. Finishing the last step stops the clock.

```json
[
  {
    "id": "union-dash",
    "title": "Union Dash",
    "timeLimit": 30,
    "steps": [
      { "kind": "arrive", "zone": [36, -3], "requireVehicle": true, "stop": true,
        "objective": "Stop on Union to start." },
      { "kind": "arrive", "zone": [-117, -3], "requireVehicle": true, "radius": 10,
        "objective": "Drive west to Central." }
    ]
  }
]
```

Use at least two `arrive` steps and a positive time limit. Keep passenger
transfers and requirements in a separate mission so retries are independent
of who is in the car.

For a delivery, end the preceding mission with a press choice. Use two
steps in the timed mission. A `load` step with a `radius` starts the clock
on confirmation at that press and remembers the vehicle. Follow it with
an `arrive` step with `{zone, name, text}` options, a `minimum` below the
number of stops, a `bonus` prompt and an `ending` for a complete sweep.
At the minimum, the player can finish immediately or let the clock expire
for a win. Earlier expiry clears the load and visits but preserves the press.

## Physical road layers

Default `arrive` objectives (and `layer: "ground"`) use real local ground,
not just the X/Z radius. A hillside arrival works anywhere inside the radius
on that same physical ground, even if the height changes. A car in a tunnel
beneath the marker does not count. A marker cannot be authored in water or on
the hidden survey bed of an open road cut.

For an intentional road deck, viaduct, pier or tunnel arrival, specify its
absolute world elevation in metres. The native authoring validator resolves
a real cooked deck within **0.5 m** of that elevation (or the requested
`heightTolerance` if smaller) and rejects a different nearby floor. The
resolved elevation is shared by the world ring, map/GPS and objective rules.
During the arrival, the player's current floor must be within `heightTolerance`
of the resolved marker center **and** on the actual deck at the player's
position. The default tolerance is 1.25 m, bounded to 0.25–2.25 m so sloped
approaches can be supported without accidentally accepting another level.

The [tunnel-checkpoint.js](examples/tunnel-checkpoint.js) example uses a real
Port Fortune crossing: Summit is 34.10 m above datum at `(-120,-968)`, while
North Ridge's covered tunnel road there is 15.02 m. Drive through the lower
road; no stop is needed.

```js
{ kind: "arrive", objective: "Pass through the North Ridge tunnel.",
  zone: [-120, -968], radius: 7, requireVehicle: true,
  layer: "deck", elevation: 15.02, heightTolerance: 1.25 }
```

The same fields go inside each `arrive` option if a mission offers multiple
stops. Put them on the option, not the parent step. A subsequent `load`
inherits the chosen press's physical layer. Passenger boarding/dropping and
staged `talk`/`exchange` actors remain ground-only; deck arrivals may carry an
already boarded passenger. The game won't let you talk to or pick up a ground
person from a different road layer. Explicit deck staging of on-foot actors
is rejected until their movement supports that layer.

## Mission-boundary checkpoints

Finishing a mission saves the next mission's first step (or completed free
roam), not every mid-step event. The checkpoint preserves the authored cursor,
selected press/delivery outcome, simulation time, player and relevant vehicle
poses, damage and named mission passengers/contacts. It does not serialize
ambient traffic, transient animation or a timer already underway; a resumed
timed mission gets its full original attempt. Photo evidence previews remain
session-local and are never required for resuming the story.

Each exact combined quest pack + stock campaign has its own checkpoint identity.
A custom survey is scoped independently. Changing authored missions or invalidating
a saved physical floor does not load an unrelated save. Corrupt/incompatible saves
remain untouched, and autosaving is disabled until an explicit restart. On the
city map, **Restart story** then **Erase story save?** (or R/Y twice) clears only
that campaign's checkpoint; the current session remains playable but does not
write a new checkpoint before the next launch. Saves are local, not cloud sync.

## Script safety

Run only your own trusted scripts. The authoring process has a short timeout
and no game, file or network bindings. The game never executes the JavaScript;
only validated JSON enters the game. The authoring tool rejects malformed packs,
unknown objectives and references, zones inside buildings or outside the map,
and duplicate IDs. This prototype does not download,
distribute, or execute quest scripts on Apple TV.

### Optional boardwalk errand

[Salt Air](examples/salt-air.js) is an original optional cross-city errand.
Stop inside the West Belt freight-yard gate, then use a genuine curb bay at
Garden East near Ocean Drive (not the Ocean Drive through lane). The bay is
an ordinary public curb stall generated by the map's parking rule, with
a fitted forward entry and exit for a compact car. It is neither statically
occupied nor an authored commuter destination; the parked compact body
also clears the actual scheduled traffic trajectories. Use a small car.
There is deliberately no timer. Walk over the marked Ocean Drive crossing and along the
promenade to the existing reserved contact. Keep the stock campaign unchanged.

The actual packed pedestrian route is approximately 256 m with one marked
crossing. The existing road guidance is not a steering path; its West Belt
yard access gap (28 m) does not show the private driveway. The local
acceptance fixture instead enters the yard from a real legal southbound
lane via a 4.5 m radius right turn. The actual cooked curb slot has no
nearby static occupant or local trip destination and its parked compact
body clears every nearby scheduled vehicle route.

On a Mac with Metal available, run the focused acceptance review:

```sh
make terrain-assets GAME=harbor-district
bash games/harbor-district/tests/check-salt-air.sh
```

It cooks the exact JavaScript pack, regenerates local driving and walking
fixtures from the installed map, validates the real mission and navigation
layers, checks the full mission rule sequence on a copy, and exercises two
**separate** real player movement fixtures: the 60 m legal lane/driveway
approach of the first step, and the final fitted parking leg followed by car exit and
the real footway/contact interaction in a fresh two-step suffix mission.
No movement or mission state is assigned between ticks. Traffic is
deliberately isolated, so this is not proof of yielding to moving road users
or of an uninterrupted drive through the public road network. A separate
static yard turnaround fit exists, but this test stops at the actual first
marker rather than pretending it has driven onward across the map. The native run and that
full end-to-end playthrough remain required before shipping.

## Optional neighborhood ride

[Late Shift Ride](examples/late-shift-ride.js) is a standalone original example
pack, loaded before the stock campaign only when selected by the player. It
uses the real parked starter Bahia (not a branded taxi), a reserved pedestrian,
and two unassigned public curb spaces. There is no timer, artificial passenger
spawn in the vehicle, hijack requirement or new dispatch subsystem.

For a physical, stopped curb handoff, write an ordinary `arrive` step with
`requireCar` (the actual known car ID), `requireVehicle: true`, `stop: true`,
and one of the following opt-in ground-only points:

- `pickupAt: [x,z]`, alongside `boardOnComplete` for the known passenger.
  The actual on-foot rider must be within 1.5 m of the authored foot point,
  within 5.5 m of the car, on the same physical floor, and the car must be
  stopped in its required arrival radius (the existing speed < 2 m/s rule).
- `dropAt: [x,z]`, alongside matching `requirePassenger` and
  `dropOnComplete`. The real rider must be in the actual car. The explicitly
  marked foot point must be on that floor, within 5.5 m of the car, and clear
  of static collision, vehicle bodies and pedestrians at the moment of exit.
  The objective waits if the point is blocked, rather than completing with
  the passenger still inside or placing the passenger through an obstacle.

Both authored foot points must be playable ground and 1.5–5.5 m from the
associated curb marker. These explicit fields are not supported with
multiple-choice arrival zones or deck targets. Existing `drive` boarding
and local offset drops remain unchanged.

On the current Smena map, the first move is 6.77 m along the Market curb;
the ride uses connected eastbound Market, southbound Arcade and eastbound
Garden lanes (212.3 m). Both passenger foot points are actual packed PWN1
nodes, approximately 3.3 m from their bay centers. Neither spot overlaps
another parked vehicle or a scheduled local-trip destination. The source
and cooked-drive fixture fits a Bahia body (plus 10 cm each side) with a
minimum 0.747 m gap to packed static solids; independently sampled scheduled
vehicle envelopes clear the parked bay envelopes by at least 0.60 m.
Two local, unsignalized intersections are used.

Run `games/harbor-district/tests/check-ride.sh [cooked-map-directory]` after
preparing terrain assets and the pinned city-tool Python environment. It
cooks the actual JS example, regenerates the source-and-cooked route fixture
in a temporary directory, builds the native review, and runs an actual
walk, interaction, door approach and entry, continuous two-leg drive,
blocked sidewalk drop, normal blocker walk-away, and cold checkpoint
restore. Negative native fixtures test distant passenger and wrong car;
pure rules test wrong floor, moving/on-foot and missing rider. The native
fixture isolates ambient traffic while keeping actual parked cars and reserved
stock actors, so it is not a live traffic playtest. Generated fixture JSON and
binaries are not repository assets.
