#!/bin/bash
# Matched ground-level views of real work compounds; local QA only.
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
    west-freight-storage -816 1.8 672 -835 1.1 653 \
    south-container-storage -331 1.8 591 -349 1.1 565 \
    quay-workshop-storage -331 1.8 943 -325.5 1.1 971
