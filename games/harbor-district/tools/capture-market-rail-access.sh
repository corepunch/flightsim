#!/bin/bash
# Matched actual visual-only station pilot. Elevated cameras are review
# viewpoints, not proof that the current player can access the stair.
set -euo pipefail
cd "$(dirname "$0")/../../.."
if [[ $# != 2 ]]; then
    echo "Usage: $0 MAP_DIRECTORY OUTPUT_DIRECTORY" >&2
    exit 2
fi
map="$1"
output="$2"
mkdir -p "$output"
jobs=$(getconf _NPROCESSORS_ONLN) || jobs=1
make -j "$jobs" -f games/harbor-district/tests/Checks.mk review=SurveyReview \
    build/HarborChecks/Reviews/SurveyReview/review
HARBOR_FIXED_HOUR=12 build/HarborChecks/Reviews/SurveyReview/review "$map" --view "$output" \
    market-turning-landing -342.2 6.25 -10.2 -331.3 8.4 -8 \
    market-platform -330.4 9.3 -5 -338.1 5.3 -8 \
    central-control -75 1.8 -13.1 -59 4.7 -8
