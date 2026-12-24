#!/bin/bash
# Native map/mission-clock regression with localized, real cooked cartography.
set -euo pipefail
cd "$(dirname "$0")/../../.."
dir="$(mktemp -d /tmp/harbor-navigation.XXXXXX)"
trap 'rm -rf "$dir"' EXIT
out="${1:-$dir}"
mkdir -p "$out" "$dir/games/harbor-district"
bash games/harbor-district/tests/build-review.sh "$dir" NavigationReview
# The Foundation bundle resolves localized files beside the executable.
ln -s "$PWD/resources/strings" "$dir/strings"
ln -s "$PWD/games/harbor-district/game.json" "$dir/games/harbor-district/game.json"
ln -s "$PWD/games/harbor-district/strings" "$dir/games/harbor-district/strings"
"$dir/review" "$out" "${@:2}"
