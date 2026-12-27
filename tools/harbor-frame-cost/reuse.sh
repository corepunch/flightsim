#!/bin/bash
# Matched cold processes. Counters that retain objects run separately.
set -euo pipefail
app=build/HarborChecks/Optimized/Reviews/GrandMeridianReview/review
map=games/harbor-district/data/maps/smena
out="$RUNNER_TEMP/measure"
mkdir -p "$out"
export HARBOR_FIXED_HOUR=12
failures=0
trial() {
    local label=$1 omit=$2
    shift 2
    echo "SAMPLE $label cut=${omit:-none}"
    if ! env HARBOR_OMIT="$omit" "$@" "$app" "$map" "$out/$label" > "$out/$label.log" 2>&1; then
        echo "TRIAL_FAILED $label"
        tail -45 "$out/$label.log"
        failures=$((failures+1))
    fi
    grep -E '^(MEM |SHARE |PHOTODIFF |ALIVE |OWNER |MOUNT |EARLY_|OMIT |ROSTER |SOURCES |GPU_MS |VARIANT |LEDGER( |_(TYPE|SMALL) ))' "$out/$label.log" || true
}
tracks="HARBOR_STOCK_TRACKS_DIR=$RUNNER_TEMP/cooked-stock"
lean=HARBOR_LEAN_RIG=1
lazy=HARBOR_LAZY_VEHICLES=1
facing=CITY_DIRECTIONAL_STREAM=1
all=("$tracks" "$lean" "$lazy" "$facing")
case "$1" in
    count)
        trial sharing "" HARBOR_SHARING=1 HARBOR_CENSUS=1
        trial sharing-typed "" HARBOR_SHARING=1 HARBOR_CENSUS=1 "${all[@]}" ;;
    footprint)
        for i in 1 2 3; do
            trial "control-$i" ""
            trial "lean-$i" "" "$lean"
            trial "lazy-$i" "" "$lazy"
            trial "tracks-$i" "" "$tracks"
            trial "facing-$i" "" "$facing"
            trial "together-$i" "" "${all[@]}"
            trial "base-people-$i" city,cars
            trial "alt-people-$i" city,cars "$tracks" "$lean"
            trial "base-cars-$i" city,people
            trial "alt-cars-$i" city,people "$lazy"
        done ;;
    compare)
        folder="$RUNNER_TEMP/photo"
        mkdir -p "$folder"
        for hour in 12 23; do
            export HARBOR_FIXED_HOUR="$hour"
            opts=(HARBOR_TURNS=1 HARBOR_PHOTO_DIR="$folder")
            trial "original-$hour" "" "${opts[@]}" HARBOR_PHOTO_MODE=control
            trial "repeat-$hour" "" "${opts[@]}" HARBOR_PHOTO_MODE=repeat
            trial "cars-$hour" "" "${opts[@]}" HARBOR_PHOTO_MODE=lazy "$lazy"
            trial "city-$hour" "" "${opts[@]}" HARBOR_PHOTO_MODE=facing "$facing"
            trial "both-$hour" "" "${opts[@]}" HARBOR_PHOTO_MODE=both "$facing" "$lazy"
            trial "people-$hour" "" "${opts[@]}" HARBOR_PHOTO_MODE=people "$tracks" "$lean"
        done ;;
    state)
        trial original "" HARBOR_COMPARE_TICKS=1
        trial candidate "" HARBOR_COMPARE_TICKS=1 "${all[@]}"
        cmp "$out/original/run-1/state.bin" "$out/candidate/run-1/state.bin"
        echo "TEST same 240 world states and camera transforms"
        trial route "" HARBOR_TURNS=1 HARBOR_DRIVE=1 HARBOR_RELOAD=1 "$lazy" "$facing" ;;
    *) exit 2 ;;
esac
test "$failures" = 0
