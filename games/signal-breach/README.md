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

## Build and play

From the repository root, run `make macos GAME=signal-breach` or
`make ios-simulator GAME=signal-breach`. Cold Return, its lightmaps, the
tactical board and the industrial materials are in the app on first launch.
No simulator container, private texture pack or external level download is needed.
`make ios-device GAME=signal-breach` builds an unsigned device bundle.
For an authorized development install use the normal signed `make iphone
GAME=signal-breach DEVICE="<iPhone name or UDID>"` workflow.

## Recook the battlefield

Edit [the authored deck](tools/cold-return.json) and recook both outputs together.
Install Python 3, Pillow, a q3map2 executable (tested with NetRadiant-custom
2.5.17n) and the canonical Scener executable/OBJ exporter. These are development
tools, not game dependencies. The editable outboard heat-exchanger prefab in
`art/scener/OrbitalHeatExchanger.blk` is exported once per cook and incorporated
into the same baked Q3 detail ASE and equipment paint atlas, without a new
runtime texture or prefab. Its two lower service tiers cantilever from the
inside of the outer reactor wall into the previously empty offboard recess.
They remain below the existing tactical board, not walkable surfaces; the bridge, existing contacts,
cover, actor lighting and all legal moves remain unchanged. Two actual lens
geometries locate localized baked exterior practicals. Geometry and lighting
must be visually checked in the newly cooked BSP before replacing the shipped
world.

```sh
python3 games/signal-breach/tools/cook_cold_return_bsp.py --q3map2 /path/to/q3map2 --scener /path/to/scener
python3 -B -m unittest discover -s games/signal-breach/tests
```

The shipping outputs in `environment/cold-return/` are `cold-return.bsp`
and `battlefield.json`. To inspect the intermediate Radiant map, shaders,
ASE, portal and light compiler outputs, add `--work /tmp/cold-return-cook`.
Do not commit intermediate data or any third-party study pack.

## Implementation

See [tactical orders](ARCHITECTURE.md#tactical-orders) for the rules and
checks, [squad armor](docs/TACTICS-SOLDIER.md) for marine animation and
the [enemy lineup](models/README.md#enemy-lineup) for enemy rigs.
