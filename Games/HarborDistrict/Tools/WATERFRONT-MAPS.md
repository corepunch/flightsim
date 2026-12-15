# Repeatable waterfront maps

Run from the repository root. The Harbor plan uses the same World as the
game, including procedural placements. The comparison adds the two PC
beach piers at the same scale. Only the comparison needs local game data.

## Refresh Harbor

```sh
make -f Games/HarborDistrict/Tests/Checks.mk map
```

Open `build/HarborChecks/harbor.svg`. Select **Two cells** in a browser
or open `build/HarborChecks/harbor-overview.svg` in a static viewer.
The highlighted line comes from the shortest path between the port and
bluff junctions in the two navigation files. Its length is measured along the
graph centerlines. The dashed seam separates cells 27 and 28.
The two detail panels in the core view show the launch
and liner decks at a common magnification. [HarborMap.swift](HarborMap.swift)
exports the current lots, berths, beach planting, props, pier footprints
and shorelines to `build/HarborChecks/harbor.json`. [draw_waterfront.py](draw_waterfront.py)
reads that snapshot and [roads.json](../Data/roads.json) each run. After
editing the [road generator](../STREETS.md), regenerate the streets, placements and traffic cells together.
Changes to placements in Fleet.swift and Coast.swift need no manual tracing.

## Reproduce the reference from the PC EU disc

Use a local installation with lowercase `data/info.zon`, the IDE and IPL
directories under `data/maps` and `models/gta3.img`, or run the following
subshell with `unar`, `unshield` and about 4 GB of free scratch space.
The subshell cleans up the extracted cabinets and model archive on exit.
Keep the review files outside game resources.

```sh
(
  set -eu
  iso="$HOME/Downloads/Grand Theft Auto San Andreas/Grand Theft Auto - San Andreas EU.iso"
  work="$(mktemp -d /private/tmp/sa-waterfront-map.XXXXXX)"
  trap 'rm -rf "$work"' EXIT
  unar -D -q -o "$work" "$iso" data1.cab data1.hdr data2.cab data3.cab data4.cab
  mkdir "$work/game"
  unshield -L -R -d "$work/game" x "$work/data1.cab" '*.ide' '*.ipl' info.zon gta3.img
  python3 -B Games/HarborDistrict/Tools/san-andreas-waterfront-map.py \
    "$work/game" build/HarborChecks/santa-maria-verona.csv \
    --map-json build/HarborChecks/santa-maria-verona.map.json
)
```

With a game installation, run just the Python command with the installation
root as the first argument. Reuse the resulting JSON for every subsequent
Harbor edit.

```sh
make -f Games/HarborDistrict/Tests/Checks.mk map \
  reference=build/HarborChecks/santa-maria-verona.map.json
```

Open `build/HarborChecks/pier-comparison.svg`. Its three panels are equal
in size and use 1.12 SVG units per metre. The two PC panels show the
projected decks and placement origins. They omit the PC terrain and street
meshes. Grey points record other primary objects, including origins of
large meshes. Empty space does not establish a water boundary.

## How to verify a comparison

1. Resolve IDE model IDs, then read text IPL instances and every streamed
   IPL in the IMG directory. Sectors are 2,048 bytes. Each binary instance
   takes 40 bytes. A linked distant model points into the text file for the
   same base group. Exclude these targets, named LOD models and nonzero
   interiors. Check the source file and zero-based instance number in the CSV.
2. Select by placement origin inside the SMB and VERO volumes in info.zon.
   The CSV preserves world X, Y and Z. For a north-up sheet use X and −Y
   for San Andreas and X and Z for Harbor. Both are in metres.
3. Match symbols with the [model ID table](san-andreas-waterfront-map.py).
   Keep model variants separate from placements, and count a model with
   multiple detail levels only once. The verified PC EU export has 438
   Santa Maria and 732 Verona placements, including 1,140 streamed and 30
   text records. The seven symbol groups total 429 marks.
4. [pier_surfaces.py](pier_surfaces.py) projects upward DFF triangles from
   six static, unrotated pier models. For each symbol, interpolate surface
   height under its origin. Allow 0.5 m below to 7 m above for prop pivots.
   This rejects a street lamp below the elevated Santa Maria approach.
   Verify the [deck counts](WATERFRONT.md) separately from the district
   totals. Santa Maria has 64 selected deck marks and Verona has 87.
5. Check scale bars, bridge ends, open boarding aisles and both pier details.
   Harbor uses its authored pier footprints. A ring on the sand belongs
   to the approach. Verify collision and rendered contact independently
   with the [Harbor checks](../README.md).

To study another district, update the zone codes, ID table and crop centres.
Check each additional model's IPL rotation and RenderWare frame before using
its projected faces. The deck helper only handles the six verified models.
Static placements omit script spawns and details merged into a larger mesh.
These measurements come from the PC disc. PS2-era geometry budgets guide
the original Harbor art. Never package the reference game files.
