#!/bin/bash
# Actual native driver/pedestrian-height QA, not promotional illustrations.
set -euo pipefail
cd "$(dirname "$0")/../../.."
if [[ $# -lt 2 || $# -gt 3 ]]; then
    echo "Usage: $0 MAP_DIRECTORY OUTPUT_DIRECTORY [full|wear|warehouses|ghost-signs|court-greens]" >&2
    exit 2
fi
map="$1"
output="$2"
mode="${3:-full}"
if [[ "$mode" != full && "$mode" != wear && "$mode" != warehouses && "$mode" != ghost-signs && "$mode" != court-greens ]]; then exit 2; fi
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
if [[ "$mode" == court-greens ]]; then
    # Actual road-level camera eyes, fitted clear of original cottages
    # and tree crowns. Include the functioning bulbs and local greens.
    HARBOR_FIXED_HOUR=12 "$review" "$map" --view "$output" \
        ash-junction-oblique -790.000 1.800 49.000 -816.000 1.350 60.000 \
        ash-green-context -955.000 1.800 58.000 -981.900 1.350 60.000 \
        ash-green-close -969.000 1.800 65.000 -981.900 1.350 60.000 \
        briar-junction-oblique -790.000 1.800 -89.000 -818.000 1.350 -78.000 \
        briar-green-context -949.814 1.942 -109.515 -975.474 1.607 -116.961 \
        briar-green-close -965.093 1.888 -106.119 -975.474 1.607 -116.961
elif [[ "$mode" == warehouses ]]; then
    # Matched actual Smena street-level cameras; baseline recorded at 73eece2
    # before the exposed service cladding and composite-panel correction.
    HARBOR_FIXED_HOUR=12 "$review" "$map" --view "$output" \
        bus-wall 625 2.8 628.445 625 4.25 596.4 \
        target-oblique 654 2.8 625 625 4.0 596.4 \
        port-alternate 826 2.8 600 797 4.5 567
elif [[ "$mode" == ghost-signs ]]; then
    # Measured actual Smena sign locations; observers on the open service side.
    HARBOR_FIXED_HOUR=12 "$review" "$map" --view "$output" \
        machine-works 616.984 5.076 615.406 620.984 4.793 596.406 \
        dock-07 825.031 3.082 601.58 806.031 6.199 597.58 \
        atlantic-cargo 420.844 4.775 591.922 401.844 7.553 587.922 \
        south-port-supply -430.406 2.6 784.896 -449.406 2.045 780.896
elif [[ "$mode" == wear ]]; then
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
