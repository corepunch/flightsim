# Test builds and publishing

Builds use Make and the Apple SDK command-line tools on macOS. There are no
checked-in IDE projects or generation steps, and no build target uploads anything.

| Product | Command | Local test output |
| --- | --- | --- |
| FlightSim (Kestrel Frontier), macOS | `make macos` | `build/KestrelFrontier.app` |
| FlightSim, iOS simulator | `make ios-simulator` | `build/iOS/iphonesimulator-<arch>/KestrelFrontier.app` |
| FlightSim, iOS device | `make ios-device` | `build/iOS/iphoneos-arm64/KestrelFrontier.app` |
| Kestrel Frontier, Apple TV simulator | `make tvos-simulator` | `build/tvOS/appletvsimulator-<arch>/KestrelFrontier.app` |
| Kestrel Frontier, Apple TV device | `make tvos-device` | `build/tvOS/appletvos-arm64/KestrelFrontier.app` |
| Arcline, iOS simulator | `make racing-simulator` | `Games/Racing/build/ios/iphonesimulator-<arch>/Racing.app` |
| Arcline, iOS device | `make racing-ios` | `Games/Racing/build/ios/iphoneos-arm64/Racing.app` |
| Arcline, Apple TV simulator | `make racing-tvos-simulator` | `Games/Racing/build/tvos/appletvsimulator-<arch>/Racing.app` |
| Arcline, Apple TV device | `make racing-tvos` | `Games/Racing/build/tvos/appletvos-arm64/Racing.app` |

| App Store package | Command | Output |
| --- | --- | --- |
| FlightSim, iOS | `make archive-ios` | `build/Archives/KestrelFrontier-ios-<version>-<build>/KestrelFrontier.ipa` |
| FlightSim, macOS (Apple silicon) | `make archive-macos` | `build/Archives/KestrelFrontier-macos-<version>-<build>/KestrelFrontier.pkg` |
| Kestrel Frontier, Apple TV | `make archive-tvos` | `build/Archives/KestrelFrontier-tvos-<version>-<build>/KestrelFrontier.ipa` |
| Arcline, iOS | `make racing-archive` | `build/Archives/Racing-ios-<version>-<build>/Racing.ipa` |
| Arcline, Apple TV | `make racing-tvos-archive` | `build/Archives/Racing-tvos-<version>-<build>/Racing.ipa` |

The default `make all` compiles and links the native flight targets. GitHub CI
runs that target plus the headless unit suite on macOS. It does not sign,
archive, upload to TestFlight or the App Store, submit for review, or release.
It does not load any Apple account credentials.

## Local validation

Arcline iOS uses `com.corepunch.arcline` with its own icon, audio,
privacy manifest, and `_arcline._udp` service. It is not
packaged inside the flight app. The iOS device build uses arm64; simulator
builds default to the host architecture. Arcline's former Mac Catalyst ID
`com.racing.app.desktop` is reserved but no Catalyst bundle is built by Make.

Test LAN without signing or needing a device: `make racing-net-test`.
For physical devices, `make iphone` and `make ipad` install FlightSim;
`make racing-iphone` and `make racing-ipad` install Arcline. These are separate,
explicit local development operations and require a matching profile on the
Mac. The unsigned app targets alone do not install anything. See
[local device testing](Tools/IOS.md).

## Distribution

The archive targets follow the direct route in `~/Developer/PUBLISHING.md`
(section 4b). `Tools/archive.sh` builds the release app, keeps its dSYMs beside
the package, strips the binaries, and `Tools/sign-distribution.py` signs it with
the keychain's Apple Distribution identity, the installed App Store profile for
the bundle ID (`PROFILE=path` picks one) and the checked-in entitlements plus the
identifiers that profile grants. `Tools/stamp-bundle.py` gives every bundle the
SDK and toolchain keys Xcode writes. An IPA is checked with
`asc ipa-info --verify-signature`. The Mac package also needs a Mac Installer
Distribution identity in the keychain; an Xcode cloud-managed certificate has no
local private key and cannot sign it.

Uploading, attaching a build and submitting stay separate, explicit `asc` steps
([Tools/APPSTORE.md](Tools/APPSTORE.md)); no Make target or CI job uploads,
submits or holds App Store Connect credentials. Kestrel Frontier uses the
universal app record `6831063163` and bundle ID `com.corepunch.spacefight` on
iOS, macOS and tvOS. Arcline iOS uses `com.corepunch.arcline`.

## Kestrel Frontier on Apple TV

On a paired Apple TV, use `make appletv DEVICE='Apple TV name'` with a tvOS
development provisioning profile, then test with extended and D-pad gamepads. Move
with the D-pad or left stick, use the shoulder buttons to move between
controls, and press A to confirm. B goes back in menus. During flight the
shoulder buttons change throttle, the triggers boost and fire, and the Menu
button pauses. On a D-pad controller, steer with the pad, hold X to fire, press
A to launch the secondary weapon and Y to change target, and hold B to boost.
Hold both shoulders and use left or right to roll. On a controller without a
Menu or Options button, hold both shoulders and press B to pause. Choose the
D-pad layout in Options if a directional controller reports itself as extended.
The connection screen explains how to pair a controller. Losing
the controller pauses solo flight and leaves online matches running.

On hardware, check the connection screen and Siri Remote exit, then connect a
gamepad and navigate the title menu, flight settings, mission list, briefing,
flight, pause, Hangar, and multiplayer setup and lobby. Disconnect and reconnect
during flight. Relaunch and verify the campaign and Hangar wallet. Apple TV
saves both locally and players earn Hangar credits from missions. Check
multiplayer against a second device on the local network.
The TV interface uses a 600-point layout height so text and focus indicators
take up the same share of the picture at 720p, 1080p and 4K.

The tvOS archive uses the version and build from `Resources/Info-tvOS.plist`.
The TV asset catalog contains the layered icon and Top Shelf images. Regenerate
these images with `python3 Tools/Art/kestrel-tv-assets.py` and Pillow.
Use the [Apple TV listing](https://appstoreconnect.apple.com/apps/6831063163/distribution/tvos/version/inflight)
and the `TV_OS` platform for upload, build attachment, and localized metadata.
Disclose the gamepad requirement in each description.

## Kestrel Frontier iOS in-app purchases

The campaign and multiplayer are included in the free download. The iOS Hangar
offers an optional consumable 5,000-credit pack
(`com.corepunch.spacefight.credits_5000`). Players also earn credits through
first campaign clears. LAN and Game Center use the arena loadout.

In sandbox, purchase the pack and confirm the wallet receives 5,000 credits.
Interrupt a purchase before delivery, relaunch, and confirm the wallet receives
it once. A failed wallet save should leave the transaction queued for retry.
Check that fitted ships and upgrades take effect on the next solo launch.

## Arcline on Apple TV

Use the same app record `6837744944` and bundle ID `com.corepunch.arcline` on
`TV_OS`. The build number is in `Games/Racing/Resources/tvOS-build.txt`, independent
of the iPhone build. The native TV edition uses an extended gamepad for racing:
left stick to steer, right trigger for gas, left trigger for brake, A for
handbrake and Menu to pause. The Siri Remote can navigate menus. Check focus,
controller pairing and loss, confirm/back, finish and retry, and LAN compatibility
before submitting. Disclose the controller requirement on the TV listing.

Regenerate the TV icon and Top Shelf images with
`python3 Games/Racing/Tools/make-tv-assets.py`. Use the original Arcline media
recipes, with native 1920 × 1080 tvOS captures:

```sh
make racing-tvos-simulator
python3 Tools/Capture/render-racing-preview.py --profile AppleTV --apple-tv-simulator "$TV_SIM" --output build/ArclineTVStore
python3 Tools/Capture/render-racing-store.py --device AppleTV --apple-tv-simulator "$TV_SIM" --output build/ArclineTVStore
```

The `--tv-layout-draft-simulator` switch renders a 16:9 layout proof from
iOS. Use a separate output directory ending in `-draft`. Do not submit a
layout proof as a native Apple TV preview. Prefer recording gameplay from
the target version for the submitted preview.

## Arcline iOS in-app purchases

Use the original iOS record for [Arcline: Neon Racing](https://appstoreconnect.apple.com/apps/6837744944/distribution).
The campaign and LAN multiplayer are free. The only purchase is the
consumable 5,000-credit pack, `com.corepunch.arcline.credits_5000`,
with a German base price of €0.99.

All circuit races have free entry and open after the previous race is won.
Every circuit finish pays credits, with higher prizes for podium places and
a first-win bonus. The Ion Core upgrade extends boost from pads in solo races.
Credit purchases and spending are recorded locally with the career save. In sandbox, verify
that winning the sixth race opens the next chapter, an upgraded Ion Core makes
boost last longer, and each credit transaction grants credits once.
