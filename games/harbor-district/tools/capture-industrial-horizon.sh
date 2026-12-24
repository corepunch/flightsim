#!/bin/bash
# Matched actual boundary views; caller supplies baseline or candidate map.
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
    quay-workshop-south -331 1.8 943 -325.5 1.1 971 \
    west-freight-outward -816 1.8 672 -1000 2.0 672 \
    coast-negative 886 3.8 0 1500 3.8 0
