#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
dir="$(mktemp -d /tmp/harbor-camera.XXXXXX)"
trap 'rm -rf "$dir"' EXIT
base="games/harbor-district"
bash "$base/tests/build-review.sh" "$dir" StreetMeshReview
"$dir/review"
bash "$base/tests/build-review.sh" "$dir" CameraReview
"$dir/review" "$@"
