#!/bin/bash
set -euo pipefail
app=build/HarborChecks/Optimized/Reviews/GrandMeridianReview/review
map=games/harbor-district/data/maps/smena
out="$RUNNER_TEMP/measure"
mkdir -p "$out"
export HARBOR_FIXED_HOUR=12 HUD_SRGB=1
failures=0
trial() {
    local label=$1 omit=$2
    shift 2
    echo "SAMPLE $label cut=${omit:-none}"
    if ! env HARBOR_OMIT="$omit" "$@" "$app" "$map" "$out/$label" > "$out/$label.log" 2>&1; then
        echo "TRIAL_FAILED $label"
        tail -20 "$out/$label.log"
        failures=$((failures+1))
    fi
    grep -E '^(MEM |TEX |TEST |BLANK |ROSTER |SIM |WALK |NAV |GPU_MS |DRIVE |ALIVE |PHOTODIFF |LEDGER( |_(TYPE|SMALL) ))' "$out/$label.log" || true
}
base=city,cars,people
export HUD_TILE_DEPTH=1 CITY_VIEW_METRES=525
for i in 1 2 3; do
    app=build/HarborChecks/Before/Reviews/GrandMeridianReview/review
    trial "old-phys-$i" "$base" HUD_TRIANGLES=1
    trial "old-town-$i" "" HUD_TRIANGLES=1
    app=build/HarborChecks/Optimized/Reviews/GrandMeridianReview/review
    trial "no-hud-$i" "$base,hud"
    trial "direct-$i" "$base" HUD_DIRECT=1
    trial "poly-$i" "$base" HUD_TRIANGLES=1
    trial "town-direct-$i" "" HUD_DIRECT=1
    trial "town-poly-$i" "" HUD_TRIANGLES=1
    for distance in 125 100; do
        trial "range-$distance-$i" "" HUD_TRIANGLES=1 CITY_VIEW_METRES="$distance"
    done
done
trial sim "" SIMULATION_ONLY=1
trial ledger-base "$base" HUD_TRIANGLES=1 HARBOR_LEDGER=1
trial ledger-poly "" HUD_TRIANGLES=1 HARBOR_LEDGER=1
trial ledger-range "" HUD_TRIANGLES=1 HARBOR_LEDGER=1 CITY_VIEW_METRES=100
trial original "" HUD_DIRECT=1 HARBOR_COMPARE_TICKS=1
trial candidate "" HUD_TRIANGLES=1 HARBOR_COMPARE_TICKS=1
cmp "$out/original/run-1/state.bin" "$out/candidate/run-1/state.bin"
echo "TEST equivalent simulation and camera for 240 ticks"
trial map "" HUD_TRIANGLES=1 HUD_MAP=1
trial route "" HUD_TRIANGLES=1 HARBOR_TURNS=1 HARBOR_DRIVE=1 HARBOR_RELOAD=1
trial route-100 "" CITY_VIEW_METRES=100 HUD_TRIANGLES=1 HARBOR_TURNS=1 HARBOR_DRIVE=1 HARBOR_RELOAD=1
test "$failures" = 0
