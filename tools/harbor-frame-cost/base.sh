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
    grep -E '^(MEM |TEX |TEST |BLANK |ROSTER |SIM |WALK |NAV |GPU_MS |LEDGER( |_(TYPE|SMALL) ))' "$out/$label.log" || true
}
base=city,cars,people
for i in 1 2 3; do
    trial "sim-$i" "" SIMULATION_ONLY=1
    trial "clear-$i" "" HUD_CONTROL=1 HUD_CLEAR=1 HUD_TILE_DEPTH=1
    trial "scene-$i" "" HUD_CONTROL=1 HUD_TILE_DEPTH=1
    trial "no-hud-$i" "$base,hud" HUD_TILE_DEPTH=1
    trial "overlay-$i" "$base"
    trial "direct-$i" "$base" HUD_DIRECT=1
    trial "surface-$i" "$base" HUD_DIRECT=1 HUD_TILE_DEPTH=1
    trial "cars-$i" city,people HUD_DIRECT=1 HUD_TILE_DEPTH=1
    trial "people-$i" city,cars HUD_DIRECT=1 HUD_TILE_DEPTH=1
done
trial ledger-base "$base,hud" HUD_TILE_DEPTH=1 HARBOR_LEDGER=1
trial ledger-surface "$base" HUD_DIRECT=1 HUD_TILE_DEPTH=1 HARBOR_LEDGER=1
trial ledger-cars city,people HUD_DIRECT=1 HUD_TILE_DEPTH=1 HARBOR_LEDGER=1
trial ledger-people city,cars HUD_DIRECT=1 HUD_TILE_DEPTH=1 HARBOR_LEDGER=1
test "$failures" = 0
