#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
dir="$(mktemp -d /tmp/harbor-props.XXXXXX)"
trap 'rm -rf "$dir"' EXIT
base="games/harbor-district"
python3 -B "plugins/city/tests/check-prop-bakes.py"
python3 -B "plugins/city/tools/props/pack_port.py" --check
out="${1:-$dir}"
mkdir -p "$out"
bash "$base/tests/build-review.sh" "$dir" StreetPropsReview
"$dir/review" "$out" "${@:2}"
