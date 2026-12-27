#!/bin/bash
set -euo pipefail
tests=games/harbor-district/tests
make -j 4 -f "$tests/Checks.mk" root="${HARBOR_BUILD_ROOT:-build/HarborChecks/Optimized}" startup_release=1 \
    review_sources="tools/harbor-frame-cost/FrameCost.m $tests/Fixtures.m $tests/Review.m" \
    prepare-public-interior-review
