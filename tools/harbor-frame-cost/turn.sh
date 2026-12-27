#!/bin/bash
set -euo pipefail
map=games/harbor-district/data/maps/smena
app=build/HarborChecks/After/Reviews/GrandMeridianReview/review
out="$RUNNER_TEMP/turn"
mkdir -p "$out"
export HARBOR_FIXED_HOUR=12 HUD_SRGB=1 HUD_TILE_DEPTH=1 HUD_TRIANGLES=1
export CITY_VIEW_METRES=100 HARBOR_TURNS=1
run(){
    local label=$1
    shift
    echo "SAMPLE $label"
    if ! env "$@" "$app" "$map" "$out/$label" > "$out/$label.log" 2>&1;then
        echo "TRIAL_FAILED $label"
        tail -8 "$out/$label.log"
        return
    fi
    grep -E '^(MEM |VM |RAIL phase|LAUNCH |TEST triangles turn-360|ROSTER |EARLY |TEX |LEDGER( |_(TYPE|STACK|SMALL) )|SOURCES |ALIVE |DRIVE )' "$out/$label.log"
}
run control HARBOR_DRIVE=1
run trim QA_TRIM=1 HARBOR_DRIVE=1
run white HARBOR_WHITE=1
run modifiers HARBOR_VARIANT=plain
run white-plain HARBOR_WHITE=1 HARBOR_VARIANT=plain
run packed CITY_PACKED_BUILDINGS=1
run elevations CITY_BLOCK_ELEVATIONS=1 CITY_DETACHED_MASONRY=1
run nohouses HARBOR_OMIT=houses
run noactors HARBOR_OMIT=actors
run nostreet HARBOR_OMIT=trees,props,roads,ground
run norail HARBOR_OMIT=rail
run trim2 QA_TRIM=1 HARBOR_DRIVE=1
run control2 HARBOR_DRIVE=1
run inventory HARBOR_LEDGER=1 HARBOR_SOURCES=1
echo 'SAMPLE vmmap'
python3 tools/harbor-frame-cost/heap.py "$app" "$map" "$out/heap"
