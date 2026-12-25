# Actual elevated-rail packed vertex consumer (isolated)

This is a non-production test, based on the normal public Harbor map cook and actual production `LCElevatedRail` geometry. It reads all material groups from the existing static steelwork root (not the coach or sign nodes), keeps the original indexed triangles and distinct material groups, and uses the actual texture images, tint, UV scaling, repeat/clamp, constant vs Lambert and two source surface effects. It compares F32 and compact variants in the same direct Metal renderer with controlled ambient and directional lighting; it does not purport to reproduce the SceneKit renderer or full city, or to change either production pipeline. Sky visibility attenuates only the ambient term. This is diagnostic code, not a second shipping shader framework.

The offline diagnostic admits position windows that fit 65,536 ticks at 512 ticks/m; an entire source group remains exact F32 if its actual extent does not fit. No triangles disappear. Real material wrapping/UV ranges and actual image dimensions × UV transforms select Unit UV, Repeat biased UV (bound to at most 0.125 sampled texel), or exact F32 wide UV. The current rail vertex stream has true scalar sky AO and unit normals (unit vector is explicitly re-created in double precision before quantizing; the source arrays and diagonal geometry remain intact). Only the actual constant material can omit normals. Each group remaps UInt16 indices to a contiguous slice; the witness asserts all triangles and original vertex totals match.

Check every actual written vertex against the original, every exact original position shared across packed section origins, **and** drift at mixed F32/packed group boundaries. An exact common position mismatch holds promotion, not allowed merely because measured pixels look close. Render three real station views and write the F32/V2 PNG pairs. Record a same-path F32 control, cross-path coverage, maximum RGB differences, p95 and count of pixels >8 code values. This isolated diagnostic gate holds when A/A differs; cross-path coverage shifts >0.15% of common visible pixels, p95 >3, or >0.5% common pixels differ >8; do not lower it based on the output. Actual direct Metal GPU resource allocation (one coalesced vertex buffer per mode, unchanged common local 16-bit indices) is reported separately from the real game process footprint. No shipping decision can be made from these test allocations alone.

Native ARM macOS: build the usual `make terrain-assets GAME=harbor-district`, then `make -f plugins/city/tests/RealRailPackedReview.mk check-rail` with RUNNER_TEMP pointed to a suitable test output directory.

## First actual current-map receipt (Dec 25)

[Run 51820144975](https://github.com/corepunch/flightsim/actions/runs/51820144975) reproduced the actual canonical current survey SHA256 `4ac5a317371c985df4ab570a13da56b6266f487407cf475a36d5134e4b6d4c03`: 52 source sections, 11 distinct actual material identities, 247,948 unchanged vertices, 164,024 unchanged triangles, all groups remapped to UInt16. Position quantization admitted 216,616 vertices (87.36%); the two groups with 31,332 vertices and excessive positional extent use full F32.

| Actual source groups | Groups | Vertices | Triangles | Vertex bytes |
|---|---:|---:|---:|---:|
| F32 positional-span fallback | 2 | 31,332 | 29,896 | 1,503,936 |
| 20 B lit compact UV | 210 | 172,248 | 105,824 | 3,444,960 |
| 20 B baked wide UV | 18 | 2,016 | 1,008 | 40,320 |
| 24 B lit wide UV | 30 | 42,352 | 27,296 | 1,016,448 |
| Total | 260 | 247,948 | 164,024 | 6,005,664 |

Original actual 48 B vertex arrays = 11,901,504 bytes. Actual Apple Paravirtual Metal coalesced buffer `allocatedSize` (and matching `currentAllocatedSize` increment): 11,911,168 → 6,012,928 bytes (−49.5%). Index allocation unchanged 999,424 bytes (984,144 payload/index group padding). Compact UV max sampled error .03003 texel with actual material dimensions/scale, max position .9765625 mm/component, max normal error .003773/component, AO .001961; wide UV exact. Exactly matching decoded positions for 12 common source points across packed groups; no mixed fallback/packed shared original positions to drift.

Three real station views rendered and pairs [archived](https://github.com/corepunch/flightsim/actions/runs/51820144975/artifacts/17861939422). All cross-path views satisfy the predeclared *cross-path* coverage/p95/outlier count bounds: 23–29 coverage-changed pixels among ~88k common covered, p95=1, 279–293 common pixels >8 RGB codes. Max changes 198–213 at localized high-contrast boundaries. However one reference repeated F32 render had a one-code variation (same provider), so the strict original control gate remains **HOLD**. This is not a production or M1 measurement.

Offline review of PNGs (covered pixels only, 3×3 local RGB ranges): of 855 >8-code outliers, 225 were within a pixel of alpha silhouette, 624 near strong interior contrast (range ≥16), and only 6 in mostly flat interiors. The visual overlay confirms thin posts, stairs, handrails, roofs and occlusion boundaries dominate those large pixel changes. This is a correlation, not yet causal attribution.

## Controlled per-attribute isolation

Repeat the real diagnostic with the same F32 shader pipeline and input layout while replacing exactly one field at a time with the actual MPV1 decoded field: positions, normals, UVs or AO. Also compare all four decoded fields together against the actual packed GPU pipeline, and non-position fields together against a separate lossless-position compact vertex layout. That QA-only layout uses original float32 xyz and the same admitted compact normal, UV and AO bytes, 20/24 B compact (baked/lit) or 24/28 B wide; existing range-fallback groups remain full F32, so no additional material or geometry changes confound comparison. It is not a change to the portable MPV1 ABI. Same index buffer, source material and full scene geometry. The original strict gate is unchanged; the alternative additionally requires zero cross-path alpha/coverage shifts.
