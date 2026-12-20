# Signal Breach

Lead four marines in turn-based combat. Keep the red corporal alive.
Any marine can cross a checkpoint. Pass the gates in order and finish
a move on the extraction lift. The iPhone game runs in portrait.

The private iPhone build opens **Cold Return**. Lead the squad from the
airlock across the reactor bridge to the lift, past four Sentries.
The bundled **Relay 07** route runs through Spillway, Pump Works, Foundry
and Lift Head.

- Select a marine on the board or tap its portrait on the left to center
  the camera on it. Tap the same portrait again to recenter after panning.
  Each gold square below the portrait is one available action point.
  The gold ring marks the selected marine. Its arrow shows which way the
  marine faces while stationary.
  Short arcs show which way other units face. Marines have blue-grey
  arcs and enemies have muted red arcs.
  Each marine starts a turn with six action points. A step costs one point
  in any of eight directions. Both sides of a diagonal must be clear.
- Tap a destination to preview the route. Numbers show the points left
  after moving. The cyan pointer shows the planned facing at the destination.
  Hold until the eight-way dial opens. Release to keep the highlighted
  direction or drag to a different segment and release when it turns gold.
- Tap a robot to preview a shot, then tap it again or choose **Fire**.
  You can also hold and release on a target. A shot costs two points.
- Drag to pan, pinch to zoom and twist to orbit. Choose **End turn** at bottom right to
  let the robots act and refresh the squad’s points.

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

## Simulator build

For the bundled Relay 07 route, run

```sh
make ios-simulator GAME=signal-breach
```

Install `build/iOS/iphonesimulator-arm64/SignalBreach.app` on an existing iPhone simulator. The bundle identifier is `com.corepunch.spacefight.signalbreach`.

## Route artwork

The Cannon Spike reference informed the oblique view, broad material bands and subdued floors. The Spillway bridge narrows the crossing between two banks, the Pump Works reactor gives players a piece of cover to circle, and a cantilevered crane marks the Foundry rail bay. The [original surface textures](art/DepotMaterials.md) combine four painted material tiles with procedural detail. The quarter-metre plan grid defines the banks, cover footprints and offset passages for collision and scenery. Sloped housings and open masonry arches break up the skyline. The scenery uses 64 diffuse texels per metre. The Quake III bake uses the weathering in the diffuse textures. The Quake II bake also carries a detail UV channel for procedural chips at exposed edges.

## Baked route lighting

The depot uses a Quake III IBSP v46 file at `environment/depot.bsp` with
lightmaps embedded in its standard RGB lighting lump. The same layout
exports the brush geometry and quadratic control grids for the Spillway
bridge arch and the cutaway circular pump bay. Q3Map2 bakes direct light from
the moon, work lamps and emissive bulkhead strips, then computes up to eight
radiosity bounces. Moving characters use the nearby live fixtures and the
directional key. The depot uses no ambient fill. The material shader cools weak bounced light and lifts the brighter fixture pools without tinting emissive lenses; distant steel-green haze separates silhouettes.

The bulkhead strips cast pools across the gate approaches and side walls.
Keep space between fixtures so the illumination falls away across the route.
In Pump Works, aimed work lamps pick out the intake, east-side machinery,
and Foundry approach. The reactor's green spill stays close to the plinth
and the service lanes between fixtures fall back into moonlight.
The floor-to-wall kick plates and metal caps sit below the gameplay trace
plane.

The tactical grid samples movement and sight from the same BSP.
The depot uses player-clip volumes to keep characters out of the canals.
The bridge arch and circular pump bay are rendered as patches. The bridge
rail below the arch provides a solid collision brush.

Run the bake from the repository root with Pillow installed and the
`q3map2` executable from NetRadiant. The development build used
NetRadiant revision `c00084bc741a16438e9257dc5a64da989085532f`.
[NetRadiant source](https://github.com/xonotic/netradiant)

```sh
python3 games/signal-breach/tools/bake-depot.py --q3map2 /path/to/q3map2
```

The default lightmap spacing is 25 cm. For a higher-resolution bake at
12.5 cm, pass `--lightmap-density 2` and rebuild the app.

```sh
python3 games/signal-breach/tools/bake-depot.py --q3map2 /path/to/q3map2 --lightmap-density 2
make ios-simulator GAME=signal-breach
```

The bake replaces `environment/depot.bsp`. Add `--output /tmp/depot-2x.bsp`
to compile a preview file for comparison. To switch the bundled level back
to standard density, rerun the default bake and rebuild the app.

Pass `--export-dir /tmp/depot-baseq3` to keep the editable map and its
staged assets for Radiant. Use `--tools /path/to/quake2-tools` to build
the Quake II version, with JPEG lightmaps by default. [BSP compiler notes](../../tools/bsp/README.md)

## Implementation

See [tactical orders](ARCHITECTURE.md#tactical-orders) for the rules and
checks, [squad armor](models/TACTICS-SOLDIER.md) for marine animation and
the [robot lineup](models/README.md#robot-lineup) for enemy rigs.
