# Agent guide

## Never add one-off exceptions

Never add exceptions for individual cases in code, data, configuration,
or tests. Fix the shared rule for every case with the same inputs. Never
key a workaround to a name, ID, address, coordinate, or asset. Use source
data for factual details and leave missing information unknown. A screenshot
can illustrate a failure, but it does not authorize an override. Verify the
fix on the reported case and another case that exercises the same rule.

## Keep the architecture map current

Use [ARCHITECTURE.md](ARCHITECTURE.md) to find the relevant game guide.
Update only entries whose feature, contract, location or check changed.
Link the owner and name the entry point in the game's `ARCHITECTURE.md`.
Routine asset and value edits need no architecture write-up.

## Match the work to the request

- **No builds or visual reviews unless explicitly requested for this task.**
  This applies throughout the project, including linked checklists. Builds
  and reviews each require explicit permission. Do not compile, package, launch an
  app or simulator, rebuild maps, render, capture or inspect previews by
  default. A screenshot, a previous review or a bug in a packaged app grants
  no permission for these steps. Check what a test command invokes first.
  If it would build, use a focused non-building check and report any gap.
- **Finish routine asset additions, replacements, resizes and deletions in
  under 60 seconds end to end.** Check references and shared users, edit
  only affected files and manifests, verify dimensions and run the focused
  headless asset validator once. Inspect the scoped diff, run
  `git diff --check -- <paths>`, commit just that change and stop.
  Skip unrelated suites, full asset preparation and documentation sweeps.
  If a failure or a change to runtime logic takes this beyond routine work,
  report the reason promptly. Never bypass a failing check to meet the budget.
- For a bug fix, identify the reported failure, the behavior to preserve
  and the smallest check that distinguishes them. Keep adjacent improvements
  out of the change unless they are needed to meet that goal.
- Iterate on a small example before running expensive generation or review.
  Once the requested result and required checks pass, commit and stop.
  Repeat an expensive step only if a relevant input changed, the step
  failed or a specific part of the request remains unverified.
- **For a parameter-only edit, change the value, inspect the focused diff,
  run `git diff --check -- <paths>`, commit just that change and stop.**
  Leave adjacent settings alone. If a value has a specific contract, check it.
  Follow the same short workflow for comment and documentation edits.
- Skip test suites, builds, packaging, asset preparation, previews and
  captures for these edits unless the user requests them. A previous
  preview alone does not make every follow-up a preview request.
  Changes to logic, interfaces, assets or platform behavior follow the
  relevant checks below.
- For logic changes run the smallest relevant unit checks while iterating
  and the applicable suite once before committing, subject to the build
  rule above. Reuse valid outputs. Leave other builds alone.
- When the user picks a variant from a review sheet, use the selected art.
  Extract it and adapt it to the asset's format and dimensions. Regenerate
  only for a requested visual change or if it fails at the intended size.
- Keep routine checks quiet. Use the job's completion status instead of
  repeatedly listing files, processes, logs and Git state. Investigate a
  blocker when it affects required work. Only clean up resources you created.

## Build

macOS with Xcode's command-line tools. Everything builds from the shell:

```sh
make macos                      # macOS app: build/KestrelFrontier.app (engine + the selected game and packages)
make ios-simulator              # iOS simulator app under build/iOS/
make macos GAME=crosswind-1944   # another default game
make racing-simulator           # unsigned iOS simulator build of Arcline
make archive-ios                # signed App Store packages (also archive-macos, racing-archive); see PUBLISHING.md
make -j8                        # just compile and link the native targets (faster while iterating)
```

`make` stops on the first error. When you filter its output, also check its exit
status: "No rule to make target …" contains no "error". After files move, stale
dependency files in `build/Native` can name the old paths; delete the `.d` files
that mention them (or all of `build/Native`).

The build uses Make and Apple SDK command-line tools, not an IDE project.
The flight Makefile picks up `sources/*/*.m` and the selected game chain’s `Game/` and
`Native/` sources. Package sources come from the same manifest as the app.
Arcline discovers Objective-C sources under `games/arcline/Sources/Racing/`.
Build and CI targets never upload or submit an app; see [PUBLISHING.md](PUBLISHING.md).

## Check

Choose checks by what they exercise. For shared engine and flight changes
covered by the default headless suite, run it once before finishing. Keep
the complete run within **five seconds** including setup, compilation and
fixtures. The runner's ten-second cutoff is a safety limit. For game-local
work use the relevant game's checks. Run both only when the change crosses
both boundaries. See [Harbor District](games/harbor-district/AGENTS.md).

```sh
./tools/run-unit-checks.sh
```

GitHub Actions compiles and links the native targets in Build and runs this
command in Test. Do not add GUI, network, stress, audio, simulator-build,
screenshot-catalogue or localization-render jobs. Check appearance and real-device
LAN behavior manually on request.

The suite covers flight math, wire serialization, typed data, console behavior,
mission/story logic, continuity and string catalogue contracts. Every shipped
locale must contain the English key set, preserve format specifiers and array
lengths, and keep native language declarations and permission prompts in sync.
Remove catalogue keys when their last production use is removed. Send localization
tokens over the wire and expand them on each client.

## Where things go

- Use kebab-case for engine directories under `sources/`, `plugins/`,
  `resources/` and `tools/`, and for the game folders directly under `games/`.
  Preserve platform naming requirements and game-specific internal layouts.
- One folder per module under `sources/`, one header per folder
  (`sources/<folder>/<Module>.h`), sections marked `// MARK: - <Name>`.
- Everything links into one binary per app. `sources/shared` is the code the
  engine and game modules have in common; module code (`games/<name>/Game`,
  `plugins/<folder>/game`, `sources/mission`) compiles with Foundation-only
  flags and reaches the engine only through `GameImport`.
- A kind of play (flight, space, terrain, missions) is a package in
  `plugins/<folder>/`, listed by the games that use it in `game.json`
  "packages" (see [plugins/README.md](plugins/README.md)).
- `sources/client` must build without SceneKit; it draws only through `Refresh`.
- Gameplay belongs in `games/<name>/Game`; the engine has no game content.
  Content is data in `games/<name>/` (see [games/README.md](games/README.md)).
- Always delete unused assets when removing or replacing their last use.
  Check game data, tools, and reference projects before deleting shared assets.
- **Check texture usage and size before adding or changing art.** Inspect the
  UVs, repeat direction, area covered in metres and detail visible at gameplay
  distance. Reuse shared textures and choose the smallest power-of-two dimensions
  that preserve that detail. For example, 256 × 512 is appropriate for the
  Dordogne 4 × 4 tree sheet. For a narrow strip, consider 64 × 256 with the
  long axis following the strip. Use square tiles for surfaces that repeat equally
  in both directions. Check source dimensions, packing rules and loader
  resizing. Verify packaged dimensions on a requested build and inspect
  near and far views only on a requested visual review.
- Configuration is cvars and commands ([CONSOLE.md](CONSOLE.md)), never
  environment variables or compile-time switches.
- User-facing text goes through `L10n` and `resources/strings/<locale>.json`
  (games add theirs in `games/<name>/Strings/`).

## Procedural mesh generation

- Start with one representative model. Trace the visible problem to the shared
  generator and make the smallest change that fixes it across the affected
  family. Avoid per-model patches and unrelated refactors.
- Check vertex placement, normals and redundant faces before adding triangles.
  Compare triangle counts at each affected LOD. In a requested visual review,
  use matched views to judge extra geometry at the intended viewing distance.
- When visual review is requested, use the existing preview tools and one or
  two fixed camera angles that expose the problem. Keep the same lighting,
  framing and scale. Use a wireframe when it helps explain the topology.
  Add another model only to check a distinct shape or failure case.
- Keep review output small. Inspect focused diffs, count summaries and cropped
  or reduced previews. Avoid dumping generated meshes, full logs or batches
  of full-resolution images into the conversation.
- Update only the affected assets and run the relevant checks. For an explicit
  comparison request, render the requested views once across the requested
  lineup. Reuse unchanged views. Do not build a new gallery or capture
  pipeline for a routine mesh edit.

## Placing things on a ship

A ship's attachment points (`guns`, `nozzles`, `cockpitEye`, `propellerHub`) are
data in `games/<name>/Data/Ships/<ship>.json`, in **ship space**: metres, origin
at the model's origin, nose along **-Z**, +Y up, +X to the pilot's right. The
OBJ is modelled with its nose along +Z; the renderer turns it half a turn about
Y, so an OBJ vertex (x, y, z) sits at (-x, y, -z) in ship space. A point must
sit on the mesh: a gun muzzle at the front of a barrel or prong, a nozzle at
the back of an engine. `tools/validate_ships.py` (part of the unit checks)
rejects a gun more than 0.5 m, or a nozzle more than 0.8 m, from a mesh
vertex. To find a spot, read the mesh's extents, in ship space, with a short
script over the OBJ's `v` lines (the validator shows the transform).
For an explicitly requested visual review use the ship preview.

```sh
build/KestrelFrontier.app/Contents/MacOS/KestrelFrontier --preview-ship executioner
build/Crosswind1944.app/Contents/MacOS/KestrelFrontier --preview-ship p38j
```

The preview opens one ship in the studio scene, flying its exhaust through
idle, full throttle and boost and firing from each gun in turn, with the
camera circling. **M** shows the attachment points (green guns, orange
nozzles, white cockpit eye), **Space** holds the camera, **Q** quits. Build the selected game
with `GAME=<folder>` before previewing it; its bundle includes its base assets.

## House style

**Values, not components.** Treat `CGPoint` as a 2D vector and use the helpers in
`sources/common/Common.h` (`PointAdd`, `PointSub`, `PointScale`, `PointDistance`,
`PointLerp`, `PointNormalize`, `PointClampLength`, `RectCenter`, `RectFromEdges`,
`RectInsetEdges`, `BoxRect`/`UnboxRect`, …) instead of writing `.x` and `.y` (or
`origin.x`, `size.width`) arithmetic. Use `simd` vector operations for 3D. Add a
helper when one is missing rather than spelling the components out.

**State that moves together is a struct.** When several fields are copied, compared
or reset together, group them into a struct and handle it as one value:

```objc
_oldCaption = CaptionTake(&_caption);          // not nine lines of _oldX = _x; _x = nil;
_shown = (Shown){ .mode = _shown.mode };        // reset all but the mode
CockpitCues cues = CockpitCuesOf(ps);           // compare with the last _cues, then store
```

ARC allows object pointers in C structs in `.m` files. Give an object a method
(`-[GClient leaveLevel]`) instead of resetting its fields from outside.

**Subsystems are classes.** A self-contained piece of a screen or system gets its
own small class (`TacticalMap : SKCropNode`, `TextViewport : SKNode` in
`sources/ui/Briefing.m`) rather than a cluster of ivars and methods in its host.

**Screens are trees; scenes only bind them.** Every screen, in every game, is a
tree in `UI/screens/<name>.json` written in the language of
`sources/shared/screen-tree/ScreenTree.h`: a `Toolbar` of `Button`s and
`Readout`s, then `Grid`s and `UniformGrid`s of `List`, `Menu`, `Report` and
`View` nodes (ARCHITECTURE.md, Screens). A scene builds a `UIScreenView` (a
`ScreenTreeView` in Arcline) with values for the tree's `"$name"` texts, flags
and data sources, takes its actions as the delegate, and puts its own content
only into the frames of `View` nodes. Never build or place a toolbar, a button
row or a column split in a scene, and never give a node a position, size or
colour: the solver owns every frame and the skin (`UISkinButton`, `UISkinCard`,
`UISkinPill`; `"style"` and `accent` in the theme) owns every look. All screen
commands live in the toolbar, with no bottom information rail; the primary
action is its filled button. Buttons show icons with text and give up their
labels, plain actions first, only when the bar runs out of room. When a screen
needs something the language lacks, extend the language for every game (the
header, both renderers and the checks) instead of adding a screen-specific
option. Touch flight controls, pause included, are the system
`GCVirtualController`, owned by `Input`; the HUD keeps its readouts clear of it.

**Views draw models; scenes do not choose content.** What a screen shows is a
plain value built by a function in `sources/common/ScreenModels.m` from facts
(`PauseMenuModel`, `MainMenuModel`, `ServerListModel`, `LobbyModel`, `MissionListModelMake`, `BriefingMonitorModel`, `DebriefReport`, `MatchReport`), and a view renders it
(`UIReportView`, `UIListView`, `UIMissionRows`, `UIMonitorHeader`, or the screen's tree bound to it). A scene gathers
the facts, hands the model to the view and maps the chosen identifier to a
command. Add a block kind or a model when a screen needs something new and test
the model in `tools/UnitChecks.m`. For an explicitly requested review use
`--preview-ui [debrief|failed|end|match|pause|online|menu|browser|lobby|setup|missions|briefing|hangar]`
(add `<width> <height>` for another size and a `.png` path to save the screen instead of showing it).

**Use the Kestrel Frontier Hangar as the shop reference.** Its screen tree
owns the toolbar and the shelf's frame. The game's catalog owns merchandise,
ordered categories, tier and slot relationships, localization keys, and stable
artwork references. A typed catalog and the wallet and loadout facts produce a
`HangarShelfModel` snapshot with the selected item, card readouts, prices, and
availability. The shelf renders the snapshot through one card template, owns
scrolling and gesture state, and reports category or item selection by stable
identifier. The scene binds the snapshot, routes actions to the shop, and
refreshes after state changes. The shop owns eligibility and checkout rules.
Follow the same boundaries when a game uses a different presentation. Keep
product thumbnails independent of UI text and bind atlas cells by stable ID
so reordering a catalog cannot change the image or purchase target. See
[tools/SHOP-ART.md](tools/SHOP-ART.md) for the atlas workflow.

Keep automated coverage in fast unit tests of logic and data. Do not restore
rendered UI fixture catalogues or long-running integration suites.

**Data is read once into typed contracts.** JSON stays the format, but it is parsed
in one place into structs or immutable classes (see the table in
ARCHITECTURE.md); nothing else reads keys or passes `NSDictionary` around. Use the
`JSONString`/`JSONFloat`/`JSONInt`/`JSONBool`/`JSONStrings`/`JSONVec3` readers from
`Shared.h`, state each default once, and collect shape problems instead of
crashing. Open vocabularies that games extend by registration (scripted events,
objective-specific fields, UI layouts) are the exception.

**Comments** say why, or what a reader needs that the code does not show, in plain
sentences. Each header section opens with what the thing is for. No commented-out
code, no change logs in comments.

**Platforms.** Code runs on macOS and iOS (`TARGET_OS_IOS`); `sources/Prefix.h`
pulls in UIKit or Cocoa. When a build is requested for changes to `app/`,
`input/` or platform-conditional code, use the iOS simulator target unless
the user requests a different destination.

## Commits

Always commit your changes before finishing a task. Leave unrelated work untouched.

One logical change per commit, subject in the imperative, sentence case, no prefix
convention ("Typed data contracts: levels, campaign, story and game rules",
"Respect campaign safe areas and expose iPad touch navigation"). The body says what
changed and why.

## Other docs

| File | What |
|---|---|
| [ARCHITECTURE.md](ARCHITECTURE.md) | Modules, boundaries, data contracts, the frame, threads |
| [CONSOLE.md](CONSOLE.md) | Commands and cvars |
| [games/README.md](games/README.md) | A game folder's layout and the search path |
| [STORY.md](STORY.md) | The Kestrel Frontier campaign's story |
| [TODO.md](TODO.md) | Known gaps |
| [CREDITS.md](CREDITS.md) | Third-party assets and their licences |
| [TERRAIN-REFERENCES.md](TERRAIN-REFERENCES.md) | Terrain papers and what shipped flight games published |
| [UI-REFERENCES.md](UI-REFERENCES.md) | The published interface guidance the screen measurements and skin follow |
| [POST-REFERENCES.md](POST-REFERENCES.md) | The post-process and tree look, what Ace Combat published about theirs, and the bloom in space with its measurements |
| [tools/IOS.md](tools/IOS.md) | Make builds, simulator and local devices |
| [tools/NETWORK.md](tools/NETWORK.md) | LAN configuration and manual device testing |
