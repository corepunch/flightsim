#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/../../.." && pwd)"
game="$root/games/harbor-district"
map="${1:-$game/data/maps/smena}"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/harbor-ride.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
cd "$root"
"$game/tools/quests/cook-quests.sh" "$game/examples/late-shift-ride.js" "$scratch/pack.json" "$map"
uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python --with-requirements plugins/city/tools/city/requirements.txt -- python -B "$game/tests/ride-plan.py" "$map" "$game/maps/Smena.json" "$scratch/pack.json" "$scratch/fixtures.json"
make -s -j4 -f games/harbor-district/tests/Checks.mk review=RideReview build/HarborChecks/Reviews/RideReview/review
HARBOR_TEST_MAP="$map" build/HarborChecks/Reviews/RideReview/review "$scratch/pack.json" "$scratch/fixtures.json"
