#!/bin/bash
# Actual native driver/pedestrian-height QA, not promotional illustrations.
set -euo pipefail
cd "$(dirname "$0")/../../.."
if [[ $# -lt 2 || $# -gt 3 ]]; then
    echo "Usage: $0 MAP_DIRECTORY OUTPUT_DIRECTORY [full|wear]" >&2
    exit 2
fi
map="$1"
output="$2"
mode="${3:-full}"
if [[ "$mode" != full && "$mode" != wear ]]; then exit 2; fi
mkdir -p "$output"
jobs=$(getconf _NPROCESSORS_ONLN) || jobs=1
make -j "$jobs" -f games/harbor-district/tests/Checks.mk review=SurveyReview \
    build/HarborChecks/Reviews/SurveyReview/review
review=build/HarborChecks/Reviews/SurveyReview/review
wear=(
    rich-road 653.84 7.86 -786 651.20 5.94 -767
    working-road -566 2.42 -141.16 -585 .91 -143.80
    port-road -274 1.80 614.88 -255 .25 618.40
)
if [[ "$mode" == wear ]]; then
    HARBOR_FIXED_HOUR=12 "$review" "$map" --view "$output" "${wear[@]}"
else
    HARBOR_FIXED_HOUR=12 "$review" "$map" --view "$output" \
        glen-close -543 8.39 -516 -618 7.34 -489 \
        north-vista 375 18.70 -941 495 13.98 -910 \
        boardwalk-shops 862 1.80 -426 849 1.50 -405 \
        headland 889 1.80 -199 940 1.50 -184 \
        west-freight -790 1.80 672 -830 1.50 672 \
        "${wear[@]}"
fi
