#!/bin/bash
# Test the production cooker/decoder on a flat lot row and a 9% hillside.
# Pass --capture and an output path to keep Metal renders of actual generated meshes.
set -euo pipefail
cd "$(dirname "$0")/../../.."
fixture="$(mktemp -d "${TMPDIR:-/tmp}/harbor-residential.XXXXXX")"
trap 'rm -rf "$fixture"' EXIT
runner=(uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements plugins/city/tools/city/requirements.txt -- python -B)
review=build/HarborChecks/Reviews/ResidentialReview/review
make -j4 -f games/harbor-district/tests/Checks.mk review=ResidentialReview "$review"
if [[ $# -eq 0 ]]; then
    "${runner[@]}" plugins/city/tests/cook-residential.py "$fixture/flat"
    "$review" "$fixture/flat"
elif [[ $# -eq 2 && "$1" == "--capture" ]]; then
    "${runner[@]}" plugins/city/tests/cook-residential.py "$2"
    "$review" "$2" --capture
else
    echo "usage: $0 [--capture OUTPUT_DIR]" >&2; exit 2
fi
"${runner[@]}" plugins/city/tests/cook-residential.py "$fixture/slope" --slope
"$review" "$fixture/slope"
