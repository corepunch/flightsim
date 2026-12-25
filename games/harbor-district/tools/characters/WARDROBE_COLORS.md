# Resident wardrobe colors

The original civilian body packages, face/hair/skin/shoe artwork, rig, weights, movements, and authenticated bench clips remain unchanged. Appearance class zero is the existing original material. Each of the 11 authored civilian identities has three additional *clothing-only* colorways: 44 distinguishable material classes in total, not 44 body or motion copies.

`data/people/wardrobe-colors/` holds one 256×256 alpha mask per 256×256 runtime pedestrian Body.jpg atlas and a small palette manifest. The manifest binds the masks to the exact original archive and Body.jpg hashes. The generator is `tools/characters/make_wardrobe_dyes.py`; a real body/atlas revision requires reassessing and regenerating the corresponding mask and its hash. Do not copy the full body packages into variants. The shader uses the native USD-imported top-origin atlas coordinate, preserves the original shaded fabric detail, and explicitly excludes the head, skin and shoes regardless of filtering/mip level. All three colors share the original geometry, skin and diffuse image. A missing optional recipe falls back to original artwork.

The resident base choice is the original source's first spatial preference, used for a genuinely unassigned ambient identity. An existing assigned appearance in the live population cache is retained. The campaign checkpoint already stores authored mission contacts rather than ambient appearance draws; no save format changes or reroll of authored contacts. A cold load or later admission of the same original surveyed origin uses the same base and clothing class independent of observer order.

The reviewed durable `residentClothColors` field in the source city plan stores millimetre-survey addresses, not transient graph indices or a camera. `plugins/city/tools/city/traffic/resident_colors.py` compiles this into validated two-bit classes aligned with the actual logical resident list. Re-indexed original origins retain their classes; an unseen origin gets a deterministic spatial fallback. Private appended transit waiting bays do not create residents. Unknown/stale optional layout stamps use the same spatial fallback; they must never remove a real resident, route, or unmodified population. No census, trained contact model, test camera or raw original assets are bundled in the source table.

## Review

- `tests/check-resident-colors.py`: graph re-index, durable address and stale/invalid input invariants.
- `tests/check-wardrobe.py`: original full body/rig/vehicle/bench inventory plus exact source archive/atlas binding and nested alpha-mask/palette inventory.
- `WardrobeDyeReview` and `tests/check-wardrobe-dyes-native.py`: actual SceneKit UV orientation, stock-recipe repeat, no protected-pixel changes, real visible clothing color contrast.
- `ClothReloadReview`: original campaign checkpoint round trip and a real ambient population leave/re-admission from the same world, with the original authored save bytes unchanged.
- `ClothWorldReview` and `tests/compare-cloth-world.py`: actual frozen original and predeclared prospective native city scenarios, equal physical motion, vehicle, ID, activity and local contact gates, no cherry-picked visual camera or actor. Keep any failing local result; do not trade one obvious clone cluster for an improved city average.

### Atlas and source ownership

The stock player ships one 512×512 body map. Each of the eleven stock
pedestrians ships one 256×256 body map plus its existing 256×256 dye mask.
Shoes and faces are chart regions, not separate textures. These packages
are independent of an explicitly selected owner-local character pack.

The original 512×512 pedestrian JPEGs live individually on the private
character texture shelf as `<appearance>-body-512.jpg`. Download them
to one authoring directory; the runtime never reads that directory. Run
`stock_atlases.py MASTERS data/people EMPTY_OUTPUT` with Pillow 12.0.0 to
replay the approved packages from those masters and the shipped geometry.
The output retains the exact single mesh, skin, UV coordinates, material
binding and 64-byte USDZ member alignment. `stock-atlas-sources.json`
pairs source and runtime SHA-256 values. A changed input is rejected.
Regenerate the dye material records with `make_wardrobe_dyes.py --people
RUNTIME_PEOPLE --masters MASTERS --out EMPTY_OUTPUT`. Masks are computed
from the actual masters and retain their original bytes; archive pins
in both the dye and bench-motion records identify the shipped packages.
