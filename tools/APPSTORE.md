# App Store submission

The shared iPhone/iPad and Mac listing is Kestrel Frontier, App Store ID `6831063163`, bundle
identifier `com.corepunch.spacefight`, development team `BM2R8F5YHC`. This setup
uses one app record and one download price for both platforms. [PUBLISHING.md](../PUBLISHING.md)
defines the separation from Make and CI. The Mac app signs with
`resources/KestrelFrontier-macOS.entitlements`, which adds App Sandbox and the
connections used by multiplayer to the iOS set.

## Game Center

The checked-in distribution entitlements include Game Center for both platforms. The universal
bundle ID has Game Center enabled in the developer account. The classic
**Pilot Score** leaderboard in App Store Connect uses
`com.corepunch.spacefight.pilot_score`, descending integer scores and Best Score.
The app displays and submits the local total from the best campaign mission
ratings and the best finished match on each LAN arena.

For the first release with Game Center, enable Game Center on the new app
version and include Pilot Score with that version in App Review. Use an
Apple-signed development or TestFlight build to verify sign-in, score
submission and the leaderboard on each platform.
[Apple's Game Center version setup](https://developer.apple.com/help/app-store-connect/configure-game-center/manage-an-app-version-for-game-center)
and [review instructions](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-game-center-components/).

The Pilot Score entry's context carries the campaign mission the pilot has
reached; mission select reads the friends-only entries to name the friends on
each mission.

Achievements are listed in `games/kestrel-frontier/campaign/campaign.json`
("achievements") and reported from the progress record, so progress made
offline or on another device is awarded at the next sign-in. Each one exists in
App Store Connect under the same ID (prefix `com.corepunch.spacefight.`).
The editable achievement versions have titles, unlock descriptions and artwork
in all 21 game locales. Each achievement uses the same text-free 1024×1024
PNG across locales. Each PNG is named for its achievement ID suffix.

Use `asc game-center achievements v2 localizations list --version-id VERSION_ID`
to find localization IDs. Upload with
`asc game-center achievements v2 images upload --localization-id LOC_ID --file PATH`
and check for `COMPLETE` with
`asc game-center achievements v2 images view --localization-id LOC_ID`.
The first Game Center components must be submitted with an app version that
supports them. For a later, separate submission, `asc review items add` takes
`--item-type gameCenterAchievementVersions` and the achievement **version** ID.
A live achievement cannot be deleted and its points cannot change, so the set
leaves 480 of the 1000 points free.

| ID | Earned by | Points | Hidden |
|---|---|---|---|
| `first_sortie` | Finishing a campaign mission | 10 | |
| `chapter_1` | Finishing missions 1–5 (Strange Orders) | 30 | |
| `chapter_2` | Finishing missions 6–10 (The People We Save) | 40 | yes |
| `chapter_3` | Finishing missions 11–15 (The Machine at Corvid) | 50 | yes |
| `campaign` | Finishing all 20 missions (The Quiet Engine) | 100 | |
| `perfect_1` | Three stars on a mission | 10 | |
| `perfect_5` | Three stars on 5 missions | 30 | |
| `perfect_10` | Three stars on 10 missions | 50 | |
| `perfect_20` | Three stars on every mission | 100 | |
| `first_kill` | A kill in a LAN match | 10 | |
| `match_ace` | Five kills in one LAN match | 40 | |
| `match_flawless` | Five kills and the win in one LAN match | 50 | |

Both targets use the private iCloud Documents container
`iCloud.com.corepunch.spacefight` for GameKit saves. Keep that container
assigned to the universal App ID and refresh provisioning profiles for builds
that use it. A signed cross-device check needs the same iCloud account, iCloud
Drive and Game Center sign-in on each device. Earn different results offline
on two devices, then reconnect and check that both results appear on both.
[Apple's GameKit saved-game setup](https://developer.apple.com/documentation/gamekit/saving-the-player-s-game-data-to-an-icloud-account)

## Player invitations

On iOS, the failed campaign debrief offers an invitation when a pilot has
spent their mission's torpedo loadout. Completing a share opens the briefing
with two extra torpedoes for one retry per mission. The LAN host lobby offers
an invitation with same-Wi-Fi joining instructions. The share sheet handles
recipients and delivery. App Store Connect attributes downloads to the
`kestrel_retry_invite` and `kestrel_lobby_invite` campaigns.

## App Store rating

The campaign asks for a rating with the App Store's own sheet
(`SKStoreReviewController`, `sources/app/StoreRating.m`) on iOS and macOS. A
custom look-alike is not allowed; the game only picks the moment. The system
shows the sheet at most three times a year per player, never in TestFlight,
and does not report whether it showed.

- Only a mission finished for the first time asks (`RatingDue` in
  `sources/story/Progress.m`): the fifth mission, the end of Strange Orders,
  for the first ask, then at least five missions and thirty days later, three
  asks in all.
- The sheet waits until the pilot has read the results and the debrief
  conversation and moved on; it rises a second after the next screen appears.
  Launching the next sortie first drops the ask unspent.
- The record is device-local (`SFRating…` defaults), so a new campaign or a
  cloud merge does not ask again.

The console command `rate` asks for the sheet directly; a development build
always shows it.

## Editing the listing

The App Store's Languages field comes from the app bundle. Both platform
plists and their native permission strings declare the same 21 locales as the
game catalogs. The name, subtitle and privacy URL are shared across platforms.
Localize descriptions, keywords, promotional text and support URLs for each
platform. The Mac copy covers keyboard, mouse and trackball controls.
See [Apple's storefront localization instructions](https://developer.apple.com/help/app-store-connect/manage-app-information/localize-app-information/).

## Screenshots and builds

Use supported device resolutions from [Apple's screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/).

Reproducible staged gameplay renders use the actual renderer, ships, HUD and
projectile trails. Their scene layouts and timing are in `tools/capture/`:

```sh
./tools/render-store-scenes.sh
```

See [capture/README.md](capture/README.md) for camera and scene adjustments.
Rendering is a manual art workflow, separate from the headless unit suite.

`make archive-ios` builds an IPA and `make archive-macos` builds the Mac
package (see [Building a release](#building-a-release)); the other Make targets
produce local test bundles only. Choose an unused build number before archiving.
Both Info.plists declare `ITSAppUsesNonExemptEncryption` false (the app makes no
encrypted connections; it only hashes asset files), so uploaded builds skip the
export compliance questions. Revisit it if the app ever adds encryption.

## Building a release

Set the version and build in `resources/Info-iOS.plist` and `resources/Info.plist`
(one build number for both platforms; `asc builds next-build-number --app 6831063163
--version X --platform IOS` gives the next free one) and commit them. Then:

```sh
make archive-ios      # build/Archives/KestrelFrontier-ios-<version>-<build>/KestrelFrontier.ipa
make archive-macos    # build/Archives/KestrelFrontier-macos-<version>-<build>/KestrelFrontier.pkg
```

`tools/archive.sh` builds the release app (the Mac app for Apple silicon only),
keeps its dSYMs beside the package, strips the binaries and signs with
`tools/sign-distribution.py`: the Apple Distribution identity in the keychain, the
installed App Store profile for the bundle ID (`PROFILE=path` chooses one), and the
checked-in entitlements plus the identifiers that profile grants. The IPA is checked
with `asc ipa-info --verify-signature`. The Mac package is signed with a Mac Installer
Distribution identity, which must be in the keychain (one Xcode signed with in the
cloud cannot be used here). Nothing is uploaded; send the packages with

```sh
asc builds upload --app 6831063163 --ipa build/Archives/…/KestrelFrontier.ipa --wait
asc builds upload --app 6831063163 --pkg build/Archives/…/KestrelFrontier.pkg \
    --platform MAC_OS --version X --build-number N --wait
asc builds upload --app 6831063163 --ipa build/Archives/…/KestrelFrontier.ipa \
    --platform TV_OS --wait
```

and attach and submit the builds as `~/Developer/PUBLISHING.md` describes.

Capture the Apple TV listing on the paired device using the production UI.
With a gamepad connected, `tools/capture/record-kestrel-appletv.sh DEVICE OUTPUT_DIRECTORY [GAME_LOCALE]`
stages native gameplay and briefing shots in a fresh directory.
Use a 1920 × 1080 preview and matching screenshots. Open the preview with a
capital-ship encounter, then show targeting and combat with the flight HUD. End on the
game title. Follow the preview with a wide gameplay overview and a combat
screenshot showing the flight HUD. Keep the shot order across locales. Verify the uploaded
Apple TV media, share the editable version and assets for approval, and wait
for explicit submission approval before sending the version to App Review.

## Submitting for review

Check the metadata, screenshots, privacy details and other required declarations.
Confirm the processed build number and release settings for each platform before
submitting as described in [PUBLISHING.md](../PUBLISHING.md).

For the November 6, 2026 submission, both platforms used version 1.0, build 40,
with automatic release after approval.
