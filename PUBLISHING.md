# Test builds and publishing

Builds use Make and the Apple SDK command-line tools on macOS. There are no
checked-in IDE projects or generation steps, and no build target uploads anything.

| Product | Command | Local test output |
| --- | --- | --- |
| FlightSim (Kestrel Frontier), macOS | `make macos` | `build/KestrelFrontier.app` |
| FlightSim, iOS simulator | `make ios-simulator` | `build/iOS/iphonesimulator-<arch>/KestrelFrontier.app` |
| FlightSim, iOS device | `make ios-device` | `build/iOS/iphoneos-arm64/KestrelFrontier.app` |
| Arcline, iOS simulator | `make racing-simulator` | `Games/Racing/build/ios/iphonesimulator-<arch>/Racing.app` |
| Arcline, iOS device | `make racing-ios` | `Games/Racing/build/ios/iphoneos-arm64/Racing.app` |

| App Store package | Command | Output |
| --- | --- | --- |
| FlightSim, iOS | `make archive-ios` | `build/Archives/KestrelFrontier-ios-<version>-<build>/KestrelFrontier.ipa` |
| FlightSim, macOS (Apple silicon) | `make archive-macos` | `build/Archives/KestrelFrontier-macos-<version>-<build>/KestrelFrontier.pkg` |
| Arcline, iOS | `make racing-archive` | `build/Archives/Racing-ios-<version>-<build>/Racing.ipa` |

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
submits or holds App Store Connect credentials. The macOS build uses
`com.corepunch.spacefight`. The app identity for the new Kestrel iOS listing is
`com.corepunch.spacefight.free`. The Arcline iOS identity is
`com.corepunch.arcline`.

## Kestrel Frontier iOS in-app purchases

The first five campaign missions and joining a friend's LAN game are free.
Create these non-consumables in App Store Connect and attach them to the
first version of the new free iOS app. The proposed German price is €0.99 each.

| Reference name | Product ID |
| --- | --- |
| Full Campaign | `com.corepunch.spacefight.free.campaign` |
| LAN Hosting | `com.corepunch.spacefight.free.lan-host` |

Register the new iOS App ID with Game Center and the
`iCloud.com.corepunch.spacefight.free` container for its saves. Configure the
new app’s Game Center components using the leaderboard and achievement IDs in
[Tools/APPSTORE.md](Tools/APPSTORE.md). Set `KESTREL_IOS_APP_ID` to the new
record’s numeric Apple ID for `make archive-ios` and Fastlane. The archive uses
it for in-game invite links. The first release is version 1.0.0, build 1. The
free listing has its own purchases and saves.

For sandbox review, complete mission 5 with a fresh account and try launching
mission 6. Confirm a guest can join without a purchase and a prospective host
can preview the lobby settings. Confirming setup should present the hosting
offer. Cancel it and check the same settings are still on screen and that no
server is advertised. After purchase, confirm setup to start hosting. Buy each
product separately and check the other restriction is still in place. Check
cancellation, pending approval, and restoring each purchase after reinstall.
The StoreKit 1 observer keeps non-consumable unlocks locally; users upgrading
from the former StoreKit 2 implementation may need to use Restore to populate
those unlocks. Check revocation and restoration in sandbox as well.

The Hangar sells solo equipment for credits earned through first campaign
clears. Check that fitted ships and upgrades take effect on the next solo
launch. LAN and Game Center use the arena loadout. The original iOS bundle
retains its consumable 5,000-credit pack integration
(`com.corepunch.spacefight.credits_5000`). In sandbox, interrupt a credit
purchase before delivery, relaunch, and confirm the wallet receives it once;
also check that a failed wallet save leaves the transaction queued for retry.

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
