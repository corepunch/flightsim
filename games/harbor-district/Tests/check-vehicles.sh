#!/bin/bash
# Validate every actual car spawn. Optional arguments: built Data/Vehicles directories.
set -euo pipefail
cd "$(dirname "$0")/../../.."
dir="$(mktemp -d /tmp/harbor-vehicles.XXXXXX)"
trap 'rm -rf "$dir"' EXIT
base="games/harbor-district"
bash "$base/Tests/build-review.sh" "$dir" CheckPanelPaint
"$dir/review" "$@"
