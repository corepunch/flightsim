#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
dir="$(mktemp -d /tmp/harbor-people.XXXXXX)"
trap 'rm -rf "$dir"' EXIT
base="games/harbor-district"
out="${1:-$dir}"
mkdir -p "$out"
bash "$base/tests/build-review.sh" "$dir" PeopleReview
"$dir/review" "$out" "${@:2}"
