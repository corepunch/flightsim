# Signal Breach

Lead four marines in turn-based combat. Keep the red corporal alive.
Any marine can cross a checkpoint. Pass the gates in order and finish
a move on the extraction lift. The iPhone game runs in portrait.

In **Cold Return**, lead the squad from the airlock across the reactor
bridge to the lift, past twelve venom-spitting Sentry beetles.

- Select a marine on the board or tap its portrait on the left to pan
  smoothly to it. Tap the same portrait again to recenter after panning.
  Each gold square below the portrait is one available action point.
  The gold ring marks the selected marine. Its arrow shows which way the
  marine faces while stationary.
  Short arcs show which way other units face. Marines have blue-grey
  arcs and enemies have muted red arcs.
  Each marine starts a turn with four action points. A step costs one point
  in any of eight directions. Both sides of a diagonal must be clear.
- The squad shares vision. Unexplored areas are dark. Places you've seen
  turn dim blue when nobody can see them. Beetles disappear into the fog,
  but your next objective stays marked.
- Tap a destination to preview the route. Numbers show the points left
  after moving. The cyan pointer shows the planned facing at the destination.
  Hold until the eight-way dial opens. Release to keep the highlighted
  direction or drag to a different segment and release when it turns gold.
- Tap a beetle to preview a shot, then tap it again or choose **Fire**.
  You can also hold and release on a target. A shot costs two points.
  Both sides can shoot as far as they can see. Check the hit percentage
  before firing a long shot.
- Stand next to low cover on the side away from the shooter to halve
  incoming damage. Tall cabinets block sight. Beetles start advancing
  when they can reach a firing position in two turns.
- Drag to pan, pinch to zoom and twist to orbit. Choose **End turn** at bottom right to
  let the swarm act and refresh the squad’s points.

## iPhone development update

With an existing developer install, a matching signing profile, Pillow and
the local texture pack in `~/Documents/ts_andromeda`, run

```sh
make ios GAME=signal-breach DEVICE="<iPhone name or UDID>"
```

This updates the same app in place and verifies the private Cold Return
files in its data container. Use `make ios-device GAME=signal-breach` for
the unsigned bundle alone. See [Cold Return](ARCHITECTURE.md#cold-return)
for the private map and material paths.

## macOS and simulator builds

Cold Return loads the deck and materials from a private directory outside
the app. The original third-party Andromeda pack is a local development
reference, not repository or shipping content. Preserve its original paths
in `~/Documents/ts_andromeda` (or use `--pack`); do not add it under `resources/`
or commit source textures. Its included author terms state non-commercial
use only and ask that the textures not be used for new standalone games.
A distributable game needs separately authorized/replacement assets.

With Pillow installed and the texture pack in `~/Documents/ts_andromeda`,
build and stage the macOS version from the repository root.

```sh
make macos GAME=signal-breach
python3 -B games/signal-breach/tools/andromeda_wip.py
```

The app at `build/SignalBreach.app` finds the staged files in
`build/SignalBreach/Private/Andromeda-v1`. Pass `--breach-study <directory>`
to use a different staged deck.

For the simulator, run `make ios-simulator GAME=signal-breach` and install
`build/iOS/iphonesimulator-arm64/SignalBreach.app`. Stage the deck in the
installed app’s data container before launching.

```sh
python3 -B games/signal-breach/tools/andromeda_wip.py --simulator "$UDID"
```

## Implementation

See [tactical orders](ARCHITECTURE.md#tactical-orders) for the rules and
checks, [squad armor](models/TACTICS-SOLDIER.md) for marine animation and
the [enemy lineup](models/README.md#enemy-lineup) for enemy rigs.
