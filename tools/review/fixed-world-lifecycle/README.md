# Disposable native shader creation/lifetime diagnostic

No game build or asset cook. This is deliberately separate from real BSP
tests 51829288285 and 51829743691. The synthetic 64-tile witness compares
actual native SceneKit rendering of one shared texture and exact linear tints:
stock vertex paint, 64 generated scalar-bearing material snippets, and one
offline precompiled SCNProgram with typed per-material input. Same geometry,
camera, textures and output. Pixel parity is mandatory; this is not a
production renderer, game-specific workaround, or a full-game saving claim.

Run the no-observer processes first (physical/live heap, GPU device allocation,
first/steady timing). Then in distinct processes observe documented public
MTLDevice source-library and raster PSO creation API calls, exact source hash
and byte counts, and weak returned-object presence before/after scene and
renderer retirement. The observer never retains a GPU resource or changes
inputs, and logs no shader bodies. Its self-test must prove sync observer
coverage; internal/native C++ paths can bypass Objective-C public selectors.
Zero observed calls therefore does not mean zero compiled pipelines. The
instrumentation is intentionally not linked into any production target.
No claim of native compilation success until a real macOS Metal execution.
