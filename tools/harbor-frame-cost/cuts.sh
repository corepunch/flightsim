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
    grep -E '^(MEM |OWNER |MOUNT |EARLY_|OMIT |ROSTER |SOURCES |GPU_MS |VARIANT |LEDGER( |_(TYPE|SMALL) ))' "$out/$label.log" || true
}
case "$1" in
    groups)
        for i in 1 2 3; do
            trial "full-$i" "" HARBOR_CENSUS=1
            for cut in houses roads ground trees props sky rail cars people motions; do
                trial "no-$cut-$i" "$cut" HARBOR_CENSUS=1
            done
            trial "empty-city-$i" city HARBOR_CENSUS=1
            trial "empty-actors-$i" actors HARBOR_CENSUS=1
            trial "bare-$i" city,actors HARBOR_CENSUS=1
            trial "cars-$i" city,people HARBOR_CENSUS=1
            trial "people-$i" city,cars HARBOR_CENSUS=1
            trial "static-people-$i" city,cars,motions HARBOR_CENSUS=1
            trial "no-textures-$i" textures HARBOR_CENSUS=1 HARBOR_WHITE=1
            trial "city-white-$i" actors,textures HARBOR_CENSUS=1 HARBOR_WHITE=1
            trial "actors-white-$i" city,textures HARBOR_CENSUS=1 HARBOR_WHITE=1
            trial "flat-$i" textures HARBOR_CENSUS=1 HARBOR_WHITE=1 HARBOR_VARIANT=flat
            trial "bind-white-$i" "" HARBOR_CENSUS=1 HARBOR_WHITE=1
        done ;;
    sequence)
        for i in 1 2 3; do
            path=houses
            for cut in roads ground trees props sky rail; do
                path="$path,$cut"
                trial "through-$cut-$i" "$path" HARBOR_CENSUS=1
            done
        done ;;
    ledger)
        for cut in full houses roads ground trees props sky rail cars people motions city actors city,people city,cars city,cars,motions city,actors textures actors,textures city,textures; do
            flags=(HARBOR_LEDGER=1 HARBOR_SOURCES=1)
            case "$cut" in *textures) flags+=(HARBOR_WHITE=1);; esac
            label=$cut
            if [[ $cut == full ]]; then cut=""; fi
            trial "ledger-$label" "$cut" "${flags[@]}"
        done ;;
    heap)
        for cut in city,actors city,people city,cars city,cars,motions; do
            echo "SAMPLE heap-$cut"
            HARBOR_OMIT="$cut" HARBOR_SOURCES=1 python3 tools/harbor-frame-cost/heap.py "$app" "$map" "$out/heap-$cut" | tee "$out/heap-$cut.log" || failures=$((failures+1))
        done ;;
    *) exit 2 ;;
esac
test "$failures" = 0
