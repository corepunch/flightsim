# The Second Edition

**Harbor District · Missions 4–8 · Design draft**

Nell lays two copies of the morning paper across the hood of your car. Same
date, same price. Her copy says **DOCK PAY VANISHES**. The one you can buy
on Market says **CLERK TAKES THE MONEY**. Underneath is the photograph you
took in *The Tip*.

The clerk is Kit, the witness you drove to Union in *The Last Train*. The
payroll sheets you delivered in *Stop the Press* prove someone drew wages
for workers who had left the docks. Whoever changed the story had access to
both the press and your picture. Kit wants their name cleared before the
morning shift sees it.

| # | Mission | What the player decides | What carries forward |
| --- | --- | --- | --- |
| 4 | [Street Price](#4-street-price) | Which seller to question first and how to identify the returns car | Its identity and a loading slip |
| 5 | [Wrong Door](#5-wrong-door) | How to approach the loading bays and which door to use | A vantage point and a meeting time |
| 6 | [In the Same Frame](#6-in-the-same-frame) | Where to stand and when to take a single incriminating picture | Proof of who bought the false story |
| 7 | [Your Name in Print](#7-your-name-in-print) | Where to take Kit and how much of their story goes public | Two possible front pages and starting locations |
| 8 | [Before the Whistle](#8-before-the-whistle) | Which neighborhoods get the correction before shift change | A public reckoning shaped by the route |

These are [mission briefs](MISSION_DESIGN.md#mission-brief). The live
[campaign](data/maps/smena/missions.json) still ends after mission 3.
Coordinates below are proposed marker centers in world metres, written
`[x, z]`. South increases Z. Street names come from the [district plan](maps/Smena.json).
Shop functions, dialogue and character names beyond Nell are proposed story details.

## 4. Street Price

*Nell — “We printed six copies for the office. Someone made sure we liked what we read.”*

Start at the newsroom on Market where the previous delivery ended. Give the
player a breather after the race. Both sellers saw the same collector from
different sides of the street. Either account alone fits several cars.

| Beat | HUD instruction | Success condition and change |
| --- | --- | --- |
| Start | Get out and talk to Nell. | Interact with Nell on foot. Show the two front pages and mark both sellers. |
| West seller | Ask who collected the unsold papers. | Talk to the west seller once. They saw a Cayo. Add the model and a small profile drawing to the clue card. |
| East seller | Ask where the driver parked. | Talk to the east seller once. They point to the north curb opposite the newsroom. Add a sketch of the row. |
| Search | Find the Cayo on the north curb. | After both interviews, enter the correct car. Clear the search area. A loading slip falls from the visor. Stay in the driver’s seat. |

**Staging.** Use Nell’s existing `walker-149`. Try `walker-148` to the west
and `walker-151` east of Arcade. The current parking plan puts a Cayo
(`parked-192`) at `[-60, -124.7]` between a Marlin and a Pico. Reserve the
car before the search. If the player moved it earlier, have the seller
point to its actual location and drop the curb clue.

**Recovery and test.** A wrong car gives a short hint and leaves both
interviews complete. Repeating one conversation never counts twice. After
two misses, offer the exact marker. Try both interview orders, including
one run with the Cayo already moved. Can a player who knows no car names
solve it from the drawing?

**Build.** Existing `talk` and targeted `drive` cover the actions. New work
includes two objectives in either order, a search area that hides the exact
target, and the clue card. A first prototype can fix the interview order.

## 5. Wrong Door

*Loading slip — “Union. Under Market station. Face the shutters. Returns right, fresh copies left.”*

The returns driver has gone for breakfast. Take the Cayo in their place.
The slip gives directions relative to the building, so a player arriving
from the east has to think about the same doors differently on approach.

| Beat | HUD instruction | Success condition and change |
| --- | --- | --- |
| Approach | Take the returns car to Market station on Union. | Reach `[-309, 3]` within 20 m in the Cayo. Replace the district marker with the loading slip. |
| Read the doors | Face the shutters. Find the returns bay. | Stop within 3 m of `[-314, 9]` in the Cayo. Facing south, this is the right-hand, western bay. A loader takes the bundles. |
| Listen | Get out and wait by the station stairs. | Exit and reach a clear spot on foot near `[-322, 10]` within 4 m. The loader hands back a receipt for the replacement front page, marked “Ward, cash on collection.” A car pulls up next door. |

**Complication.** At the eastern bay `[-303, 9]`, a loader waves the player
off. “Fresh copies here. You bringing those back?” Leave enough room to
reverse. The two shutters already exist at `[-314, 14]` and `[-303, 14]`.
Do not require the car to fit through them.

**Recovery and test.** Leaving the Cayo marks it for re-entry. If it becomes
unreachable, reset just the car and this job to Market. Approach from both
directions, try the wrong door first, then check both front doors for a
safe exit. Tune the waiting spot against the actual stair geometry.

**Build.** Use `arrive` for the stops and on-foot finish. Checking which car
reaches a zone, reacting to the wrong bay and resetting a stranded car need
new rules. A prior `drive` step alone cannot guarantee vehicle identity.

## 6. In the Same Frame

*Nell — “A picture of Ward proves he owns a coat. Get me Ward paying Pike.”*

Ward runs the docks. Pike runs the press. The player knows how to photograph
one person. Now the useful moment lasts only as long as both people are
visible together. Let the player move along the pavement or cross Union
for a wider angle.

| Beat | HUD instruction | Success condition and change |
| --- | --- | --- |
| Set up | Open the camera when you’re ready. | Enter photo mode near the station after the loader’s tip. Ward approaches the fresh-copy bay. Pike steps outside. |
| Watch | Get both men in frame. Wait for the envelope. | Stage the pair near `[-303, 11]`. On each pass, Ward holds out the envelope for a provisional four seconds. The bracket turns green only for a valid shot. |
| Expose | Photograph the handoff. | One shutter event must see both IDs during the exchange. Save the evidence flag, end the scene and clear the actors. Nell calls. Kit is back at the Union curb where you left them. |

**Recovery and test.** Give a specific reason for a miss, such as “Pike’s
out of frame” or “Too early.” Between passes, the pair step apart to count
the money, then try again. A missed shot never repeats the drive. Check a
shot with one face hidden, two separate portraits, an early shutter and a
valid shot from each side of the street. Keep both intended angles within
the camera’s 1.8–23 m range.

**Build.** The [camera check](cgame/HWorld.m) already returns visible actor
IDs. Add a staged pair, a handoff animation and a shared test for the HUD
and shutter. Two sequential `photo` steps would lose the point of the scene.

## 7. Your Name in Print

*Kit — “You took my picture once without asking. This time I get a say.”*

Return to the drop-off from mission 2. Kit kept the original signed ledger
when they gave Nell the copies.
They agree to either of two plans. Nell can put Kit’s testimony on the front
page, or the union can verify the figures and keep Kit’s name out of the
correction. Let the player hear the cost of each before driving.

| Beat | HUD instruction | Success condition and change |
| --- | --- | --- |
| Reunite | Meet Kit under the tracks on Union. | Talk to Kit on foot near `[77, -3]`. Kit explains both plans. Show both destinations with their consequences. |
| Pick up | Stop beside Kit in any car. | Board Kit within 7 m while stopped. Keep both destinations available. |
| On the record | Take Kit to Nell on Market. | Stop within 8 m of `[-59, -117]` with Kit aboard. After a safe drop, set `edition = signed`. Kit goes on record. Nell’s press crew prints the correction here. |
| Protect the source | Take Kit to the union print shop on Workshop. | Instead, stop within 8 m of `[-413, 207]` with Kit aboard. After a safe drop, set `edition = union`. The union signs the audit and prints the correction here. |

**The tradeoff.** The signed story names the person who caught Ward and gives
Kit public credit, along with public exposure. The union version protects
Kit from further attention but leaves the union to defend the figures.
The chosen print shop becomes the next starting line. Neither choice is
graded as a failure.

**Recovery and test.** Driving past a destination commits nothing. If the player
switches cars, point back to Kit’s car. A blocked exit keeps the decision
open. Test changing course at the last intersection, then verify only one
edition was printed and the other marker disappeared.

**Build.** Reuse `talk`, `board`, passenger checks and safe drop-off. Stage
the original witness, `walker-125`, back at the meeting place. Add two
alternative finish zones and one session flag. Both outcomes feed mission 8.

## 8. Before the Whistle

*Nell — “They bought the front page. Let’s see them buy every street corner.”*

The first deadline taught the player a route. This one asks them to plan
their own. The correction carries the photograph from mission 6 and the
signature chosen in mission 7. Show the actual front page as the bundles
come off the press.

| Beat | HUD instruction | Success condition and change |
| --- | --- | --- |
| Plan | Pick two drops. Leave when ready. | At the chosen print shop, preview all three stops. The clock stays off until the player confirms loading while stopped in a car within 8 m. |
| Deliver | Get the correction to two crowds before shift change. | Start one clock. Stop in the loaded car within 8 m of any unserved drop. Mark that crowd served, remove its marker and advance the counter once. |
| Decide | Two drops made. Finish now or go for all three. | Bank the win at two. Offer an immediate finish. A third distinct drop earns the full-city ending. Expiry after two also counts as a win. |

| Drop | Proposed curb | Why go there? |
| --- | --- | --- |
| Market station | `[-340, 4]` on Union | The same sellers who handed out the smear now give commuters the correction. Close to Workshop. |
| Hotel Row | `[78, -117]` on Market near Grand | Reach the morning hotel shift. Close to Nell’s newsroom. |
| Southport | `[180, 304]` on Dock | Put the evidence in the hands of Ward’s own workers outside the sheds. A longer southern leg from either press. |

**Payoff.** The signed headline reads **I KEPT THE BOOKS. HERE’S WHAT WARD
TOOK.** The union headline reads **DOCK UNION OPENS THE BOOKS**. Both clear
the clerk. The signed version carries Kit’s name. The union version replaces
your original portrait with the new photograph of Ward and Pike.

Show one consequence for each stop reached. At Market station the sellers
tear down the old front page. At Hotel Row the night staff slip corrections
under every guest’s door. At Southport the crew refuse to clock in until
Ward comes down to answer them. Serving all three adds the sound of the
shift whistle over an empty loading yard. End in free roam at the last stop.

**Recovery and test.** Below two at expiry, reset only the clock, bundles
and served stops. Preserve the edition and earlier jobs. Let the player
reload at the same press. Mark the loaded car if they exit. Check duplicate
stops, a missed turn, expiry after two and both endings from both presses.
Time all six possible orders from each start before choosing a deadline.
Aim for two drops with one navigation mistake and three with a clean run.

**Build.** A fixed `timeLimit` route currently requires every step in order.
This job needs a set of distinct stops, a minimum count, an optional finish
and a clock that can expire successfully. Reuse the two-seller tracking from
mission 4. Keep these rules in the [mission log](cgame/HMission.m).

## First playtest

Prototype the two neighboring bays and the camera angle first. They carry
the reveal and depend most on the physical street. Next, drive both finale
starts before recording dialogue about travel time. For each run, note
where the player looked, which cue they missed and what they thought would
happen next. If they needed the designer to explain a choice, revise the cue.
