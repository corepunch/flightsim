#!/bin/bash
set -euo pipefail
map=games/harbor-district/data/maps/smena
app=build/HarborChecks/After/Reviews/GrandMeridianReview/review
out="$RUNNER_TEMP/layers"
mkdir -p "$out"
export HARBOR_FIXED_HOUR=12 HUD_SRGB=1 HUD_TILE_DEPTH=1 CITY_VIEW_METRES=100
failures=0
run(){
    local label=$1 omit=$2
    shift 2
    echo "SAMPLE $label"
    if ! env HARBOR_OMIT="$omit" "$@" "$app" "$map" "$out/$label" > "$out/$label.log" 2>&1;then
        echo "TRIAL_FAILED $label"
        tail -10 "$out/$label.log"
        failures=$((failures+1))
        return
    fi
    grep -E '^(CONTACT |PACKET |SOLID |SHARE |ACCESS |GPU_MS |MEM |VM |RAIL phase|LAUNCH |TEST triangles turn-360|ROSTER |COUNT |STAGE |SIM |ALIVE |DRIVE )' "$out/$label.log"
}
ordinal=0
for n in 64 32 16 8 8 16 32 64; do
    run "sim-$n-$((++ordinal))" '' SIMULATION_ONLY=1 QA_CONTACTS=$n
done
export HUD_TRIANGLES=1
run clean-stations '' RAIL_STATIONS=1 RAIL_REPEAT=3 QA_NO_COUNT=1
run census-stations '' RAIL_STATIONS=1 RAIL_REPEAT=3 QA_LINGER=1
run scoped-stations '' RAIL_STATIONS=1 RAIL_REPEAT=3
run clean-stations-2 '' RAIL_STATIONS=1 RAIL_REPEAT=3 QA_NO_COUNT=1
run clean-drive '' HARBOR_TURNS=1 HARBOR_DRIVE=1 HARBOR_RELOAD=1 QA_NO_COUNT=1
export HARBOR_TURNS=1
for n in 1 2;do
    run "hud-$n" city,actors
    run "recipes-$n" city,cars,motions HARBOR_RIG_LIMIT=0
    run "recipes-clips-$n" city,cars HARBOR_RIG_LIMIT=0
    run "bones-$n" city,cars HARBOR_BONES_ONLY=1
    run "people-$n" city,cars
done
run base-cloth city,cars HARBOR_BASE_CLOTH=1
run white-cloth city,cars HARBOR_WHITE_CLOTH=1
run no-clips city,cars,motions
run cars city,people
run lazy-cars city,people HARBOR_LAZY_VEHICLES=1
for level in recipes bones people;do
    echo "SAMPLE heap-$level"
    setup=()
    if [[ "$level" = recipes ]];then setup=(HARBOR_RIG_LIMIT=0);fi
    if [[ "$level" = bones ]];then setup=(HARBOR_BONES_ONLY=1);fi
    env HARBOR_OMIT=city,cars QA_PANORAMA=1 ${setup[@]+"${setup[@]}"} python3 tools/harbor-frame-cost/heap.py "$app" "$map" "$out/heap-$level"
done
test "$failures" = 0
