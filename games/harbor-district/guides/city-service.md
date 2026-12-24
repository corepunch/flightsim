# Original city-service response

Smena opts in through `urbanDesign.serviceResponseBays`. Other maps continue as before unless they cook real pull-outs. Existing through-traffic Regents are designated per area at startup, before any incident. No responder or witness is spawned on demand.

* The cook selects existing vacant paved curb bays on ground roads. It tests original Regent hull, axle and turn sweep against the carriageway, static footprints, original destinations, parking, garages, crossings and bus stops. A branch rejoins the same directed through-flow and retains signal, priority and traffic yields. Nothing adds roads, moves parking or rewrites mission routes.
* A serious new barrier impact can become a report only when the player was actually powering the involved car, measured normal speed loss and new body damage agree, and an ordinary existing on-foot resident sees it at the same elevation. A parked nudge, coasting, repeated contact, chain collision, non-player event, another deck, or mission actor/vehicle is not an incident. Static geometry, closed gates and actual vehicle bodies occlude witnesses. This version does not claim that every type of collision is reportable.
* At most two existing nearby service cars may hold assignments. A qualifying report may lengthen a current en-route four-second visit to eight seconds; a car already parked cannot have its visit relabelled. Cars keep the actual traffic controller throughout. No suitable car/bay means defer, not teleport or dispatch from nowhere.
* Three HUD levels fade with game time when unobserved, with the original 0/quiet state hidden. City-service events and photo cameras are not checkpoint state. Full city maps/checkpoints keep the original mission and traffic identities.

## Verify

Cook the normal Smena recipe, then run `bash games/harbor-district/tools/review-service-response.sh games/harbor-district/data/maps/smena /tmp/harbor-service-review` on a Mac with Metal. The checker uses the original actor/parking/route database. Only the player's initial valid public-sidewalk station is chosen; from there admission, driving, witness and service vehicle all use normal native simulation.

The four paired runs isolate ordinary patrol, an unwitnessed heavy contact, coasting despite real body damage, and a witnessed player contact (a different moment in the same city's simulation). The last run uses the production HSession and its real HUD, takes three native photographs, and requires a physical return to the original lane. The fixture checks actual stationary ticks and continuously bounds each motion step, not just the event label. Do not copy generated map binaries, captures or temporary test bundles into Git.
