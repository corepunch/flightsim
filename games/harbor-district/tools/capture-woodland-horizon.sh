#!/bin/bash
# Matched actual Smena cameras. Use the same cooked map with/without only
# woodlandHorizon in layout.json, keeping every playable asset identical.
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
    ash-green-context -955 1.8 58 -981.9 1.35 60 \
    ash-green-close -969 1.8 65 -981.9 1.35 60 \
    briar-green-context -949.814 1.942 -109.515 -975.474 1.607 -116.961 \
    briar-green-close -965.093 1.888 -106.119 -975.474 1.607 -116.961 \
    coast-negative 886 3.8 0 1500 3.8 0 \
    quay-workshop-south -331 1.8 943 -325.5 1.1 971 \
    west-freight-outward -816 1.8 672 -1000 2.0 672
