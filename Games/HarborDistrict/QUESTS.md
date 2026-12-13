# Write a Harbor District quest

Use JavaScript to generate quest data. A script can use functions, constants,
loops and arrays; its final expression must be an array of quest definitions.
This is an authoring tool, not a per-frame scripting engine. FlightSim reads
the generated data using exactly the same Swift mission state machine as the
stock campaign. Once the tool is built, editing your script and regenerating
the pack does not compile either the tool or the game.

From the FlightSim folder on a Mac with Xcode tools:

```sh
Games/HarborDistrict/Tools/cook-quests.sh \
  Games/HarborDistrict/Examples/clinic-photo.js /tmp/harbor-clinic-pack.json

build/HarborDistrict.app/Contents/MacOS/KestrelFrontier \
  +set cl_harborQuestPack /tmp/harbor-clinic-pack.json
```

The example is a five-step quest: board the Kuruma, drive to the clinic,
photograph Misty, drive to the club, and talk to Luigi. The local pack starts
before the stock missions so authors can test immediately. To reset to the
stock campaign, launch without the override. Restart the game to reload a
new export. The pack file is independent of the app bundle.

## Objective vocabulary

Each quest needs a unique `id`, a `title`, and its ordered `steps`. Every step
needs a `kind` and an `objective` to show the player.

| Kind | What advances it | Fields |
| --- | --- | --- |
| `drive` | Player enters a car | Optional `target` car ID; optional `boardOnComplete` passenger |
| `arrive` | Player arrives inside a map zone | `zone: [x,z]` in metres; optional `radius`, `requireVehicle`, `stop`, `requirePassenger`, `dropOnComplete` |
| `board` | Player stops near an NPC to pick them up | `target` NPC ID; optional `radius` |
| `talk` | Player interacts with the on-foot NPC | `target` NPC ID |
| `photo` | The shot contains the NPC in front of the camera, with no building occluding them | `target` NPC ID |

This district exposes NPCs `eight-ball`, `luigi`, `misty` and cars `kuruma`,
`sedan`. Use reusable objectives rather than trying to reach the camera,
scene graph, vehicle implementations or filesystem from the quest.

Run only your own trusted scripts. The authoring process has a short timeout
and no game, file or network bindings. The game never executes the JavaScript;
only validated JSON enters the game. The authoring tool rejects malformed packs,
unknown objectives and references, zones inside buildings or outside the map,
and IDs used by the stock campaign. This prototype does not download,
distribute, or execute quest scripts on Apple TV.
