#!/bin/bash
set -euo pipefail
control=build/HarborChecks/Optimized/Reviews/Control/GrandMeridianReview/review
candidate=build/HarborChecks/Optimized/Reviews/GrandMeridianReview/review
map=games/harbor-district/data/maps/smena
out="$RUNNER_TEMP/measure"
photos=$(mktemp -d "$RUNNER_TEMP/photos.XXXXXX")
mkdir -p "$out"

sample() {
    local key=$1 arm=$2 executable=$3
    shift 3
    echo "SAMPLE $key arm=$arm"
    env HARBOR_FIXED_HOUR=12 "$@" "$executable" "$map" "$out/$key" | tee "$out/$key.log"
}

for round in 1 2 3; do
    sample "control-$round" control "$control"
    sample "candidate-$round" candidate "$candidate"
done
sample control-turns control "$control" HARBOR_TURNS=1 HARBOR_DRIVE=1 HARBOR_RELOAD=1
sample candidate-turns candidate "$candidate" HARBOR_TURNS=1 HARBOR_DRIVE=1 HARBOR_RELOAD=1
sample control-ledger control "$control" HARBOR_LEDGER=1 HARBOR_SOURCES=1 HARBOR_TURNS=1
sample candidate-ledger candidate "$candidate" HARBOR_LEDGER=1 HARBOR_SOURCES=1 HARBOR_TURNS=1

grep -Eq '^MESH_PROGRAM_NODES [1-9]' "$out/candidate-ledger.log"
grep -q '^MESH_PROGRAM_NODES 0$' "$out/control-ledger.log"
for hour in 12 0; do
    for arm in control candidate; do
        executable=$control
        [[ $arm != candidate ]] || executable=$candidate
        echo "PHOTO arm=$arm hour=$hour"
        env HARBOR_FIXED_HOUR="$hour" HARBOR_TURNS=1 HARBOR_PHOTO_MODE="$arm" HARBOR_PHOTO_DIR="$photos" \
            "$executable" "$map" "$out/photo-$arm-$hour" | tee "$out/photo-$arm-$hour.log"
    done
done
if [[ $(find "$out" -name 'photo-candidate-*.log' -type f | wc -l | tr -d ' ') != 2 ]] || \
   [[ $(grep -c '^PHOTODIFF candidate ' "$out"/photo-candidate-*.log | awk -F: '{s+=$NF} END {print s+0}') != 8 ]]; then
    echo 'Expected eight day/night four-view photo comparisons' >&2
    exit 1
fi
rm -rf "$photos"
