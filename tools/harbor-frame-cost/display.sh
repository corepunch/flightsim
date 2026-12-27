#!/bin/bash
set -euo pipefail
app=build/HarborChecks/Optimized/Reviews/GrandMeridianReview/review
map=games/harbor-district/data/maps/smena
out="$RUNNER_TEMP/measure"
mkdir -p "$out" "$RUNNER_TEMP/photo"
export HARBOR_FIXED_HOUR=12 HUD_SRGB=1
failures=0
trial() {
    local label=$1
    shift
    echo "SAMPLE $label"
    if ! env "$@" "$app" "$map" "$out/$label" > "$out/$label.log" 2>&1; then
        echo "TRIAL_FAILED $label"
        tail -20 "$out/$label.log"
        failures=$((failures+1))
    fi
    grep -E '^(TEST |TEX |MEM |SHARE |PHOTODIFF |ALIVE |ROSTER |DRIVE |GPU_MS |LEDGER( |_(TYPE|SMALL) ))' "$out/$label.log" || true
}
case "$1" in
    footprint)
        for i in 1 2 3; do
            trial "clear-$i" HUD_CONTROL=1 HUD_CLEAR=1
            trial "scene-$i" HUD_CONTROL=1
            trial "overlay-$i"
            trial "direct-$i" HUD_DIRECT=1
            trial "surface-$i" HUD_DIRECT=1 HUD_TILE_DEPTH=1
        done
        trial ledger-overlay HARBOR_LEDGER=1
        trial ledger-surface HARBOR_LEDGER=1 HUD_DIRECT=1 HUD_TILE_DEPTH=1 HARBOR_SHARING=1 ;;
    compare)
        for hour in 12 23; do
            export HARBOR_FIXED_HOUR=$hour
            opts=(HUD_MAP=1 HARBOR_PHOTO_DIR="$RUNNER_TEMP/photo")
            trial "ref-$hour" "${opts[@]}" HARBOR_PHOTO_MODE=control
            trial "direct-map-$hour" "${opts[@]}" HUD_DIRECT=1 HUD_TILE_DEPTH=1 HARBOR_PHOTO_MODE=direct
            trial "recover-$hour" "${opts[@]}" HUD_DIRECT=1 HUD_RECOVER=1 HARBOR_PHOTO_MODE=recover
        done ;;
    state)
        trial original HARBOR_COMPARE_TICKS=1
        trial candidate HUD_DIRECT=1 HUD_TILE_DEPTH=1 HARBOR_COMPARE_TICKS=1
        cmp "$out/original/run-1/state.bin" "$out/candidate/run-1/state.bin"
        echo "TEST same 240 world states and camera transforms"
        trial route HUD_DIRECT=1 HUD_TILE_DEPTH=1 HARBOR_TURNS=1 HARBOR_DRIVE=1 HARBOR_RELOAD=1 ;;
    *) exit 2 ;;
esac
test "$failures" = 0
