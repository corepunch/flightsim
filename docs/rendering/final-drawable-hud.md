# Desktop HUD presentation

Local games can opt in to an explicit Metal view through the game manifest.
One MTKView presents the world from one SCNRenderer. Keyboard, mouse,
capture, focus and pointer handling are shared with GameView. A resize
changes the viewport while preserving a paused map and its waypoint.
Games without an entry use the existing SceneKit presenter. iOS and tvOS
are unchanged.

## Triangle HUD

```json
{"presentation":{"desktopHUD":"triangles"}}
```

Harbor District uses this path on macOS. The local mode provides an
`FXPolygonHUD` controller. It receives input through `ScreenInput` and
writes triangles to [FXHUDCanvas](../../sources/common/HUDCanvas.m).
[FXTriangleHUD](../../sources/app/TriangleHUD.m) loads the world's sRGB
drawable, blends directly into it and stores it for presentation in the
same command buffer. The world alone uses depth, transient where available
and private elsewhere. No SpriteKit scene, tile shader, color alias,
stencil, full-screen overlay or extra render target is needed for this HUD.
The packaged TriangleHUD library is required at startup.

Each dynamic vertex takes 16 bytes. Adjacent draws share a batch while the
clip and vertex stream stay the same. Scissors convert logical points to
drawable pixels. Shapes use solid colors. Text uses a single 512 × 512
R8 glyph page and an optional evidence thumbnail lives only while in use.
The current English glyph set falls back to a question mark for unknown
characters. Extend the font coverage before adding other writing systems.

[HPolygonChart](../../games/harbor-district/cgame/HPolygonChart.m)
clips the packed city chart to the current radar or overview window.
The tessellator uses nonzero winding and merges unchanged spans between
scan lines. The chart keeps one Metal buffer of local points and compact
layer ranges. Rotating and panning within that window change the transform.
Leaving the overview replaces the large mesh with the local radar mesh.
Submitted commands retain the previous buffer through completion.

## Legacy SpriteKit presentation

```json
{"presentation":{"desktopHUD":"finalDrawable"}}
```

The renderer draws the world to the sRGB drawable exactly once in ordinary
operation. The HUD uses its BGRA8 byte view as the same attachment, not a second
color texture. Two small **offline-compiled** Metal tile functions retain the
world pixel and reproduce SceneKit's premultiplied/sRGB overlay blend,
including the alpha channel. SpriteKit renders the existing sprites, labels
and polygons between the two tile operations. The crop stencil is transient
tile memory; the world's depth and approved shadow map are not reused as HUD
storage. This does not claim that SpriteKit has no glyph or crop caches.

An unsupported device, unavailable compiled library or unsupported initial GPU
pipeline chooses the original SCNView *before* initializing the local game.
If a later drawable cannot use the tile path, the same SpriteKit renderer
draws the existing HUD into a lazily allocated BGRA8 attachment. An
offline-compiled fullscreen pass applies the same premultiplied/sRGB blend
over the world on the display drawable. The fallback handles both preflight
and late encoder failures with one world draw and one simulation advance.
The presenter stays on this path after it successfully encodes the fallback.
An unsuccessful first fallback leaves direct rendering eligible on the next
drawable.

The Metal library is cooked once per macOS SDK for an opt-in game. Direct mode
does not allocate the fallback color attachment. On resize, the fallback
replaces that attachment and releases its reference to the old size. Metal
retains attachments still used by submitted command buffers until they finish.

## Harbor memory regression

After a macOS build with `GAME=harbor-district ./build.sh`, run

```sh
make -j4 -f games/harbor-district/tests/Checks.mk chart-triangles triangle-hud
make -j4 -f games/harbor-district/tests/Checks.mk first-display-memory
```

The first command checks winding, clips, holes, coverage and two frames of
Metal pixel readback, including an upright glyph. The second runs the
packaged shader library and stock animation tracks at noon. It checks for
a single HUD with no SceneKit overlay, then records physical footprint,
live heap and device allocation in
`build/HarborChecks/DisplayStartup/resident-stages.plist`. Those counters
overlap. The review reuses one sRGB display target and excludes the AppKit
window and system swap chain. The older `first-frame-memory` target keeps
its historical SceneKit setup.
