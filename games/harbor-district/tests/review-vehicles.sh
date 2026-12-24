#!/bin/bash
# Manual offscreen review. All generated resources stay under build.
set -euo pipefail
cd "$(dirname "$0")/../../.."
dir=build/HarborLineup
game=games/harbor-district
mkdir -p "$dir"
compiler=$(mktemp -d "$dir/Compiler.XXXXXX")
trap 'rm -rf "$compiler"' EXIT
python3 -B "$game/tools/vehicles/cook-vehicles.py" "$dir/lineup" --lineup
bash "$game/tests/build-review.sh" "$compiler" VehicleLineup
for mode in Catalog Fleet Wear Buses; do
    "$compiler/review" "$dir/lineup" "$dir/$mode" "--$(echo "$mode" | tr '[:upper:]' '[:lower:]')"
done
"$compiler/review" "$dir/lineup" "$dir"
echo "Open $dir/index.html"
