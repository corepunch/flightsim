#!/bin/bash
# Validate every actual car spawn. Optional arguments: built data/vehicles directories.
set -euo pipefail
cd "$(dirname "$0")/../../.."
dir="$(mktemp -d /tmp/harbor-vehicles.XXXXXX)"
trap 'rm -rf "$dir"' EXIT
base="games/harbor-district"
bash "$base/tests/build-review.sh" "$dir" CheckPanelPaint
"$dir/review" "$@"
