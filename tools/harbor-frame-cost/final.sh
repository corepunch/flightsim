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
    grep -E '^(MEM |SHARE |PHOTODIFF |ALIVE |OWNER |MOUNT |EARLY_|OMIT |ROSTER |SOURCES |DRIVE |GPU_MS |VARIANT |LEDGER( |_(TYPE|SMALL) ))' "$out/$label.log" || true
}
after=$app
before=build/HarborChecks/Before/Reviews/GrandMeridianReview/review
lazy=HARBOR_LAZY_VEHICLES=1
facing=CITY_DIRECTIONAL_STREAM=1
packed=CITY_PACKED_BUILDINGS=1
blocks=CITY_BLOCK_ELEVATIONS=1
all=("$lazy" "$facing" "$packed" "$blocks" CITY_DETACHED_MASONRY=1)
case "$1" in
    count)
        for i in 1 2 3; do
            trial "bind-white-$i" "" HARBOR_CENSUS=1 HARBOR_WHITE=1
        done
        trial shared "" HARBOR_SHARING=1 HARBOR_CENSUS=1
        trial shared-lazy "" HARBOR_SHARING=1 HARBOR_CENSUS=1 "$lazy"
        trial ledger-stock "" HARBOR_LEDGER=1 HARBOR_SOURCES=1
        trial ledger-all "" HARBOR_LEDGER=1 HARBOR_SOURCES=1 "${all[@]}" ;;
    footprint)
        for i in 1 2 3; do
            app=$before
            trial "before-$i" ""
            trial "actors-before-$i" city
            app=$after
            trial "after-$i" ""
            trial "actors-after-$i" city
            trial "blocks-$i" "" "$blocks"
            trial "packed-$i" "" "$packed"
            trial "lazy-facing-$i" "" "$lazy" "$facing"
            trial "combined-$i" "" "${all[@]}"
        done ;;
    compare)
        folder="$RUNNER_TEMP/photo"
        mkdir -p "$folder"
        for hour in 12 23; do
            export HARBOR_FIXED_HOUR="$hour"
            opts=(HARBOR_TURNS=1 HARBOR_PHOTO_DIR="$folder")
            app=$before
            trial "original-$hour" "" "${opts[@]}" HARBOR_PHOTO_MODE=control
            app=$after
            trial "new-$hour" "" "${opts[@]}" HARBOR_PHOTO_MODE=new
            trial "blocks-$hour" "" "${opts[@]}" HARBOR_PHOTO_MODE=blocks "$blocks"
            trial "packed-$hour" "" "${opts[@]}" HARBOR_PHOTO_MODE=packed "$packed"
            trial "combined-$hour" "" "${opts[@]}" HARBOR_PHOTO_MODE=combined "${all[@]}"
        done ;;
    state)
        app=$before
        trial original "" HARBOR_COMPARE_TICKS=1
        app=$after
        trial candidate "" HARBOR_COMPARE_TICKS=1
        cmp "$out/original/run-1/state.bin" "$out/candidate/run-1/state.bin"
        echo "TEST same 240 world states and camera transforms"
        trial route "" HARBOR_TURNS=1 HARBOR_DRIVE=1 HARBOR_RELOAD=1 ;;
    *) exit 2 ;;
esac
test "$failures" = 0
