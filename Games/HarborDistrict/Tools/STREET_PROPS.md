# Mercer street furnishings

The eastern waiting area is a bench, an open litter bin and a two-sided bus
flag near an existing lamp. The south side separates service equipment from
a delivery of three crates. The references in Tessera suggested placing
things in groups with a purpose, not sprinkling them at fixed intervals.
No game geometry or textures from Aftermath or GTA are used.

## Rebuild

Only the cooked files under `Data/StreetProps` ship. To update them, use
Python 3 with Pillow, Node, and the 1K glTF models from Tessera's CC0 model
cache (see `tessera/tools/fetch_models.py`). In the HarborDistrict directory:

    tools=$(mktemp -d)
    npm install --prefix "$tools" --ignore-scripts --no-audit --no-fund meshoptimizer@0.25.0
    NODE_PATH="$tools/node_modules" python3 Tools/pack_street_props.py ~/Developer/tessera/models

The cooker intentionally accepts only these known, static, Y-up glTFs. It
keeps original UVs, samples source AO into vertex colors, and simplifies
geometry using position, normal and texture-coordinate error. Diffuse
JPEGs are copied byte for byte. HPR1 contains one or two consecutive
little-endian meshes: UInt32 vertex and index counts, Float32 XYZ normalXYZ
UV RGBA (48 bytes/vertex), then UInt16 triangle indices. No generated bitmaps.
The bus flag, its pole, pedestal and raised pictogram are original geometry,
sampling the district's CC0 metal_plate_02 photo. Vertex tint separates
the enamel and symbol; the symbol reads from both sides.

## Source and budget

[Poly Haven CC0](https://polyhaven.com/license). Download metadata:
`https://api.polyhaven.com/files/{id}` → glTF, 1k, gltf. All 23 cached
source files matched the provider's MD5s on verification. Diffuse checksums
are pinned in the cooker. The source models are Poly Haven models, not
new scans or original Harbor sculpts.

| Asset | Artist | Near / far triangles per placement |
| --- | --- | ---: |
| [Painted Wooden Bench](https://polyhaven.com/a/painted_wooden_bench) | Kirill Sannikov | 630 / 630 |
| [Metal Trash Can](https://polyhaven.com/a/metal_trash_can), clean variant without loose lid | GurJas Studios | 1,559 / 440 |
| [Utility Box 01](https://polyhaven.com/a/utility_box_01) | James Ray Cock | 1,100 / 270 |
| [Wooden Crate 01](https://polyhaven.com/a/wooden_crate_01) | James Ray Cock | 1,235 / 330 |
| Bus flag, [metal photo](https://polyhaven.com/a/metal_plate_02) | Harbor / Rob Tuytel | 144 / 144 |

All seven props total 7,138 triangles near or 2,474 distant, plus 192 for
one shared contact-shadow mesh. Source geometry and material are shared by
all three crates. Distances are measured from the eye: near to far at 24 m,
back to near at 19 m; beyond 105 m props are culled. Check both oblique
views and the sight line along the sidewalk, not just overhead views.

Keep anchors and world-axis half extents together in `HarborStreetFurnishing`
in `Swift/DistrictDefinition.swift`. The top crate is lifted 0.35 m above
the lower one; it needs no second floor contact. Never extend a footprint
onto the curb bend or through an NPC path. Run `Tests/check-street-props-render.sh`
after changes.
