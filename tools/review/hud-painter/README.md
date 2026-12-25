# HUD on final color — opt-in source experiment

This is not enabled in any host. Build the fixture on macOS with
`python3 tools/review/hud-painter/check.py --out /tmp/harbor-hud-witness`.
A Linux run checks the portable command contract only. The native run needs Xcode
Metal tools, SpriteKit and a Metal-capable Mac. No downloaded or game assets.

The game/UI owns layout, input, actions and safe area. On the main thread,
`HUDSceneSnapshot` consumes the **existing** SKScene hierarchy, node transforms,
ancestor opacity, accumulated z-order, crop groups and circle/rectangle masks.
Unsupported material, clip, missing texture, layout or budget invalidates the
entire snapshot. Original resource owners provide sprite bindings and glyph or
shape layouts; the backend never snapshots an SKView or downloads an SKTexture.
The renderer consumes an immutable packet, never the SKNodes. Quads map scene
points to a full, matching-aspect viewport. A caller using aspect fit, scale
fill, letterboxing, custom camera or a post stack must explicitly supply the
right resolved destination and viewport; don't apply a second DPR scale.

One compiled Metal program, two named entry points, typed 44-byte instances,
one-channel immutable glyph pages (up to 512², guttered), premultiplied blending.
The painter uses the **existing resolved, on-screen color** after the last world
pass; no viewport-sized allocation, no depth/stencil attachment, compare
always/depth writes off. Quads are batched only when consecutive and compatible.
Small inline-buffer uploads are capped at 4 KiB each. No asynchronous mutations,
global texture cache, extra simulation or fallback that silently hides UI.
The initial adapter has 8192 quad / 1024 batch ceilings; actual packet memory is
proportional to emitted instances; scratch is bounded per UI owner.

## Native gates, not claimed results

1. Three separate processes: world-only, native SKRenderer, direct painter.
   Both HUD paths must visibly render the authored circle/crop, four distinct
   sprite corners, a 50% white flash and actual shaped glyphs, while all pixels
   outside the HUD stay unchanged. Read back the known float world depth and
   stencil reference from both runs and compare every byte. Decode failures,
   invisible reference or candidate are test failures. Saved raw buffers permit
   independent comparison; the synthetic witness does not measure game savings.
2. Actual Harbor: run the existing `NavigationReview.m` cases with the *same*
   authoritative HUD/input/clock. Compare matched street, route, missing route,
   full map, cursor/waypoint, pan/zoom, compact resize, hidden-search and resumed
   street captures. Also test shutter flash at start, midpoint and completion;
   pulse/paused clock; safe-area/letterboxing; portrait and focus separately.
   Preserve artwork orientation and legibility of outlined/wrapped labels.
3. The fixture's original texture/CoreText resolver is **not** a production
   Harbor resolver. To graduate: bind the shared chart and photo directly at
   creation; provide bounded glyph-layout/shape resources for the game's
   attributed strokes, wrapped/trimmed labels, route lines and symbols. Prove
   sprite/clip semantics at native pixels. Reject any unrepresented element.
4. Production host: first demonstrate an actual final-color/command-buffer
   integration (SCNView's current encoder is not this API). Retain legacy hosts
   until their gameplay/action clock is explicit. Never attach/advance a mutable
   SpriteKit scene on two threads. Match physical footprint and Metal resources
   with the real HUD enabled and retained; optional screenshot targets are not
   player allocations. No measured game saving yet.
