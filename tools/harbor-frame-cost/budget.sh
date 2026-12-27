#!/bin/bash
set -euo pipefail
map=games/harbor-district/data/maps/smena
before=build/HarborChecks/Before/Reviews/GrandMeridianReview/review
after=build/HarborChecks/After/Reviews/GrandMeridianReview/review
out="$RUNNER_TEMP/compare"
mkdir -p "$out/photos"
export HARBOR_FIXED_HOUR=12 HUD_SRGB=1 HUD_TILE_DEPTH=1 CITY_VIEW_METRES=100
failures=0
trial(){
    local label=$1 app=$2
    shift 2
    echo "SAMPLE $label"
    if ! env "$@" "$app" "$map" "$out/$label" > "$out/$label.log" 2>&1;then
        echo "TRIAL_FAILED $label"
        tail -10 "$out/$label.log"
        failures=$((failures+1))
        return
    fi
    grep -E '^(MEM |VM |RAIL phase|LAUNCH |TEST triangles turn-360|ROSTER |SIM |COUNT |ALIVE |DRIVE |PHOTODIFF |GPU_MS |LEDGER( |_(TYPE|SMALL|STACK) )|TEX |SOURCES |STAGE )' "$out/$label.log"
}
n=1
for app in "$after" "$before" "$before" "$after"; do
    trial "sim-$n" "$app" SIMULATION_ONLY=1 QA_STAGES=1
    n=$((n+1))
done
trial root "$after" HARBOR_TURNS=1 HARBOR_OMIT=city,actors,hud QA_BLANK=1
trial no-hud "$after" HARBOR_TURNS=1 HARBOR_OMIT=city,actors,hud QA_BLANK=1 QA_TRIM=1
export HUD_TRIANGLES=1
trial lazy "$after" HARBOR_TURNS=1 HARBOR_LAZY_VEHICLES=1
trial unpooled "$after" HARBOR_TURNS=1 QA_CPU_SOURCE=1
trial raw-elevations "$after" HARBOR_TURNS=1 QA_RAW_ELEVATIONS=1
trial no-motion "$after" HARBOR_TURNS=1 HARBOR_OMIT=motions
trial all "$after" HARBOR_TURNS=1
trial inventory "$after" HARBOR_TURNS=1 HARBOR_LEDGER=1 HARBOR_SOURCES=1
for key in roads houses props rail cars people;do
    case "$key" in
      roads) omit='houses,trees,props,rail,actors';;
      houses) omit='trees,props,rail,actors';;
      props) omit='rail,actors';;
      rail) omit='actors';;
      cars) omit='people';;
      people) omit='';;
    esac
    echo "SAMPLE heap-$key"
    env HARBOR_OMIT="$omit" HARBOR_TURNS=1 QA_PANORAMA=1 python3 tools/harbor-frame-cost/heap.py "$after" "$map" "$out/heap-$key"
done
test "$failures" = 0
