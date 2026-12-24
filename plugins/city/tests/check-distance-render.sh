#!/bin/bash
# Render actual city geometry with production haze and compare clear-panel contrast.
set -euo pipefail
cd "$(dirname "$0")/../../.."
dir="$(mktemp -d /tmp/harbor-distance.XXXXXX)"
trap 'rm -rf "$dir"' EXIT
out="${1:-$dir}"
mkdir -p "$out"
bash games/harbor-district/tests/build-review.sh "$dir" DistanceReview
"$dir/review" "$out" "${@:2}"
