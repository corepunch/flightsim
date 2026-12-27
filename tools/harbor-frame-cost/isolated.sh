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
    grep -E '^(MEM |VM |RAIL phase|LAUNCH |TEST triangles turn-360|ROSTER |SIM |COUNT |ALIVE |DRIVE |PHOTODIFF |GPU_MS |LEDGER( |_(TYPE|SMALL|STACK) )|TEX |SOURCES |STAGE |SHARE |EARLY_|PACKET |SOLID )' "$out/$label.log"
}
trial heap-relief '' SIMULATION_ONLY=1 QA_STAGES=1 QA_RELIEF=1
trial fields '' SIMULATION_ONLY=1 QA_STAGES=1 QA_PACKET=1
export HARBOR_TURNS=1 HUD_TRIANGLES=1
for key in hud homes vehicles people city;do
    case "$key" in
      hud) omit='city,actors';;
      homes) omit='sky,ground,roads,trees,props,rail,actors';;
      vehicles) omit='city,people';;
      people) omit='city,cars';;
      city) omit='';;
    esac
    trial "$key" "$omit"
    trial "white-$key" "$omit" HARBOR_WHITE=1
    trial "ledger-$key" "$omit" HARBOR_LEDGER=1 HARBOR_SOURCES=1
done
trial sharing '' HARBOR_SHARING=1
trial reveal '' HARBOR_TURNS=1 HARBOR_DRIVE=1 HARBOR_RELOAD=1
test "$failures" = 0
