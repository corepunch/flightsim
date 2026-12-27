#!/bin/bash
set -euo pipefail
app=build/HarborChecks/After/Reviews/GrandMeridianReview/review
map=games/harbor-district/data/maps/smena
out="$RUNNER_TEMP/isolated"
mkdir -p "$out"
export HARBOR_FIXED_HOUR=12 HUD_SRGB=1 HUD_TILE_DEPTH=1 CITY_VIEW_METRES=100
failures=0
trial(){
    local label=$1 omit=$2
    shift 2
    echo "SAMPLE $label"
    if ! env HARBOR_OMIT="$omit" "$@" "$app" "$map" "$out/$label" > "$out/$label.log" 2>&1;then
        echo "TRIAL_FAILED $label"
        tail -10 "$out/$label.log"
        failures=$((failures+1))
        return
    fi
    grep -E '^(COLD |MEM |VM |RAIL phase|LAUNCH |TEST triangles turn-360|ROSTER |SIM |COUNT |ALIVE |DRIVE |PHOTODIFF |GPU_MS |LEDGER( |_(TYPE|SMALL|STACK) )|TEX |SOURCES |STAGE |SHARE |EARLY_|PACKET |SOLID )' "$out/$label.log"
}
trial simulation '' SIMULATION_ONLY=1 QA_STAGES=1
trial fields '' SIMULATION_ONLY=1 QA_PACKET=1 QA_STAGES=1
trial root city,actors,hud QA_BLANK=1 HARBOR_TURNS=1
trial no-hud city,actors,hud QA_BLANK=1 HARBOR_TURNS=1 QA_TRIM=1
export HARBOR_TURNS=1 HUD_TRIANGLES=1
trial hud city,actors QA_BLANK=1
trial roads houses,trees,props,rail,actors
trial houses trees,props,rail,actors
trial props rail,actors
trial rail actors
trial cars people
trial uncompressed '' QA_RAW_ELEVATIONS=1
trial full '' HARBOR_DRIVE=1
trial keep1 '' HARBOR_DRIVE=1 QA_KEEP_PAGES=1
trial keep2 '' HARBOR_DRIVE=1 QA_KEEP_PAGES=1
trial full2 '' HARBOR_DRIVE=1
trial inventory '' HARBOR_LEDGER=1 HARBOR_SOURCES=1
for level in houses rail cars people;do
    case "$level" in
      houses) omit='trees,props,rail,actors';;
      rail) omit='actors';;
      cars) omit='people';;
      people) omit='';;
    esac
    echo "SAMPLE heap-$level"
    env HARBOR_OMIT="$omit" QA_PANORAMA=1 python3 tools/harbor-frame-cost/heap.py "$app" "$map" "$out/heap-$level"
done
test "$failures" = 0
