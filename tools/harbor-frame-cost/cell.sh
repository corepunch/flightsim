#!/bin/bash
set -euo pipefail
export HARBOR_FIXED_HOUR=12 HUD_SRGB=1 HUD_TILE_DEPTH=1 HUD_TRIANGLES=1 CITY_VIEW_METRES=100 RAIL_STATIONS=1
app=build/HarborChecks/After/Reviews/GrandMeridianReview/review
map=games/harbor-district/data/maps/smena
dir="$RUNNER_TEMP/cells"
mkdir -p "$dir"
for group in full houses base detail props trees halo full2 props,trees base,detail,halo full3; do
    echo "SAMPLE $group"
    CELL_OMIT="$group" "$app" "$map" "$dir/$group" > "$dir/$group.log" 2>&1 || { tail -30 "$dir/$group.log";exit 1; }
    grep -E '^(CELL |RAIL phase|MEM rail-return|VM rail-return|ROSTER |MEM station-2|VM station-2)' "$dir/$group.log"
done
echo SAMPLE inventory
python3 tools/harbor-frame-cost/cell_heap.py "$app" "$map" "$dir/heap"
