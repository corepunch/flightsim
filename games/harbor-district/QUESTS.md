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

## Objective vocabulary

Each quest needs a unique `id`, a `title`, and its ordered `steps`. Every step
needs a `kind` and an `objective`. Set `showPrompt` to `true` for a four-second
hint or `"always"` to show the title and instruction until the step ends.
Omit it for a silent step. The minimap tracks the current destination.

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

## Script safety

Run only your own trusted scripts. The authoring process has a short timeout
and no game, file or network bindings. The game never executes the JavaScript;
only validated JSON enters the game. The authoring tool rejects malformed packs,
unknown objectives and references, zones inside buildings or outside the map,
and duplicate IDs. This prototype does not download,
distribute, or execute quest scripts on Apple TV.
