#!/bin/bash
# Actual ambient residents at ordinary work goals, at an explicitly chosen
# morning review hour. No crowd/actor/route override or fabricated arrival.
set -euo pipefail
cd "$(dirname "$0")/../../.."
if [[ $# < 2 || $# > 3 ]]; then
    echo "Usage: $0 MAP_DIRECTORY OUTPUT_DIRECTORY [CANDIDATE_LAYOUT_JSON]" >&2
    exit 2
fi
map="$1"
output="$2"
mkdir -p "$output"
jobs=$(getconf _NPROCESSORS_ONLN) || jobs=1
make -j "$jobs" -f games/harbor-district/tests/Checks.mk review=IndustrialWorkCrowdReview \
   build/HarborChecks/Reviews/IndustrialWorkCrowdReview/review
HARBOR_TEST_MAP="$map" HARBOR_FIXED_HOUR="${HARBOR_FIXED_HOUR:-8}" \
    build/HarborChecks/Reviews/IndustrialWorkCrowdReview/review "$output" "${@:3}"
