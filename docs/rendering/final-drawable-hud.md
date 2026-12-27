# Desktop HUD presentation

Local games can opt in to drawing their SpriteKit HUD directly into their final
display drawable. The default on every platform and for every game without a
manifest entry is the existing SceneKit presenter. iOS/tvOS are unchanged.

```json
{"presentation":{"desktopHUD":"finalDrawable"}}
```

Harbor District opts in on macOS. Its radar and map share a single set of
untextured polygon layers. Only the local chart window is tessellated while
driving or walking. The first map request builds the overview controls and
district labels, then reuses those nodes on later visits. Text and the small
evidence photo still use SpriteKit’s glyph and image resources.

The desktop path is a single MTKView presenting a single SCNRenderer. It owns
one normal simulation update, the game camera and HUD tree. The usual AppKit
keyboard, mouse, capture, focus and pointer handling are shared with GameView.
Changing drawable size updates viewport dimensions; it does not restart the
game, advance a paused map, replace a waypoint or clear the current scene.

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

**Native release gates:** compare actual window pixels at fixed ticks day and
night, verify keyboard/map/mouse/zoom/odd-size resize and waypoint persistence;
exercise missing library, preflight failure and encoder failure. Keep the
shadow map, camera, entity count, timing and original input behavior. Isolate
the savings from replacing two overlay attachments **on the same renderer**
from any incidental difference between SCNView and the explicit scene host.

## Harbor memory regression

After a macOS build with `GAME=harbor-district ./build.sh`, run
`make -j4 -f games/harbor-district/tests/Checks.mk first-display-memory`.
This requires a compatible Mac GPU, the packaged HUD library and cooked
stock tracks. The native review renders into a reusable sRGB color target
with memoryless depth. Every frame checks that the HUD aliases that exact
target and uses memoryless stencil. It fails if the old SceneKit overlay is
also attached. The result is recorded in
`build/HarborChecks/DisplayStartup/resident-stages.plist`. The existing
`first-frame-memory` target keeps its historical SceneKit setup. Both
reviews exclude the AppKit window and swap chain.
