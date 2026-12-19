#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
dir="$(mktemp -d /tmp/harbor-people.XXXXXX)"
trap 'rm -rf "$dir"' EXIT
base="Games/harbor-district"
out="${1:-$dir}"
mkdir -p "$out"
bash "$base/Tests/build-review.sh" "$dir" PeopleReview
"$dir/review" "$out"
