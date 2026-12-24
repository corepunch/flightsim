#!/bin/bash
# Fixed paired close views fitted to actual packed yard photo surfaces.
# Separate from the wider #105 perimeter-storage review.
set -euo pipefail
cd "$(dirname "$0")/../../.."
if [[ $# != 2 ]]; then echo "Usage: $0 MAP_DIRECTORY OUTPUT_DIRECTORY" >&2; exit 2; fi
mkdir -p "$2"
make -j "$(getconf _NPROCESSORS_ONLN)" -f games/harbor-district/tests/Checks.mk review=SurveyReview build/HarborChecks/Reviews/SurveyReview/review
HARBOR_FIXED_HOUR=12 build/HarborChecks/Reviews/SurveyReview/review "$1" --view "$2" \
    west-freight-door-detail -841.5 3.8 661.5 -842 .6 654 \
    south-container-bay-detail -345 3.8 582 -351 .6 575 \
    quay-workshop-slab-detail -332.5 2.8 966.5 -324 .6 971
