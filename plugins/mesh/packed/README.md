# Packed static vertices (isolated candidate)

This is a renderer-neutral codec, not a shipping renderer, a replacement for BSP, or a SceneKit workaround. It writes explicit little-endian bytes and has no allocator, graphics dependency or mesh-object ownership. Collision and authoritative paths remain in their existing full-precision formats. Cook only static visual data into this ABI. No load-time unpack-to-float expanded duplicate is retained on the proposed direct Metal path.

## MPV1 descriptor (32 B)

Four-byte magic `MPV1`, byte 4 lit flag (0/1), byte 5 UV mode, byte 6 payload mode, byte 7 stride; three signed LE int32 global position-lattice origins at byte 8; two signed LE int32 whole-tile UV biases at byte 20; four reserved zero bytes at 28. A containing map/section manifest owns byte count, vertex/index ranges, material and semantic selection, and source identity. The decoder takes explicit record span/count and count ceiling. No struct padding is stored.

| Attribute | Baked 16 B | Lit 20 B | Baked wide 20 B | Lit wide 24 B |
| --- | ---: | ---: | ---: | ---: |
| 3×UInt16 xyz | 0 | 0 | 0 | 0 |
| 3×SNorm8 normals | absent | 6 | absent | 6 |
| 2×UInt16 UV / 2×Float32 wide | 6 | 10 | 8 | 12 |
| 4 byte payload | 10 | 14 | 16 | 20 |
| U32 semantic instead of color (aligned) | 12 | 16 | 16 | 20 |

Unused bytes are zero, and record strides remain four-byte aligned. No C struct is overlaid on disk. Static assertions witness every layout. Compact variants use actual Metal UShort3, Char3Normalized and UShort2 attributes, and use UChar4Normalized for color, UInt for integer metadata; wide preserves Float2. This deliberately does **not** attempt to make SceneKit render half/quantized geometry.

- Position: the mesh section supplies signed global lattice origin ticks at 512 ticks/m; each component stores its local nonnegative UInt16. Quantize once in global lattice space (ties away from zero), subtract section origin. Shared vertices decode identically at adjoining section boundaries. Source must fit the declared window before rounding. Global tick windows stay within ±2^23 so shader conversion is exact and range is ±16,384 m; window length is 127.998047 m. Error is ≤0.977 mm per component. Larger spans/coordinates require another version, smaller actual chunks, or existing full precision. This is render-only, not collision quantization.
- Normals: only when consumed, three signed bytes in −127…127. Normalize in the cooker, strict input components [−1,1] and squared length within 0.001. Do not silently clamp slightly overrange authored values; explicitly prepare a unit vector or reject. Decoded vectors may be normalized during lighting. Non-lit vertices do not have a normal stream or descriptor.
- UV: unit [0,1] code/65535, error ≤1/131070 tile. Repeating (e.g. negative or 1000 tiles) is global 2048-tick UV lattice with an explicit whole-tile bias per axis; preserves repeat phase and shared seams within a 31.9995-tile window. Error ≤1/4096 tile (~0.125 texel at 512). Long range exceeding that window uses wide F32 (no quantization, finite within ±2^20 tiles); measured current rail both UV axes reach 1000, therefore never infer a Unit mode from texture type. Do not split/drop triangles or distort UVs to fit.
- Payload: true RGBA [0,1]^4; or explicit scalar grayscale AO [0,1], which requires equal RGB and alpha exactly 1 (one encoded byte, other three reserved zero); or exact typed unsigned integer 32-bit metadata at naturally aligned offset, not interpreted as color. Never apply RGBA quantization to arbitrary road or facade shader parameters. A scalar with a physical unit or multi-component custom metadata outside these meanings belongs to a separately typed layout or existing F32 data.
- Indices: remain a distinct local UInt16 (0…65535); UInt32 only for genuine larger group maximums in the enclosing format. The existing final-section proof verifies 260/260 actual rail index groups fit UInt16. This codec does not triangulate or replace collision geometry.

Existing city vertex attributes use 48 B (32 position/normal/UV plus16 color/data). The 16/20/24 byte formats remove 66.7%/58.3%/50% of those vertex bytes respectively, before index/metadata/resource overhead. These are byte budgets, not physical game savings. The metadata-aligned payload uses the same slot width, not an accidental float conversion. The enclosing format should retain no expanded CPU mirror; prove actual Apple direct Metal binding/render and full product A/B before promotion.

## Verification

Portable: `cc -std=c11 -O2 -Wall -Wextra -Werror plugins/mesh/packed/Packed.c plugins/mesh/tests/packed/check.c -lm -o /tmp/packed-check && /tmp/packed-check`. Test 18 semantic/mode combinations, encode/decode limits, random vertices and invalid records, shared adjacent origins including negative tie.

Apple standalone: `clang -fobjc-arc -O2 -Wall -Wextra plugins/mesh/packed/Packed.c plugins/mesh/tests/packed/metal.m -framework Foundation -framework Metal -o /tmp/packed-metal && /tmp/packed-metal plugins/mesh/tests/packed/witness.metal`. This intentionally draws a minimal synthetic adjacent-cell precision fixture, not the existing city or rail. Verifies actual GPU decoded values, texture repeats up to 1000, shared boundary and alpha coverage, typed metadata, true AO/color and normal precision, raw pixel errors versus full float32, and actual Metal resource allocation at one-million-vertex scale. No shader framework change in the game and no claim about SceneKit or product footprint.

## Actual isolated native receipt

[Hosted arm64 Apple Metal run 51818466220](https://github.com/corepunch/flightsim/actions/runs/51818466220) passed all five actual input variants. The device is an Apple Paravirtual device; the host renders two adjacent triangles per tile with actual indexed draws and a procedural repeated texture. The 48-byte allocation reference is the existing City attributes, not the 52-byte synthetic host struct.

The encoder ran 432,260 checks including 36,000 randomized vertices (also passed address/undefined behavior sanitizer checks; leak sanitizer unavailable in the Linux sandbox, no codec allocation). Maximum absolute errors: position 0.0009765625 m/component; normal 0.00393698/component; normalized UV 0.0000076294 tile; biased repeating UV 0.000244140625 tile; wide UV exact; RGBA/AO 0.00196075/component.

| Actual Metal stride / UV / payload | GPU max position error (mm) | GPU max normal component error | GPU max UV error (tiles) | Max color error | Changed covered pixels |
| --- | ---: | ---: | ---: | ---: | ---: |
| 20 / unit / RGBA | 0.7031 | 0.003150 | 0.000007451 | 0.001612 | 10,476 |
| 16 / repeat / AO | 0.7031 | absent | 0.000061035 | 0.001612 | 13,231 |
| 24 / wide / AO | 0.4091 | 0.003150 | 0 | 0.001612 | 13,264 |
| 20 / wide / RGBA | 0.4091 | absent | 0 | 0.001612 | 8,264 |
| 16 / repeat / exact UInt32 metadata | 0.7031 | absent | 0.000061035 | n/a | 1,923 |

Each case renders 24,960 covered pixels. Exact CPU/GPU quantized decoding within floating hardware tolerance, correct integer metadata, **zero alpha/coverage changes and zero seam gaps**. Every changed RGB channel differs by at most one 8-bit value. These are bounded precision checks, not a byte-identical art guarantee: wide full-precision-UV cases use lattice-aligned x/y coordinates deliberately to isolate UV preservation rather than potentially amplify sub-millimetre geometric error on high-frequency textures. Actual existing rail/city content must pass its own measured visual/error review before conversion.

| Actual Metal allocated bytes, 1,048,576 vertices | Bytes | Reduction vs current 48 B |
| --- | ---: | ---: |
| 48 B | 50,331,648 | baseline |
| 16 B | 16,777,216 | 66.7% |
| 20 B | 20,971,520 | 58.3% |
| 24 B | 25,165,824 | 50.0% |

These are measured `MTLBuffer.allocatedSize` and matching `MTLDevice.currentAllocatedSize` increments, not theoretical process RAM numbers. The standalone fixture does not instantiate any real game. No renderer path is switched. Promotion needs real per-material and per-section eligibility, full-quality scene comparisons, measured actual game GPU and process memory, and platform qualification.
