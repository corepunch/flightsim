#!/bin/bash
# Manual offscreen review. All generated resources stay under build.
set -euo pipefail
cd "$(dirname "$0")/../../.."
dir=build/HarborLineup
game=Games/harbor-district
mkdir -p "$dir"
compiler=$(mktemp -d "$dir/Compiler.XXXXXX")
trap 'rm -rf "$compiler"' EXIT
python3 -B "$game/Tools/Vehicles/cook-vehicles.py" "$dir/Lineup" --lineup
bash "$game/Tests/build-review.sh" "$compiler" VehicleLineup
for mode in Catalog Fleet Wear Buses; do
    "$compiler/review" "$dir/Lineup" "$dir/$mode" "--$(echo "$mode" | tr '[:upper:]' '[:lower:]')"
done
"$compiler/review" "$dir/Lineup" "$dir"
echo "Open $dir/index.html"
