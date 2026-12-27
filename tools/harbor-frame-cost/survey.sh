#!/bin/bash
set -euo pipefail
app=build/HarborChecks/Optimized/Reviews/GrandMeridianReview/review
old=build/HarborChecks/Before/Reviews/GrandMeridianReview/review
map=games/harbor-district/data/maps/smena
out="$RUNNER_TEMP/measure"
mkdir -p "$out"
export HARBOR_FIXED_HOUR=12 HUD_SRGB=1
failures=0
trial() {
    local label=$1 omit=$2
    shift 2
    echo "SAMPLE $label cut=${omit:-none}"
    if ! env HARBOR_OMIT="$omit" "$@" "$binary" "$map" "$out/$label" > "$out/$label.log" 2>&1; then
        echo "TRIAL_FAILED $label"
        tail -20 "$out/$label.log"
        failures=$((failures+1))
    fi
    grep -E '^(MEM |TEX |TEST |BLANK |ROSTER |SIM |WALK |NAV |GPU_MS |LEDGER( |_(TYPE|SMALL) ))' "$out/$label.log" || true
}
base=city,cars,people
export HUD_TILE_DEPTH=1 HARBOR_FIXTURES=1
for i in 1 2 3; do
    binary=$old
    trial "previous-$i" "$base" HUD_DIRECT=1
    trial "full-before-$i" "" HUD_DIRECT=1
    binary=$app
    trial "current-$i" "$base" HUD_DIRECT=1
    trial "full-now-$i" "" HUD_DIRECT=1
    trial "no-shadow-$i" "$base" HUD_DIRECT=1 HUD_NO_SHADOW=1
    trial "only-world-$i" "$base,hud" HUD_NO_SHADOW=1
done
trial ledger-normal "$base" HUD_DIRECT=1 HARBOR_LEDGER=1
trial ledger-shadowless "$base" HUD_DIRECT=1 HUD_NO_SHADOW=1 HARBOR_LEDGER=1
trial ledger-full "" HUD_DIRECT=1 HARBOR_LEDGER=1
test "$failures" = 0
