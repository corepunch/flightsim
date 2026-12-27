#!/bin/bash
set -euo pipefail
export HARBOR_FIXED_HOUR=12 HUD_SRGB=1 HUD_TILE_DEPTH=1 HUD_TRIANGLES=1 CITY_VIEW_METRES=100 RAIL_STATIONS=1
map=games/harbor-district/data/maps/smena
dir="$RUNNER_TEMP/cells"
mkdir -p "$dir"
trial() {
    group=$1
    app=build/HarborChecks/$2/Reviews/GrandMeridianReview/review
    echo "SAMPLE $group"
    "$app" "$map" "$dir/$group" > "$dir/$group.log" 2>&1 || { tail -30 "$dir/$group.log";exit 1; }
    grep -E '^(CELL |INST |RAIL phase|MEM rail-return|VM rail-return|ROSTER |MEM station-2|VM station-2)' "$dir/$group.log"
}
trial before1 Before
trial after1 After
trial after2 After
trial before2 Before
trial before3 Before
trial after3 After
for arm in Before After; do
    echo SAMPLE inventory-$arm
    python3 tools/harbor-frame-cost/cell_heap.py "build/HarborChecks/$arm/Reviews/GrandMeridianReview/review" "$map" "$dir/heap-$arm"
done
INSTANCE_PARITY=1 trial reference After
