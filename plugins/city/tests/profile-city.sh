#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
base="games/harbor-district"
dir="$(mktemp -d /tmp/harbor-profile.XXXXXX)"
trap 'rm -rf "$dir"' EXIT
bash "$base/tests/build-review.sh" "$dir" CityProfile
"$dir/review" "$@"
