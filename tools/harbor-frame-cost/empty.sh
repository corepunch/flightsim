#!/bin/bash
set -euo pipefail
app=build/HarborChecks/Optimized/Reviews/GrandMeridianReview/review
map=games/harbor-district/data/maps/smena
out="$RUNNER_TEMP/measure"
mkdir -p "$out"
sample() {
    local key=$1
    shift
    echo "SAMPLE $key"
    env HARBOR_FIXED_HOUR=12 "$@" "$app" "$map" "$out/$key" | tee "$out/$key.log"
}
case "$1" in
    paired)
        for i in 1 2 3; do
            sample "blank-$i" HARBOR_EMPTY_MODELS=1
            sample "blank-hud-$i" HARBOR_EMPTY_MODELS=1 HARBOR_EMPTY_KEEP_HUD=1
            sample "normal-$i"
            sample "late-$i" HARBOR_VARIANT=shared
            sample "sim-$i" SIMULATION_ONLY=1
        done ;;
    partial)
        for i in 1 2 3; do
            sample "only-actors-$i" HARBOR_EMPTY_MODELS=city
            sample "only-city-$i" HARBOR_EMPTY_MODELS=actors
        done ;;
    trace)
        sample blank-trace HARBOR_EMPTY_MODELS=1 HARBOR_COMPARE_TICKS=1
        sample blank-hud-trace HARBOR_EMPTY_MODELS=1 HARBOR_EMPTY_KEEP_HUD=1 HARBOR_COMPARE_TICKS=1
        sample normal-trace HARBOR_COMPARE_TICKS=1
        for arm in blank blank-hud; do
            cmp "$out/normal-trace/run-1/state.bin" "$out/$arm-trace/run-1/state.bin"
            echo "EXACT $arm 240 interactive ticks and camera poses"
        done ;;
    ledger)
        sample blank-ledger HARBOR_EMPTY_MODELS=1 HARBOR_LEDGER=1 HARBOR_RELOAD=1
        sample blank-hud-ledger HARBOR_EMPTY_MODELS=1 HARBOR_EMPTY_KEEP_HUD=1 HARBOR_LEDGER=1
        sample late-ledger HARBOR_VARIANT=shared HARBOR_LEDGER=1 ;;
    *) exit 2 ;;
esac
