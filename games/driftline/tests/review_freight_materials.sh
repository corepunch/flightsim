#!/bin/bash
set -euo pipefail
test "$#" -eq 2 || { echo "usage: $0 base-commit output-directory" >&2; exit 64; }
cd "$(git rev-parse --show-toplevel)"
base=$(git rev-parse --verify "$1^{commit}")
mkdir -p "$2"; out=$(cd "$2" && pwd)
tool=games/driftline/tests
# Cold native processes actually execute both complete real game routes,
# preserving the previous receiving and loader camera target points.
bash "$tool/review_station_pair.sh" FreightEnvironment freight-material-route.json "$base" "$out" 3
# Retain a stock-only witness for camera or harness work. A material repair
# must compare distinct compiled maps in the actual six staged app bundles.
if git diff --quiet "$base" -- games/driftline/art/station_freight.py; then
    python3 "$tool/review_freight_materials.py" "$out"
else
    python3 "$tool/review_freight_materials.py" "$out" --require-changed-bsp
fi
