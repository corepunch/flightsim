# Desktop HUD presentation

Local games can opt in to drawing their SpriteKit HUD directly into their final
display drawable. The default on every platform and for every game without a
manifest entry is the existing SceneKit presenter. iOS/tvOS are unchanged.

```json
{"presentation":{"desktopHUD":"finalDrawable"}}
```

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
If a later drawable cannot be used, the same SCNRenderer resumes stock HUD
composition. All checks happen before issuing HUD draws. If the HUD command
encoder itself is unavailable after the world pass, only that world pass is
repeated, with the original overlay and at the exact same timestamp. It does
not tick the game a second time. Following frames stay on the stock path.

The Metal library is cooked once per macOS SDK for an opt-in game. No Metal
source string, per-material program, extra full-window overlay, mobile change
or device-counter memory estimate is required.

**Native release gates:** compare actual window pixels at fixed ticks day and
night, verify keyboard/map/mouse/zoom/odd-size resize and waypoint persistence;
exercise missing library, preflight failure and encoder failure. Keep the
shadow map, camera, entity count, timing and original input behavior. Isolate
the savings from replacing two overlay attachments **on the same renderer**
from any incidental difference between SCNView and the explicit scene host.
