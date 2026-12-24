#!/bin/bash
# Check runtime street and wall visibility in both districts.
set -euo pipefail
cd "$(dirname "$0")/../../.."
dir="$(mktemp -d /tmp/harbor-street-ao.XXXXXX)"
trap 'rm -rf "$dir"' EXIT
base="games/harbor-district"
out="${1:-$dir}"
mkdir -p "$out"
bash "$base/tests/build-review.sh" "$dir" StreetAOReview
"$dir/review" "$out"
bash "$base/tests/build-review.sh" "$dir" AmbientLightReview
"$dir/review"
