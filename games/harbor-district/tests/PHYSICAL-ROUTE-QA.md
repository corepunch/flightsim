# Dedicated Harbor device-performance fixture (QA branch only)

Do not merge this diagnostic branch into the game or submit it to a store. Launching the regular game does not enable the test. The on-device fixture requires **both** the dedicated bundle identifier `com.corepunch.harbor.perfcheck` and `HARBOR_DEVICE_DRIVE=1`; simulators and macOS are rejected as sources of device measurements.

The route uses the generated city's same-direction lanes, from Union via the northern expressway and Atlantic crossing to Ocean Drive and the port. The final movement chooses the actual right-hand port lane (3.5 m separation), joined by a 30 m smooth merge. It brakes for cars and pedestrians and begins slowing before the destination. Normal player input and the actual vehicle solver produce every post-spawn motion. No ambient actors are removed; the clear spawn, four ordered gates, continuity, timeout and progress guards reject incompatible runs.

## Rehearse on macOS, with an actual Metal device

Cook the normal Harbor city first. Use the same code and generated map for both hours:

```sh
make -j4 -f games/harbor-district/tests/Checks.mk review=PhysicalDriveRoute build/HarborChecks/Reviews/PhysicalDriveRoute/review
for hour in 12 22; do
  HARBOR_FIXED_HOUR="$hour" HARBOR_FIXTURE_ONLY=1 build/HarborChecks/Reviews/PhysicalDriveRoute/review games/harbor-district/data/maps/smena || exit 1
done
```

A passing rehearsal is a functional route check, **not iOS or tvOS FPS**. The clean canary must stop at the fourth destination without damage; stalling or silent teleporting is not a pass. Observe full-population arrival before installing anything.

## Physical measurement

Use a development-signed build of the exact rehearsed revision, stamp its full commit in Info.plist `HarborProfileBuild`, and verify game and bundle IDs before use. Do not overwrite any title, touch player saves or disturb an active/locked device. Set `HARBOR_FIXED_HOUR` to `12` and `22` for separate runs on available physical devices. Only copy the dedicated app's Documents/harbor-*.jsonl results. A complete log needs starting hardware ID, revision, continuous journey, all four gates, and final arrival. Observe genuine presented frames and resource statistics by attaching Instruments or Metal capture to this process; frame callbacks are not presented FPS, and total Metal allocations are not texture memory. Never publish personal device identifiers, signing credentials or app containers.
