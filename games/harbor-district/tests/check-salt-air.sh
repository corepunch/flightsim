#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/../../.." && pwd)"
game="$root/games/harbor-district"
map="${1:-$game/data/maps/smena}"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/harbor-salt-air.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
cd "$root"
"$game/tools/quests/cook-quests.sh" "$game/examples/salt-air.js" "$scratch/pack.json" "$map"
python3 -B "$game/tests/salt-air-plan.py" "$map" "$game/maps/Smena.json" "$scratch/pack.json" "$scratch/fixtures.json"
make -s -j4 -f games/harbor-district/tests/Checks.mk review=SaltAirReview build/HarborChecks/Reviews/SaltAirReview/review
HARBOR_TEST_MAP="$map" build/HarborChecks/Reviews/SaltAirReview/review "$scratch/pack.json" "$scratch/fixtures.json"
