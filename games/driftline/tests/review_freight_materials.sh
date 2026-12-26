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
python3 "$tool/review_freight_materials.py" "$out"
