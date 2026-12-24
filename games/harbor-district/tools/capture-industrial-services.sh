#!/bin/bash
# Fixed matched views of three actual support offices and their freight gates.
set -euo pipefail
cd "$(dirname "$0")/../../.."
if [[ $# != 2 ]]; then echo "Usage: $0 MAP_DIRECTORY OUTPUT_DIRECTORY" >&2; exit 2; fi
mkdir -p "$2"
make -j "$(getconf _NPROCESSORS_ONLN)" -f games/harbor-district/tests/Checks.mk review=SurveyReview build/HarborChecks/Reviews/SurveyReview/review
HARBOR_FIXED_HOUR=12 build/HarborChecks/Reviews/SurveyReview/review "$1" --view "$2" \
    slip-dispatch -409 2.2 684 -429 1.8 701 \
    south-dispatch -286 2.2 620 -304 1.8 600 \
    west-plant-control -532 2.2 620 -508 1.8 600
