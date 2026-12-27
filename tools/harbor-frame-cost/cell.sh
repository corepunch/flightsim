#!/bin/bash
set -euo pipefail
export HARBOR_FIXED_HOUR=12 HUD_SRGB=1 HUD_TILE_DEPTH=1 HUD_TRIANGLES=1 CITY_VIEW_METRES=100 RAIL_STATIONS=1
app=build/HarborChecks/After/Reviews/GrandMeridianReview/review
map=games/harbor-district/data/maps/smena
dir="$RUNNER_TEMP/cells"
mkdir -p "$dir"
trial() {
    group=$1
    shift
    echo "SAMPLE $group"
    env "$@" "$app" "$map" "$dir/$group" > "$dir/$group.log" 2>&1 || { tail -30 "$dir/$group.log";exit 1; }
    grep -E '^(CELL (start|end)|PHOTO |RAIL phase|MEM rail-return|VM rail-return|ROSTER |MEM station-2|VM station-2)' "$dir/$group.log"
}
trial full PHOTO_BUDGET=1
trial elevations PHOTO_SKIP=elevation
trial swatches PHOTO_SKIP=piers,masonry
trial urls PHOTO_SKIP=fitted,bays,panels
trial direct DIRECT_URL=1 PHOTO_BUDGET=1
trial detached CITY_DETACHED_MASONRY=1
trial blocks CITY_BLOCK_ELEVATIONS=1
trial both DIRECT_URL=1 CITY_BLOCK_ELEVATIONS=1 CITY_DETACHED_MASONRY=1
trial full2
echo SAMPLE inventory
DIRECT_URL=1 CITY_BLOCK_ELEVATIONS=1 CITY_DETACHED_MASONRY=1 python3 tools/harbor-frame-cost/cell_heap.py "$app" "$map" "$dir/heap"
