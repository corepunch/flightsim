#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
dir="$(mktemp -d /tmp/harbor-mesh-shadows.XXXXXX)"
trap 'rm -rf "$dir"' EXIT
base="games/harbor-district"
out="${1:-$dir}"
mkdir -p "$out"
bash "$base/Tests/build-review.sh" "$dir" ActorShadows
"$dir/review" "$out"
