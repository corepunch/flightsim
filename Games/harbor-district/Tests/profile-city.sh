#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
base="Games/harbor-district"
dir="$(mktemp -d /tmp/harbor-profile.XXXXXX)"
trap 'rm -rf "$dir"' EXIT
bash "$base/Tests/build-review.sh" "$dir" CityProfile
"$dir/review" "$@"
