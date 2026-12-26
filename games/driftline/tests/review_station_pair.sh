#!/bin/bash
# Same production runtime, exact per-revision public BSP/curve certificate,
# gameplay/catalog and compiled material inputs, fresh cold native processes.
set -euo pipefail
test "$#" -eq 5 || { echo "usage: $0 witness route-json base-commit output-directory cold-repeat-count" >&2; exit 64; }
witness=$1; route=$2; repeats=$5
case "$witness" in DepartureEnvironment|ExchangeEnvironment|FreightEnvironment) ;; *) exit 64;; esac
case "$repeats" in 1|2|3) ;; *) exit 64;; esac
cd "$(git rev-parse --show-toplevel)"
base=$(git rev-parse --verify "$3^{commit}")
mkdir -p "$4"; out=$(cd "$4" && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/drift-native-review.XXXXXXXX"); trap 'rm -rf "$tmp"' EXIT
unset FLIGHT_PRIVATE_DEVELOPMENT FLIGHT_PRIVATE_ASSET_CACHE FLIGHT_ANDROMEDA_SOURCE DRIFTLINE_LOCAL_CHARACTER_PACK
export FLIGHT_SURFACE_PROFILE=cc0 PYTHONDONTWRITEBYTECODE=1
tool=games/driftline/tests
target="build/Driftline${witness}Witness/${witness}Witness.app/Contents"
baker=build/DriftlineWitnessModelCache/BakeModels
make -j2 -f "$tool/Witness.mk" DRIFT_WITNESS="$witness" "$target/MacOS/${witness}Witness" "$baker"
app="$tmp/${witness}Witness.app"; bundle="$app/Contents"; res="$bundle/Resources"; game="$res/games/driftline"
mkdir -p "$bundle/MacOS" "$res"; cp "$target/Info.plist" "$bundle";cp "$target/MacOS/${witness}Witness" "$bundle/MacOS/"
python3 "$tool/stage_witness.py" "$res" --baker "$baker" --cache build/DriftlineWitnessModelCache
python3 "$tool/stage_prop_witness.py" "$res" "$baker" . --runtime-only
python3 tools/art/stage_industrial_surfaces.py --dest "$res/industrial-surfaces"
git show "$base:resources/industrial-surfaces/provenance.json" >"$tmp/before-provenance.json"
cmp "$tmp/before-provenance.json" "$res/industrial-surfaces/provenance.json"
for version in before after; do
    mkdir -p "$out/$version"
    for path in maps/drift.bsp maps/drift.q3grid maps/drift.json data/station-props.json; do
        if test "$version" = before; then git show "$base:games/driftline/$path" >"$game/$path"
        else cp "games/driftline/$path" "$game/$path"; fi
    done
    if test "$version" = before; then git show "$base:resources/industrial-surfaces/materials.json" >"$res/industrial-surfaces/materials.json"
    else cp resources/industrial-surfaces/materials.json "$res/industrial-surfaces/materials.json"; fi
    codesign -f -s - "$app"; codesign --verify "$app"
    for ((i=0;i<repeats;i++)); do
        destination="$out/$version"
        if test "$repeats" != 1; then destination="$destination/repeat-$i"; fi
        mkdir -p "$destination"
        (cd "$res" && shasum -a 256 games/driftline/maps/drift.bsp games/driftline/maps/drift.q3grid games/driftline/maps/drift.json games/driftline/data/station-props.json industrial-surfaces/materials.json) >"$destination/sources.sha256"
        "$bundle/MacOS/${witness}Witness" "$tool/$route" "$destination"
        touch "$destination/native.complete"
    done
done
