#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
dir="$(mktemp -d /tmp/harbor-camera.XXXXXX)"
trap 'rm -rf "$dir"' EXIT
base="Games/harbor-district"
bash "$base/Tests/build-review.sh" "$dir" CameraReview
"$dir/review" "$@"
