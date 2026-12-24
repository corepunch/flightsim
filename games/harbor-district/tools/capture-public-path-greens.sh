#!/bin/bash
# Matched actual public path and both modest planting groups; local QA only.
set -euo pipefail
cd "$(dirname "$0")/../../.."
if [[ $# != 2 ]]; then echo "Usage: $0 MAP_DIRECTORY OUTPUT_DIRECTORY" >&2; exit 2; fi
mkdir -p "$2"
make -j "$(getconf _NPROCESSORS_ONLN)" -f games/harbor-district/tests/Checks.mk review=SurveyReview build/HarborChecks/Reviews/SurveyReview/review
HARBOR_FIXED_HOUR=12 build/HarborChecks/Reviews/SurveyReview/review "$1" --view "$2" \
    old-town-greens-path -465 2.1 68 -465 .9 51 \
    old-town-greens-reverse -465 2.1 42 -465 .9 60 \
    old-town-greens-oblique -478 2.6 56.8 -465 .8 54.5
