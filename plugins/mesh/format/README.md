# Read-only final section pilot

Not a new world format, replacement for Q3 BSP or shipping fallback. This probe tests whether procedurally rebuilt steelwork can be replaced by prebuilt file-backed geometry **without changing what the live City renderer draws**. Collision, camera cover records, train paths/coaches, station names, textures, material instances and the 80 prefetched city products are not part of this archive. There is no runtime switch, installed pack or checked-in generated binary.

The City's existing emitter builds opaque 40 m steelwork groups. Cook those groups once with the exact existing ten-ray contact AO, floats, triangle order and material grouping. Source data for collision remains authoritative. This layout deliberately uses exactly the renderer-qualified current vertex representation, not an unqualified new shader or vertex layout. Quake 3 draw vertices encode colour as bytes; simply casting the original float AO to a BSP byte would not pass this lossless experiment.

File content is little-endian. All lengths are bytes, arrays 4-byte aligned; offsets are derived from strict sequential bounds. The 64-byte header is four-byte magic/version FSS1, endian marker 0x01020304, total length, section count, 32-byte source recipe SHA256, body CRC32, uint32 layout ID 1, eight reserved zero bytes. A section is sorted unsigned uint64 key, uint32 record length including header, vertex count, group count, reserved zero. City keys use signed cell keys with the sign bit toggled. This is followed by 32 bytes per vertex (float32 xyz, normal xyz, UV), 16 bytes per vertex (float32 RGBA), then one record per material in ascending slot order. Group: uint32 slot, index count, packed triangle indices (16 bits up to 65,536 vertices, otherwise 32), zero-padding to 4 bytes. Validation fails on corrupt or stale files. A checked view never allocates, expands indices or retains a copy of the input. Deployment requires a write-once app resource (not in-place writes into a mounted file) and map-manifest digest, distinct from CRC corruption detection.

### Layout and bounds

| Attribute | Offset/width | Allowed range / reason |
| --- | --- | --- |
| Position | 0 / 3×binary32 | Finite section-world metres; exact authored boundary points. |
| Normal | 12 / 3×binary32 | Generic finite. Rail additionally requires unit magnitude squared within 0.001. |
| UV | 24 / 2×binary32 | Finite, including negative and repeating coordinates above 1; never clamped. |
| Colour / material payload | Separate stream offset 0 / 4×binary32 | Generic finite, including integer codes and extended ranges. Rail alone requires equal RGB ambient visibility in [0,1], alpha 1. |
| Triangle indices | 2 B for ≤65,536 vertices; otherwise 4 B | Each index < local vertex count. A wide section must actually reference an index >65,535. Group padding is only 0 or 2 zero bytes. |

The reusable reader accepts a caller's explicit caps for total bytes, sections, vertices per section, groups per section, indices per group, total vertices/triangles and material slots. The static rail witness admits 16 MiB, 128 sections, 65,536 vertices per section, 12 groups/materials, 524,288 indices per group, 320,000 vertices and 220,000 triangles; it fails closed. Bounds are not LOD targets. Do not discard geometry to fit them. Each cook prints observed attribute extrema, largest local count, actual index widths and totals.

## Verify

- Portable: `python3 plugins/mesh/tests/sections/check.py` (C11 compiler and zlib). Actual read-only mmap fixture; malformed header, payload, float, index, range, alignment padding, group/order and address-width cases. This is **not** a measurement of SceneKit or process footprint.
- Arm64 Mac preflight: `make -f plugins/city/tests/StaticRailCookReview.mk check-rail` with `map=` and `data=` pointing to the **already-cooked current** city and data root if needed. No changes to application resources. The tool hashes the exact survey, coach half-gauge and cook source recipe, recreates the file twice, checks the independent live SceneKit adapter, validates no-copy byte addresses and checks read-only VM permissions and underlying file identity after releasing the loader’s mapping reference, before and after Metal preparation. A failed gate means reject, not silently run an alternate draw path. Source spans aliasing the mapping does not exclude internal GPU or CPU copies.
- Follow-up **only if** preflight passes: use the same release game, camera, night/day route, active NPCs, renderer and parking samples in A/B/BA order. Measure cold setup, after first frame, warm steady state, return and teardown (physical footprint; live malloc; file/dirty/compressed VM; GPU bytes/time); compare geometry/slot/routing/cover digests, screenshots and unchanged train motion. Only replace the startup builder after net physical and gameplay gates pass. Do not mount both versions while measuring; verify camera envelope and station sign ownership separately.

Actual existing Harbor survey (4,483 B, SHA256 `4ac5a317371c985df4ab570a13da56b6266f487407cf475a36d5134e4b6d4c03`) has 2 × 1,000 m, 60 portals and 3 stations. Its 2,778 cross-ties alone have 66,672 vertices, 33,336 triangles and 3,400,272 final attribute/index bytes in 16-bit sections; not a saving. Exact file budget is `64 + 24*S + 48*V + sum(8 + align4(indexCount*indexWidth))`. The real cooked byte total is deliberately not predicted from logical owner attribution; native cook prints it. Ship only when the on-disk expansion vs startup/retained resource tradeoff is justified.

### Hosted Apple result: useful CPU saving; **not enabled**

The [independent Metal/backing preflight](https://github.com/corepunch/flightsim/actions/runs/51811879668) produced 52 sections, 247,948 vertices and 164,024 triangles: 7,934,336 position/normal/UV bytes + 3,967,168 colour bytes + 984,144 UInt16 index bytes. Each of those 12,885,648 bytes remained addressed inside the read-only, file-identified VM mapping after Metal prepare. The file is 12,889,040 bytes (3,392 bytes of metadata/padding), 2,161,512 bytes with gzip -9 on that preflight. This is additional baked package content, not a graphics-memory reduction.

[Matched hosted A/B/B/A](https://github.com/corepunch/flightsim/actions/runs/51815602793): four separate native arm64 macOS processes on one runner, same real public map, palette, 52 sorted static rail cells, 32 moving coaches, 640×360 station views. The harness independently verified one execution each of the selected live or mapped provider per process. This draws the railroad, not the entire city; Apple paravirtual Metal is not a measurement of the product on M1. Decimal MB, two samples per mode:

| After drawing all three stations | Live construction | Mapped sections | Difference |
| --- | ---: | ---: | ---: |
| Physical footprint | 256.666 MB | 235.883 MB | −20.783 MB |
| Live malloc | 60.412 MB | 56.503 MB | −3.908 MB |
| Metal allocated | 39.272 MB | 39.272 MB | 0 MB |
| Rail mount duration | 339 ms | 27 ms | −312 ms |

Subtracting each process's own pre-rail baseline: median physical gain 21.414 MB, live malloc gain 3.833 MB, GPU gain zero. Raw section triangles, vertex bytes, UVs, per-vertex AO, indices and material slots matched. All four processes returned the same SHA256 for camera and collision (360 cover records, 480 collision probes, 124 hits) and the same SHA256 for 3,840 coach and 7,680 truck transform samples.

Two of three stations were raw-pixel-identical in all samples. In the third, two pixels of 230,400 differed by one 8-bit channel value between A and B, so the exact-image gate **failed**. A [prior mapped-only control](https://github.com/corepunch/flightsim/actions/runs/51814235755) produced the identical two image hashes while running the same mapped implementation four times; this shows the difference can occur independently of the provider, not its underlying cause. Do **not** treat that earlier run as an A/B memory comparison. Continue to hold promotion until the visual gate and a matched normal-release whole-city route on product hardware pass.

[Native limit receipt](https://github.com/corepunch/flightsim/actions/runs/51817098522): 416 portable cases, two byte-identical actual cooks, largest cell 17,534 vertices, all 260 groups UInt16. Observed metres: x [−500,500], y [−0.116316,10.875], z [−11.425,11.425]. Both UV axes reach 1,000: clamping them to normalized UVs changes texture tiling. Normal components reach ±1.00000012; every squared length was within 0.001 of 1. Rail RGB channels are exactly equal in [0.0483232476,1] and alpha is exactly 1; this is evidence for a future *rail-only* scalar encoding, not permission to quantize other material payloads. Complete file SHA256 for the checked ABI/budget recipe: `ddc74dba31a22faf709ccb9e99679e3b3294dfcdf8bd8b62dc507e4633799d02`.
