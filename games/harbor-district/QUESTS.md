# Write a Harbor District quest

Use JavaScript to generate quest data. A script can use functions, constants,
loops and arrays; its final expression must be an array of quest definitions.
This is an authoring tool, not a per-frame scripting engine. FlightSim reads
the generated data using the same [mission rules](cgame/HMission.m) as the
selected map. Once the tool is built, editing your script and regenerating
the pack does not compile either the tool or the game.

From the FlightSim folder on a Mac with Xcode tools:

```sh
games/harbor-district/tools/quests/cook-quests.sh \
  games/harbor-district/examples/market.js /tmp/harbor-market-pack.json

build/HarborDistrict.app/Contents/MacOS/KestrelFrontier \
  +set cl_harborQuestPack /tmp/harbor-market-pack.json
```

The Port Fortune example starts at the parked car on Market Street. Drive east,
photograph the marked pedestrian (`walker-150`), then return and show the
picture to `walker-125`. Restart without the override to return to free play.

## Objective vocabulary

Each quest needs a unique `id`, a `title`, and its ordered `steps`. Every step
needs a `kind` and an `objective`. Set `showPrompt: true` on a step that needs
an instruction in the upper-left HUD. It appears for four seconds when the
step starts, or until the player completes it. The minimap tracks the active
destination throughout the step.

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

Run only your own trusted scripts. The authoring process has a short timeout
and no game, file or network bindings. The game never executes the JavaScript;
only validated JSON enters the game. The authoring tool rejects malformed packs,
unknown objectives and references, zones inside buildings or outside the map,
and duplicate IDs. This prototype does not download,
distribute, or execute quest scripts on Apple TV.
