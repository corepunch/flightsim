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
authored=HARBOR_STOCK_TRACKS_DIR=
case "$1" in
    count)
        trial stock "" HARBOR_SHARING=1 HARBOR_CENSUS=1
        trial authored "" HARBOR_SHARING=1 HARBOR_CENSUS=1 "$authored"
        dir="$RUNNER_TEMP/partial"
        mkdir -p "$dir"
        cp games/harbor-district/data/people/stock-tracks/walk.skl "$dir/"
        trial partial "" HARBOR_SHARING=1 HARBOR_STOCK_TRACKS_DIR="$dir"
        grep -q '^SHARE people .*typedActors=0 ' "$out/partial.log"
        grep -q '^SHARE people .*typedActors=0 ' "$out/authored.log"
        python3 - "$out/stock.log" <<'PY'
import re,sys
line=next(x for x in open(sys.argv[1]) if x.startswith('SHARE people '))
counts=dict(re.findall(r'(\w+)=(\d+)',line))
assert counts['instances']==counts['typedActors'] and int(counts['typedClips'])>0,counts
print('TEST complete track sets active, incomplete sets fall back')
PY
        ;;
    footprint)
        for i in 1 2 3; do
            trial "source-$i" "" "$authored"
            trial "stock-$i" ""
        done ;;
    compare)
        folder="$RUNNER_TEMP/photo"
        mkdir -p "$folder"
        for hour in 12 23; do
            export HARBOR_FIXED_HOUR="$hour"
            opts=(HARBOR_TURNS=1 HARBOR_PHOTO_DIR="$folder")
            trial "original-$hour" "" "${opts[@]}" HARBOR_PHOTO_MODE=control "$authored"
            trial "stock-$hour" "" "${opts[@]}" HARBOR_PHOTO_MODE=stock
        done
        export HARBOR_FIXED_HOUR=12
        for arm in source stock; do
            echo "SAMPLE heap-$arm"
            if [[ $arm == source ]]; then export HARBOR_STOCK_TRACKS_DIR=""; else unset HARBOR_STOCK_TRACKS_DIR; fi
            HARBOR_SOURCES=1 python3 tools/harbor-frame-cost/heap.py "$app" "$map" "$out/heap-$arm" | tee "$out/heap-$arm.log" || failures=$((failures+1))
        done ;;
    state)
        trial original "" HARBOR_COMPARE_TICKS=1 "$authored"
        trial candidate "" HARBOR_COMPARE_TICKS=1
        cmp "$out/original/run-1/state.bin" "$out/candidate/run-1/state.bin"
        echo "TEST same 240 world states and camera transforms"
        trial route "" HARBOR_TURNS=1 HARBOR_DRIVE=1 HARBOR_RELOAD=1 ;;
    *) exit 2 ;;
esac
test "$failures" = 0
