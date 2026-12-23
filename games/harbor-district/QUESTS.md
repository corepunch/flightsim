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
| `arrive` | Player arrives inside a map zone | `zone: [x,z]` in metres; optional `radius`, `requireVehicle`, `stop`, `requirePassenger`, `dropOnComplete` |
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

## Script safety

Run only your own trusted scripts. The authoring process has a short timeout
and no game, file or network bindings. The game never executes the JavaScript;
only validated JSON enters the game. The authoring tool rejects malformed packs,
unknown objectives and references, zones inside buildings or outside the map,
and duplicate IDs. This prototype does not download,
distribute, or execute quest scripts on Apple TV.

### Optional boardwalk errand

[Salt Air](examples/salt-air.js) is an original optional contract for the
staged neighborhood/industrial/coastal map candidate. The first marker is
inside a real West Belt work-yard driveway/turning apron, then Ocean Drive,
then an existing reserved contact on the new seaside promenade. The actual
cooked navigation route and both sidewalk approaches have been checked;
the native quest playthrough is still required before shipping. Keep the
stock campaign unchanged.
