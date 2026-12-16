#!/bin/bash
# Manual offscreen review. All generated resources stay under build.
set -euo pipefail
cd "$(dirname "$0")/../../.."
dir=build/HarborLineup
game=Games/HarborDistrict
mkdir -p "$dir"
python3 -B "$game/Tools/cook-panel-sedan.py" "$dir/Models" --lineup
bash "$game/Tests/build-review.sh" "$dir" VehicleLineup
for mode in Catalog Fleet Wear; do
    "$dir/review" "$dir/Models" "$dir/$mode" "--$(echo "$mode" | tr '[:upper:]' '[:lower:]')"
done
"$dir/review" "$dir/Models" "$dir"
echo "Open $dir/index.html"
