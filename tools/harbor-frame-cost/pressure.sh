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
    grep -E '^(INST |LAUNCH |VM |MEM |SOURCES |TEST |BLANK |ROSTER |SIM |WALK |NAV |GPU_MS |DRIVE |ALIVE |PHOTODIFF |RAIL |LEDGER( |_(TYPE|SMALL) ))' "$out/$label.log" || true
}

trial release-1 "$after" RAIL_REPEAT=3
trial retain-1 "$after" QA_KEEP_PAGES=1 RAIL_REPEAT=3
trial retain-2 "$after" QA_KEEP_PAGES=1 RAIL_REPEAT=3
trial release-2 "$after" RAIL_REPEAT=3
trial cpu-1 "$after" RAIL_REPEAT=3 QA_CPU_RAIL=1
trial cpu-2 "$after" RAIL_REPEAT=3 QA_CPU_RAIL=1
trial extended "$after" RAIL_REPEAT=10
trial night "$after" HARBOR_FIXED_HOUR=23 RAIL_REPEAT=3
test "$failures" = 0
for name in release-1 release-2 retain-1 retain-2 night extended;do
    grep -q '^INST cover=360' "$out/$name.log"
    grep -q '^INST complete=1' "$out/$name.log"
    if grep -q '^INST complete=0' "$out/$name.log"; then exit 1; fi
done
for name in cpu-1 cpu-2; do
    if grep -q '^INST ' "$out/$name.log"; then exit 1; fi
done
for name in release-1 release-2 night extended; do
    awk '/^VM / {split($3,info,"="); if(info[2]+0>300000000) exit 1}' "$out/$name.log"
done
