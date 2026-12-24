# Designing missions for Harbor District

Start with a decision the player gets to make. **Which car should I bring?
Where can I get a clear shot? Can I take a shortcut and still stop in time?**
If the whole pitch is “follow the marker,” change one rule and try again.

Copy the [mission brief](#mission-brief) for each pitch. Once the beats work
on paper, use [QUESTS.md](QUESTS.md) for the JSON fields and authoring tools.
See [The Second Edition](SECOND_EDITION.md) for five linked briefs covering missions 4–8.

## What GTA III did and how to use it

The examples below describe what happens in the game. The design suggestions
are our interpretation of why those missions work.

### Teach a routine, then change one part

In [Luigi’s Girls](https://gtaguide.net/gta3/walkthrough/story-missions/luigis-girls/),
the player takes any car, stops beside Misty at the clinic and drives her back
to the club. The familiar destination makes the return leg easy to read.
In [Drive Misty for Me](https://gtaguide.net/gta3/walkthrough/story-missions/drive-misty-for-me/),
the player has to stop and sound the horn to call her out. This time the trip
ends at Joey’s garage, opening up work for a new contact.

**Try it in Port Fortune.** Bring the player back to a person they already
recognize, then change what they need from them. In [The Tip](data/maps/smena/missions.json)
the witness is a photo subject. In The Last Train the same person needs a ride.
The player already knows which side of Market to search. A horn summons or a
choice of employers would need new game logic.

### Let the player plan the route

[The Fuzz Ball](https://gtaguide.net/gta3/walkthrough/story-missions/the-fuzz-ball/)
gives the player five minutes to deliver at least four passengers to a party.
Extra passengers earn a bonus. A car with more seats saves trips, while a
slower vehicle can cost time on the road. One deadline makes both the route
and the choice of vehicle matter.

**Try it in Port Fortune.** Mark the pickup and destination. Add an intermediate
checkpoint only when visiting that place matters to the job. A player who knows
the alleys should get some benefit from that knowledge. Harbor supports an
open route between two stops today. Seat limits, optional fares and payouts
would each need implementation.

### Change what counts as winning

| GTA III example | Rule | What the player has to think about |
| --- | --- | --- |
| [Turismo](https://gtaguide.net/gta3/walkthrough/payphone-missions/turismo/) | Choose a car, line up, then beat the other drivers through a sequence of checkpoints. | How fast can I take this corner without losing the car? |
| [Bling-Bling Scramble](https://gtaguide.net/gta3/walkthrough/payphone-missions/bling-bling-scramble/) | The first driver to reach a marker claims it for themselves. The next marker appears for everyone. | If someone else will get there first, where should I position myself? |
| [Decoy](https://gtaguide.net/gta3/walkthrough/story-missions/decoy/) | Stay in the van and survive a three-minute pursuit. The timer reaching zero is a win. | Where can I keep moving and avoid getting boxed in? |

**Try it in Port Fortune.** Write the win condition before drawing the route.
Harbor can run a solo time trial. Racing opponents, contested checkpoints and
survival timers are separate features. A normal deadline fails at zero.
[Before the Whistle](SECOND_EDITION.md#8-before-the-whistle) banks a win once
the player serves two crowds.

### Make the turning point visible

In [Van Heist](https://gtaguide.net/gta3/walkthrough/story-missions/van-heist/),
a damage meter shows progress while the player pursues an armored van. When
the crew flees, the target becomes the getaway vehicle. The player suddenly
has a reason to protect the very thing they were damaging.

**Try it in Port Fortune.** Ask what the player can see or hear when the
objective changes. A passenger getting out, a marker moving from a person to
a street, or a countdown starting can carry the story. Give the next instruction
before the junction where the player needs to turn.

## From a script to a playable objective

GTA III stores game scripts in [main.scm](https://thegta.wiki/wiki/mainscm/).
[OpenRW’s script tracer](https://github.com/rwengine/openrw/wiki/Development#script-tracer)
shows which instruction a thread executes, its arguments and the result of
condition checks. [re3’s script system](https://github.com/hottabxp/re3/blob/master/src/control/Script.cpp)
tracks whether a mission is running, handles failure and manages cleanup.
These are public engine reconstructions. They give us a way to reason about
mission behavior without assuming how Rockstar wrote its design briefs.

For each beat, write **what the player sees, what the game checks, and what
changes on success**. Harbor evaluates one step at a time. Here is how that
works in [Stop the Press](data/maps/smena/missions.json).

| Beat | Player cue | Condition | Result |
| --- | --- | --- | --- |
| Pickup | Stop on Union for the evidence. | Driving and stopped within 7 m of the pickup. | Start 60 seconds and mark Central. |
| First turn | Head west to Central. | Drive within 13 m of the junction. | Point north toward Market. Keep the same deadline. |
| Second turn | Turn east on Market. | Drive within 13 m of the next junction. | Mark the newsroom and tell the driver to stop. |
| Delivery | Stop at the newsroom. | Within 8 m, driving and stopped before the deadline. | Clear the clock and marker. Return to free roam. |
| Timeout | Time’s up. Return to the start. | The clock reaches zero, even on the delivery tick. | Restore the pickup marker. Keep the car, position and earlier mission wins. |

**Design review.** This version teaches two turns. If the goal changes to
testing local knowledge, remove the two middle checks, drive several routes
and retune the clock. Keeping the same 60 seconds could erase the challenge.

## Mission brief

Copy this section into a pitch. Leave unknown values open until a playtest.

```md
### Working title

- Who wants what, and why now?
- What does the player already know from the previous mission?
- What choice will two players make differently?
- Where does the job start? What action commits the player?
- What changes halfway through? How will the player notice?
- What counts as a win? Where does it leave the player for the next job?

| Beat | HUD instruction | Person or place | Exact success condition | What changes |
| --- | --- | --- | --- | --- |
| Start | | | | |
| Complication | | | | |
| Finish | | | | |

- Which mistakes can the player recover from without restarting?
- What ends the attempt? What resets, what stays, and where is the retry?
- Which parts work with current objectives? Which need a new rule?
- Playtest notes and changes to try next
```

## Check the pitch against the game

- **People.** Walkers move. Check both ends of their patrol. Talk within
  3.2 m on foot. For a photo, leave a clear sightline and room to stand
  1.8–23 m away. Try approaching from the wrong side of the street.
- **Cars.** `drive` fires on entry. `board` picks up a nearby pedestrian
  while stopped. For a passenger delivery, require that rider and leave
  space to get out. Try switching cars halfway and returning to the first.
- **Stops.** Harbor treats speeds below 2 m/s in either direction as stopped.
  Drive through too fast, reverse into the zone, then try the opposite lane.
  Use the intended experience to decide whether to adjust the radius.
- **Time.** Timed routes use passenger-free arrivals and can begin with a confirmed load.
  Measure a first attempt, a clean run and a run with one missed turn.
  Decide which should pass. Test expiry at the finish and a successful retry.
- **Feedback.** Read the prompt while moving. Can you still find the target
  after a four-second hint fades? Use `"showPrompt": "always"` when the player
  needs to remember a condition. Confirm the final marker and timer disappear.

The [world](cgame/HWorld.m) handles interaction, boarding and camera visibility.
The [mission log](cgame/HMission.m) checks progress and time. Add a success
case and a near miss to [Playthrough.m](tests/Playthrough.m), then run
`games/harbor-district/tests/check.sh playthrough` from the repository root.
The headless check samples campaign checkpoints. Drive the actual streets
before settling on a time limit.
