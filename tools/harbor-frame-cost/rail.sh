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
    echo "SAMPLE $label"
    if ! env "$@" "$app" "$map" "$out/$label" > "$out/$label.log" 2>&1; then
        echo "TRIAL_FAILED $label"
        tail -20 "$out/$label.log"
        failures=$((failures+1))
    fi
    grep -E '^(MEM |TEX |TEST |BLANK |ROSTER |SIM |WALK |NAV |GPU_MS |DRIVE |ALIVE |PHOTODIFF |RAIL |LEDGER( |_(TYPE|SMALL) ))' "$out/$label.log" || true
}

for i in 1 2 3; do
    trial "rail-before-$i" "$before"
    trial "rail-after-$i" "$after"
done
mkdir -p "$out/photos"
trial rail-photos-before "$before" HARBOR_PHOTO_MODE=control HARBOR_PHOTO_DIR="$out/photos"
trial rail-photos-after "$after" HARBOR_PHOTO_MODE=test HARBOR_PHOTO_DIR="$out/photos"
unset RAIL_STATIONS
trial rail-reference-before "$before" HARBOR_TURNS=1 HARBOR_DRIVE=1 HARBOR_RELOAD=1
trial rail-reference-after "$after" HARBOR_TURNS=1 HARBOR_DRIVE=1 HARBOR_RELOAD=1
test "$failures" = 0
