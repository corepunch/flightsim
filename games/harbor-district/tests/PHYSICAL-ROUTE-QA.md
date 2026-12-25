# Dedicated Harbor device-performance fixture (QA branch only)

Do not merge this diagnostic branch into the game or submit it to a store.
Only the isolated `com.corepunch.harbor.perfcheck` bundle on a **physical**
Apple device and launch environment `HARBOR_DEVICE_DRIVE=1` activate the
fixture, with exact reviewed source and staged-map receipts. Its world uses the
same normal traffic, scheduled passengers, pedestrian, service response, physics, renderer and HUD
startup as ordinary play; only the dedicated fixture skips any checkpoint file.
Never alter the user's installed title or app container.

## Rehearse the exact final source before any device build

The isolated QA driver uses ordinary forward/brake/steer controls. Its additional
conservative oriented swept-body lookahead measures real directed actor route
poses and both physical body envelopes, not a shipping avoidance rule. It
never moves or retimes ordinary actors, bypasses contacts, or steers around a
named actor. `driverForecast` timing is elapsed callback overhead, not CPU
thread time or display presentation. The fixed four geographic checkpoints and
normal world startup/collision remain unchanged.

The route uses generated-city same-direction lanes from Union via the northern
expressway and Atlantic crossing to Ocean Drive and the port, with an actual
3.5m parallel port lane and physically steered merge over approximately 30m.
The anchored route fails closed if a subsequent traffic/city cook moves its
source points. Don't guess indices or scatter traffic: re-evaluate the exact
candidate roads, route gates and ordinary actor collision. The player follows
regular `HarborInput`, real physics, brakes for real traffic/crosswalk users,
finishes at all four ordered gates and stops below 0.5m/s without damage.

Use a new detached QA checkout of the final production candidate, cook normal
Harbor runtime via the ordinary city cooker. Use the same exact map contents
and source for noon and night. CI can run this on a hosted Mac Metal device,
which is **not** iPhone/tvOS performance evidence:

```sh
make -j4 -f games/harbor-district/tests/Checks.mk review=PhysicalDriveRoute build/HarborChecks/Reviews/PhysicalDriveRoute/review
for hour in 12 22; do
  HARBOR_FIXED_HOUR="$hour" HARBOR_FIXTURE_ONLY=1 build/HarborChecks/Reviews/PhysicalDriveRoute/review games/harbor-district/data/maps/smena || exit 1
done
```

Only after both native full-population routes pass, save the exact commit and
map receipt. Use the current cooker runtime allowlist, including optional
map-local runtime inputs actually present:

```sh
REV=$(git rev-parse HEAD)
MAP=$(python3 -B -c 'from pathlib import Path; import runpy; p=Path.cwd(); m=runpy.run_path("games/harbor-district/tests/sign_physical_check.py"); print(m["receipt"](p,p/"games/harbor-district/data/maps/smena"))')
```

## Isolated unsigned Apple device builds

Only with explicit hardware-use approval and fresh, non-active devices. Use
unsigned targets below; **never** `iphone`, `ipad`, `appletv`, `ios-install`
or the ordinary deploy script, which can sign/install/launch automatically.
No device work occurs while the other rendering/build jobs need the Mac.

```sh
GAME=harbor-district ./build.sh ios-device
GAME=harbor-district ./build.sh tvos-device
```

The exact bundle paths are:

- `build/iOS/iphoneos-arm64/HarborDistrict/HarborDistrict.app`
- `build/tvOS/appletvos-arm64/HarborDistrict/HarborDistrict.app`

The sign-only helper revalidates the detached clean source revision, exact
app location, product/platform, staged map, and current local development
profile covering that dedicated ID and selected hardware. Without `--sign-only`
it changes nothing. It never installs or launches or creates a profile. Example
for the authorized iPhone after a native rehearsal (keep actual identifiers
private and use the exact current paired device's provisioning UDID):

```sh
APP=build/iOS/iphoneos-arm64/HarborDistrict/HarborDistrict.app
python3 -B games/harbor-district/tests/sign_physical_check.py --revision "$REV" --map-receipt "$MAP" --platform iOS --app "$APP" --device-udid "$PHONE_UDID"
# Same command with --sign-only ONLY after authorization; tvOS uses its own
# recognized development profile, --platform tvOS and exact tvOS app path.
```

No existing explicit unrelated tvOS profile may be reused with a different app
identifier. If the unique ID lacks a tvOS development profile, stop; with later
authorization check for the matching existing App ID, register it only if absent,
then create a tvOS App Development profile with the existing Apple Development
certificate and the already registered target TV device. No store record, profile
revocation, replacement of another product or new certificate is needed.
Official instructions: https://developer.apple.com/help/account/identifiers/register-an-app-id
and https://developer.apple.com/help/account/provisioning-profiles/create-a-development-provisioning-profile .

## Physical sustained runs — only after explicit device-use approval

Device must be unlocked/awake, idle and available. Never bypass a passcode or
interrupt other apps or a person using the TV. Verify signed bundle is dedicated,
not installed as an existing title, and only then install that exact isolated
app. Verify installed identity and process PID. For each device, run noon12 and
night22 in separate fresh process launches, same build/map, after comparable
cool-down and with same ambient/battery/charging conditions logged; don't change
user system volume/display/charging preferences. Use CoreDevice launch
`--environment-variables` and `--start-stopped` to attach Instruments to the
exact dedicated PID **before** its route begins. Example syntax (not executed):

```sh
# install only on approved exact device: xcrun devicectl device install app --device "$DEVICE" "$APP"
# For each hour, launch only the dedicated identity. No terminate-existing of
# any other process. Obtain actual PID from the launch receipt.
xcrun devicectl device process launch --device "$DEVICE" --start-stopped --environment-variables '{"HARBOR_DEVICE_DRIVE":"1","HARBOR_FIXED_HOUR":"12"}' com.corepunch.harbor.perfcheck --json-output "$OUT/launch.json"
# Define a fresh local notification for this run; start its waiter before recording.
TRACE_READY_NOTIFICATION="com.corepunch.harbor.perfcheck.trace.$(uuidgen)"
# In a separate local terminal: notifyutil -1 "$TRACE_READY_NOTIFICATION"
# Start recording and wait for that actual notification.
xcrun xctrace record --device "$TRACE_DEVICE" --template 'Game Performance' --attach "$DEDICATED_PID" --time-limit 15m --notify-tracing-started "$TRACE_READY_NOTIFICATION" --output "$OUT/drive.trace"
# Separately, once recording ready: resume ONLY the verified dedicated PID.
# xcrun devicectl device process resume --device "$DEVICE" --pid "$DEDICATED_PID"
```

The installed Xcode CLI supports `--notify-tracing-started` and `process resume --pid`. Register a unique per-run local Darwin notification before starting the\nrecorder; require its actual notification and a still-running recorder before\nresuming the verified dedicated process. A failed or unobserved notification is\nnot a trace-ready proof. Exact resume/attach behavior must be confirmed on each\nlive device. If a target
cannot support this suspension/attach combination use the equivalent Xcode
Instruments **launch** of the isolated target with the same explicit environment,
not a different app or an incomplete startup trace. Stop the trace cleanly after
the fixture's final arrival signpost and retrieve only the dedicated
`Documents/harbor-*.jsonl` files from its `appDataContainer` domain. Do not copy
other app containers or personal device logs. Use the actual named file(s)
reported from this launch and verify:

```sh
python3 -B games/harbor-district/tests/physical_drive_report.py --revision "$REV" --map-receipt "$MAP" --pid "$DEDICATED_PID" "$OUT/harbor-12-<actual-UUID>.jsonl"
xcrun xctrace export --input "$OUT/drive.trace" --toc --output "$OUT/trace-toc.xml"
```

A complete report needs 120+s sustained observation, all four ordered gates,
3.2–3.89km continuous driven distance, no player damage, actual normal nearby
population, matching build/map/bundle, actual hardware family and the live
dedicated PID from the independent launch receipt (the game records its own PID
and start wall clock), all valid callback intervals, process footprint and Metal allocation counters. Verify
actual capture hour, battery/charging state, thermal, foreground/surface events.
TV has no battery. Pauses/wake failures/disconnect, route stalls or missing
physical metrics invalidate the run. Callback p50/p95 are explicitly not FPS.

## Instruments and actual display/render evidence

Xcode's Game Performance template includes Display, Metal Application, GPU,
Metal Resource Events, thermal state and Points of Interest. Export its actual
available table schemas via the TOC, not assumed placeholders. Installed Xcode
GPU package documents `displayed-surfaces-interval`, `display-surface-swap`,
`metal-command-buffer-frame-assignment`: correlate target process PID, actual
presenting Metal command buffer/surface/swap and display events; use consecutive
**actual new target-frame** presented times, not vsync repeats or compositor/UI
frames of other apps. Report frame count, p50/p95/max displayed interval and
hitches; no direct surface/target correlation = no displayed FPS claim.

Use Metal Resource Events' actual allocate/free/resource IDs, type, size and
ownership. Distinguish unique live texture bytes and mesh-related buffer bytes
only when resource labels/actual usage prove the category; buffers for unrelated
purposes aren't automatically geometry. Account for shared heaps/aliases without
double counting, and trace before first allocations or report incomplete
residency. Keep actual process footprint/currentAllocatedSize and selected
near/far cars, pedestrians and mounted terrain/detail cells labelled as game
samples, not visible GPU draw counts. Correlate >50ms callback/actual display
hitches with actual resource allocation/free and route/checkpoint signposts;
record traffic and pedestrian population at those times. Use Power Profiler if
supported in an additional controlled replay; charging state and thermal are
observed physical values, not an inferred energy estimate.

Actual draw counts come from Metal event data only if it exposes real draw
commands. Otherwise perform separate GPU trace capture-only passes on the same
exact device and build/map. Sign the isolated QA bundle with `--draw-capture-bundle`
(to enable `MetalCaptureEnabled` only on that variant). Launch dedicated process
with explicit `HARBOR_DEVICE_DRAW_CAPTURE` 0,1,2 or 3 for checkpoints downtown,
ring road, crossing or port. Capture all actual Metal device commands around
four callbacks from the selected moving route segment, then retrieve only its
actual `.gputrace` from the dedicated Documents. This is intentionally **not**
the sustained timing pass; the parser rejects capture-only logs. On a device
where GPU trace destination is unsupported, use approved Xcode native GPU
frame capture, or report draw-count evidence unavailable. No estimate from
SceneKit nodes/triangles/encoders. Inspect the captured commands in Xcode Metal
debugger (or installed `gpudebug`), count actual draw commands per complete
presented frame; differentiate draw/compute/blit. Do not use relayed/replayed
GPU timings as physical frame times. See Apple documentation:
https://developer.apple.com/documentation/xcode/capturing-a-metal-workload-programmatically
https://developer.apple.com/documentation/xcode/analyzing-your-metal-workload

Use day/night runs on both actual physical devices; don't close #127 until the
complete hardware evidence is present. If performance is inadequate, change
budgets only after capturing comparable real evidence and re-running normal
world correctness. No store submission or player-data change.
