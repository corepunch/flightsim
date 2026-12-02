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

Arcline iOS uses `com.corepunch.arcline.free` with its own icon, audio,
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
`com.corepunch.spacefight`. The app identity for the new Bastion Wing iOS listing is
`com.corepunch.bastionwing`. The Arcline iOS identity is
`com.corepunch.arcline.free`.

## Kestrel Frontier iOS in-app purchases

The first five campaign missions and joining a friend's LAN game are free.
App Store Connect has these products on the new free iOS app. The German base
price is €0.99 each. Attach the products to the first submission.

| Reference name | Type | Product ID |
| --- | --- | --- |
| Full Campaign | Non-consumable | `com.corepunch.spacefight.free.campaign` |
| LAN Hosting | Non-consumable | `com.corepunch.spacefight.free.lan_host` |
| 5,000 Credits | Consumable | `com.corepunch.spacefight.free.credits_5000` |

Register the new iOS App ID with Game Center and the
`iCloud.com.corepunch.bastionwing` container for its saves. The new
[iOS App Store Connect record](https://appstoreconnect.apple.com/apps/6842003946/distribution)
is **Bastion Wing: Space Combat**. Its Game Center leaderboard uses
`com.corepunch.bastionwing.pilot_score`. Set `KESTREL_IOS_APP_ID=6842003946`
for `make archive-ios` and Fastlane. The archive uses the Apple ID for in-game
invite links. The first release is version 1.0.0, build 1.

For sandbox review, complete mission 5 with a fresh account and try launching
mission 6. Confirm a guest can join without a purchase and a prospective host
can preview the lobby settings. Confirming setup should present the hosting
offer. Cancel it and check the same settings are still on screen and that no
server is advertised. After purchase, confirm setup to start hosting. Buy each
product separately and check the other restriction is still in place. Check
cancellation, pending approval, and restoring each purchase after reinstall.

The Hangar sells solo equipment for credits. First campaign clears award
credits even in the free chapter. Confirm that each successful credit pack
transaction increments the balance once after a restart and that the fitted
ship and upgrades take effect on the next solo launch. LAN and Game Center
continue to use the arena loadout.

## Arcline iOS in-app purchases

Register a separate iOS App ID for `com.corepunch.arcline.free` and create
an iOS-only App Store Connect record. Set the app price to free and attach
these products to its first submission.

| Reference name | Type | Product ID |
| --- | --- | --- |
| Full Campaign | Non-consumable | `com.corepunch.arcline.free.campaign` |
| LAN Hosting | Non-consumable | `com.corepunch.arcline.free.lan-host` |
| 5,000 Credits | Consumable | `com.corepunch.arcline.free.credits-5000` |

The first chapter contains six free races. New chapters open after the
previous race is won, subject to the campaign unlock and minimum vehicle
performance. All races have free entry and fixed finish prizes. Restore
purchases restores the campaign and hosting on the same Apple account.
Credit purchases and spending are recorded locally with the career save.
At review, check the chapter-two gate, the LAN host gate, and the credit
purchase from Shop. Cancel each purchase once before completing it,
verify that restoring the permanent purchases works, and confirm the credit
grant survives restart and cannot be granted again for the same transaction.

Stage the two new records before removing the old ones from sale. Kestrel's
original app record also contains the macOS edition, so retire its iOS
availability instead of removing the entire record if the Mac edition stays
for sale. Keep the new and original numeric app IDs in the release notes.
