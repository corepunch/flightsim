#!/bin/bash
# One verified ts_andromeda palette and a matching private bake for each revision.
set -euo pipefail
test "$#" -eq 5 || { echo "usage: $0 witness route-json base-commit output-directory cold-repeat-count" >&2; exit 64; }
witness=$1; route=$2; repeats=$5
case "$witness" in DepartureEnvironment|ExchangeEnvironment|FreightEnvironment) ;; *) exit 64;; esac
case "$repeats" in 1|2|3) ;; *) exit 64;; esac
cd "$(git rev-parse --show-toplevel)"
base=$(git rev-parse --verify "$3^{commit}")
mkdir -p "$4"; out=$(cd "$4" && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/drift-native-review.XXXXXXXX"); trap 'rm -rf "$tmp"' EXIT
unset DRIFTLINE_LOCAL_CHARACTER_PACK
export PYTHONDONTWRITEBYTECODE=1
tool=games/driftline/tests
target="build/Driftline${witness}Witness/${witness}Witness.app/Contents"
baker=build/DriftlineWitnessModelCache/BakeModels
# Inspect the old revision as data. Never run its build or texture-selection code.
mkdir -p "$tmp/before"
git archive "$base" games/driftline/{art,models/props,textures,maps/drift.json,maps/drift.world.json,data/station-props.json} tools/{art,bsp} | tar -x -C "$tmp/before"
python3 - "$tmp" <<'PYTHON'
import os,sys,shutil
from pathlib import Path
sys.path[:0]=['tools/art','tools/bsp']
import industrial_profile as profile
from patch_grids import plan
tmp=Path(sys.argv[1])
art=profile.prepare()
for version,root in [('after',Path.cwd()),('before',tmp/'before')]:
    if version=='before' and os.getenv('FLIGHT_BEFORE_PRIVATE_ASSET_CACHE'):
        os.environ['FLIGHT_PRIVATE_ASSET_CACHE']=os.environ['FLIGHT_BEFORE_PRIVATE_ASSET_CACHE']
    bsp=profile.verified_drift_world('drift',art,root)
    maps=tmp/version/'games/driftline/maps'
    maps.mkdir(parents=True,exist_ok=True)
    shutil.copyfile(bsp,maps/'drift.bsp')
    grid,_=plan(bsp.read_bytes())
    if not grid:raise ValueError('Missing Drift curve certificate')
    (maps/'drift.q3grid').write_bytes(grid)
PYTHON
make -j2 -f "$tool/Witness.mk" DRIFT_WITNESS="$witness" "$target/MacOS/${witness}Witness" "$baker"
app="$tmp/${witness}Witness.app"; bundle="$app/Contents"; res="$bundle/Resources"; game="$res/games/driftline"
mkdir -p "$bundle/MacOS" "$res"; cp "$target/Info.plist" "$bundle";cp "$target/MacOS/${witness}Witness" "$bundle/MacOS/"
python3 "$tool/stage_witness.py" "$res" --baker "$baker" --cache build/DriftlineWitnessModelCache
python3 "$tool/stage_prop_witness.py" "$res" "$baker" . --runtime-only
for version in before after; do
    mkdir -p "$out/$version"
    cp "$tmp/$version/games/driftline/maps/"drift.{bsp,q3grid} "$game/maps/"
    source_root=.
    if test "$version" = before; then source_root="$tmp/before"; fi
    for path in maps/drift.json data/station-props.json; do
        cp "$source_root/games/driftline/$path" "$game/$path"
    done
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
