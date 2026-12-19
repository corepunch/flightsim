# App Store submission with Fastlane

The shared iPhone/iPad and Mac listing is Kestrel Frontier, App Store ID `6831063163`, bundle
identifier `com.corepunch.spacefight`, development team `BM2R8F5YHC`. This setup
uses one app record and one download price for both platforms. The local Fastlane lanes below target iOS
and run only on explicit operator invocation. [PUBLISHING.md](../PUBLISHING.md)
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

Achievements are listed in `games/kestrel-frontier/Campaign/campaign.json`
("achievements") and reported from the progress record, so progress made
offline or on another device is awarded at the next sign-in. Each one exists in
App Store Connect under the same ID (prefix `com.corepunch.spacefight.`).
The editable achievement versions have titles, unlock descriptions and artwork
in all 21 game locales. The source text is in
[`fastlane/game-center/achievement-localizations.json`](../fastlane/game-center/achievement-localizations.json).
The same text-free 1024×1024 PNG is used for each locale of an achievement.
The PNGs, source atlas and ImageGen prompt are in
[`fastlane/artwork/achievements/`](../fastlane/artwork/achievements/).
Each PNG is named for its achievement ID suffix.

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

## Fastlane

Fastlane and its dependencies are pinned by `Gemfile` and `Gemfile.lock`.
`tools/fastlane.sh` selects Homebrew's Ruby and reuses Homebrew's installed gems,
so it does not change Apple's system Ruby or install a second copy of Fastlane.
Commands below run from the repository root.

## Installation

On this Mac, Fastlane is already installed. On another Mac:

```sh
HOMEBREW_NO_AUTO_UPDATE=1 brew install fastlane
./tools/fastlane.sh lanes
```

If a later Homebrew update no longer provides the locked gems, use a modern Ruby
and Bundler to install the versions in the lockfile, then run `bundle exec fastlane`
instead. To intentionally update the pinned version, change `Gemfile` and run
`bundle update fastlane` using that Ruby. Commit the updated lockfile with it.

## Account access

Fastlane and the `asc` CLI use the active team key named **Default API Key**.
The `asc` profile **corepunch** keeps it in macOS Keychain. Fastlane's local
configuration is `fastlane/private/api_key.json`, with a private-key copy
alongside it; both are excluded from Git. Apple team keys apply across the
team's apps. Keep a secure backup: Apple allows each private key to be
downloaded once. The previous Fastlane configuration is preserved privately.

On a new machine, copy `fastlane/api_key.example.json` to
`fastlane/private/api_key.json`, fill in the key ID and issuer ID, and put the
downloaded `.p8` file in that directory. A relative `key_filepath` is resolved
against `fastlane/private/`. Restrict the directory to your user:

```sh
chmod 700 fastlane/private
chmod 600 fastlane/private/*.json fastlane/private/*.p8
./tools/fastlane.sh ios status
```

The key uses Apple's documented API; these commands do not require an Apple ID
password or repeated browser login. Revoke a lost key in App Store Connect's
Users and Access → Integrations → App Store Connect API.

## Editing the listing

```sh
./tools/fastlane.sh ios check
./tools/fastlane.sh ios status
./tools/fastlane.sh ios pull
```

`check` works offline and reports missing listing fields. `check strict:true`
exits with an error when fields are missing. This checks local text lengths and
URL syntax, not complete Apple submission readiness or whether URLs are live.
`status` reads the editable version and recent builds from Apple.

`pull` downloads the editable version's saved metadata. It **overwrites local
listing text**, so preserve local edits before running it again. Public text
goes in `fastlane/metadata/`; private review contact information goes in
`fastlane/private/review_information.json`. The complete raw download remains
in `fastlane/private/import/`. No Apple data is changed.

Edit these files in any text editor:

| File | Contents |
|---|---|
| `fastlane/version.txt` | Version to edit and submit; must match the editable Apple version |
| `fastlane/metadata/en-US/name.txt` | Store name |
| `fastlane/metadata/en-US/subtitle.txt` | Subtitle |
| `fastlane/metadata/en-US/description.txt` | Description |
| `fastlane/metadata/en-US/keywords.txt` | Comma-separated keywords |
| `fastlane/metadata/en-US/promotional_text.txt` | Promotional text |
| `fastlane/metadata/en-US/support_url.txt` | Published support page URL |
| `fastlane/metadata/en-US/privacy_url.txt` | Published privacy policy URL |
| `fastlane/metadata/en-US/release_notes.txt` | What's New for updates |
| `fastlane/metadata/copyright.txt` | Copyright holder and year |
| `fastlane/private/review_information.json` | Review contact, notes and optional demo credentials |

Fastlane also downloads category files. Additional locales use sibling folders
such as `fastlane/metadata/de-DE/`. The local checker covers English (U.S.);
Apple validates all uploaded locales.

The App Store's Languages field comes from the app bundle. Both platform
plists and their native permission strings declare the same 21 locales as the
game catalogs. The separate storefront translations are in
[`fastlane/storefront/`](../fastlane/storefront/), with 21 locales in each of
`app-info`, `ios`, and `macos`. The first folder contains the shared app
name, subtitle, and privacy URL. The platform folders contain the descriptions,
keywords, promotional text, and support URL. The Mac copy covers its keyboard,
mouse, and trackball controls.
[Apple's storefront localization instructions](https://developer.apple.com/help/app-store-connect/manage-app-information/localize-app-information/).

When the next versions are editable, set their version numbers below and stage
the files in the directory layout expected by `asc`. The shared app information
only needs to be uploaded with the first platform.

```sh
ios_version=NEXT_IOS_VERSION
macos_version=NEXT_MACOS_VERSION
stage=$(mktemp -d)
mkdir -p "$stage/ios/version/$ios_version" "$stage/macos/version/$macos_version"
cp -R fastlane/storefront/app-info "$stage/ios/"
cp fastlane/storefront/ios/*.json "$stage/ios/version/$ios_version/"
cp fastlane/storefront/macos/*.json "$stage/macos/version/$macos_version/"

asc --profile corepunch metadata push --app 6831063163 --platform IOS \
  --version "$ios_version" --dir "$stage/ios" --if-exists update --dry-run
asc --profile corepunch metadata push --app 6831063163 --platform MAC_OS \
  --version "$macos_version" --dir "$stage/macos" --if-exists update --dry-run
```

The example uploads shared app information with iOS. If macOS goes first,
copy `app-info` into the Mac staging directory instead. Check that each plan
targets the intended editable version, then rerun without `--dry-run` to upload.
Add localized What's New text once the release contents are final. These files
contain listing text only. Upload any localized screenshots or previews separately.

To upload the existing Fastlane metadata instead:

```sh
./tools/fastlane.sh ios prepare
```

This edits the existing version's metadata and review information. It does not
upload a binary, upload screenshots or submit for review. Fastlane displays an
HTML preview for verification. The local check requires support and privacy
URLs before this command proceeds; publish the pages first.

## Screenshots and builds

Put final App Store screenshots in `fastlane/screenshots/en-US/`, then run:

```sh
./tools/fastlane.sh ios screenshots
./tools/fastlane.sh ios upload ipa:/absolute/path/KestrelFrontier.ipa
```

The screenshots command uploads images only and does not clear the existing
screenshots first. Repeated uploads can add duplicates. Use actual supported
device resolutions from [Apple's screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/).
The screenshots themselves are excluded from Git.

Reproducible staged gameplay renders use the actual renderer, ships, HUD and
projectile trails. Their scene layouts and timing are in `tools/capture/`:

```sh
./tools/render-store-scenes.sh
```

See [capture/README.md](capture/README.md) for camera and scene adjustments.
Rendering is a manual art workflow, separate from the headless unit suite.

The submitted Mac screenshots are in `fastlane/screenshots-macos/en-US/`.
Mac description and keywords, including trackball support, are in
`fastlane/metadata-macos/en-US/`; the iOS lanes do not upload that directory.
The Header and Search Results assets uploaded through App Store Connect are in
`fastlane/artwork/`. That directory also preserves the generated banner master
and its exact ImageGen prompt. The search image is cropped from real gameplay.

The upload command takes an already signed App Store IPA, checks its bundle ID
and marketing version, and sends it to TestFlight without inviting external
testers. `make archive-ios` builds that IPA and `make archive-macos` the Mac
package (see [Building a release](#building-a-release)); the other Make targets
produce local test bundles only. Align the source plists with the store version
in `fastlane/version.txt` and choose an unused build number before archiving.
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

After the metadata, screenshots, required declarations and build are ready:

```sh
./tools/fastlane.sh ios submit build:39
```

Replace `39` with the exact processed build you intend to submit. The command
checks the editable version, selects that build and submits it for review.
It does not re-upload the local listing or screenshots. Release after approval
is manual (`automatic_release: false`). Merely installing or running `check`,
`status` or `pull` never submits the app.

For the November 6, 2026 submission, both platforms use version 1.0, build 40,
and App Store Connect is set to release each version automatically after approval.
Those submissions used Fastlane directly with automatic release enabled; the
lane's default above remains manual for future submissions.

## Other submission forms

The public API does not cover every form. Privacy nutrition labels use a
separate Fastlane action with Apple ID login and potentially 2FA. To answer its
questionnaire and save answers locally without uploading them:

```sh
./tools/fastlane.sh run upload_app_privacy_details_to_app_store \
  username:YOUR_APPLE_ID app_identifier:com.corepunch.spacefight \
  output_json_path:app_privacy_details.json skip_upload:true
```

After checking the generated answers, upload them explicitly:

```sh
./tools/fastlane.sh run upload_app_privacy_details_to_app_store \
  username:YOUR_APPLE_ID app_identifier:com.corepunch.spacefight \
  json_path:app_privacy_details.json
```

Age ratings, pricing, availability, accessibility declarations, export
compliance, and account agreements are not changed by these lanes. Apple may
still require those before submission. Do not invent questionnaire answers to
make a readiness check pass.

References: [Fastlane setup](https://docs.fastlane.tools/getting-started/ios/setup/),
[deliver](https://docs.fastlane.tools/actions/deliver/),
[API authentication](https://docs.fastlane.tools/app-store-connect-api/), and
[privacy details](https://docs.fastlane.tools/uploading-app-privacy-details/).
