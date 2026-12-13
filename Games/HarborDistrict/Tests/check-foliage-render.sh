#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
dir="$(mktemp -d /tmp/harbor-foliage.XXXXXX)"
trap 'rm -rf "$dir"' EXIT
base="Games/HarborDistrict"
out="${1:-$dir}"
mkdir -p "$out"
bash "$base/Tests/build-review.sh" "$dir" FoliageReview
"$dir/review" "$out"
