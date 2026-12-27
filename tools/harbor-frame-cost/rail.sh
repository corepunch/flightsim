#!/bin/bash
set -euo pipefail

map=games/harbor-district/data/maps/smena
before=build/HarborChecks/Before/Reviews/GrandMeridianReview/review
after=build/HarborChecks/After/Reviews/GrandMeridianReview/review
out="$RUNNER_TEMP/rail-measure"
mkdir -p "$out"
export HARBOR_FIXED_HOUR=12 HUD_SRGB=1 HUD_TILE_DEPTH=1 HUD_TRIANGLES=1
export CITY_VIEW_METRES=100 RAIL_STATIONS=1
failures=0

trial() {
    local label=$1 app=$2
    shift 2
    if [[ "$app" = "$before" ]]; then cache=BCP1; else cache=BCP2; fi
    cp "$RUNNER_TEMP/$cache.bin" games/harbor-district/data/city-photos.bin
    echo "SAMPLE $label"
    if ! env "$@" "$app" "$map" "$out/$label" > "$out/$label.log" 2>&1; then
        echo "TRIAL_FAILED $label"
        tail -20 "$out/$label.log"
        failures=$((failures+1))
    fi
    grep -E '^(INST |LAUNCH |VM |MEM |SOURCES |TEST |BLANK |ROSTER |SIM |WALK |NAV |GPU_MS |DRIVE |ALIVE |PHOTODIFF |RAIL |LEDGER( |_(TYPE|SMALL) ))' "$out/$label.log" || true
}

# Reverse the order in half the pairs. Each arm starts a fresh process.
paired() {
    local prefix=$1
    shift
    for i in 1 2; do
        if [[ $i = 1 ]]; then
            trial "$prefix-after-$i" "$after" "$@"
            trial "$prefix-before-$i" "$before" "$@"
        else
            trial "$prefix-before-$i" "$before" "$@"
            trial "$prefix-after-$i" "$after" "$@"
        fi
    done
}

paired rail
unset RAIL_STATIONS
paired road HARBOR_TURNS=1 HARBOR_DRIVE=1 HARBOR_RELOAD=1
# Baseline-to-baseline rerender controls the whole-frame comparison.
export RAIL_STATIONS=1
mkdir -p "$out/photos"
trial rail-photos-before "$before" HARBOR_PHOTO_MODE=control HARBOR_PHOTO_DIR="$out/photos"
trial rail-photos-repeat "$before" HARBOR_PHOTO_MODE=repeat HARBOR_PHOTO_DIR="$out/photos"
trial rail-photos-bc7 "$after" QA_RAW_ELEVATIONS=1 HARBOR_PHOTO_MODE=bc7 HARBOR_PHOTO_DIR="$out/photos"
trial rail-photos-after "$after" HARBOR_PHOTO_MODE=test HARBOR_PHOTO_DIR="$out/photos"
# Track resource types and repeat the same route in separate processes.
trial circuits "$after" RAIL_REPEAT=3
unset RAIL_STATIONS

export RAIL_STATIONS=1
export HARBOR_FIXED_HOUR=23
trial night-photos-before "$before" HARBOR_PHOTO_MODE=control HARBOR_PHOTO_DIR="$out/photos"
trial night-photos-repeat "$before" HARBOR_PHOTO_MODE=repeat HARBOR_PHOTO_DIR="$out/photos"
trial night-photos-bc7 "$after" QA_RAW_ELEVATIONS=1 HARBOR_PHOTO_MODE=bc7 HARBOR_PHOTO_DIR="$out/photos"
trial night-photos-after "$after" HARBOR_PHOTO_MODE=test HARBOR_PHOTO_DIR="$out/photos"
for output in "$out"/rail-after-*.log "$out"/road-after-*.log "$out"/night-photos-after.log; do
    grep -q '^INST cover=' "$output"
    grep -q '^INST complete=1' "$output"
    if grep -q '^INST complete=0' "$output"; then exit 1; fi
done
test "$failures" = 0
