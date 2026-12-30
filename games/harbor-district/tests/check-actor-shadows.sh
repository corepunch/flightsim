#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
repo="$PWD"
dir="$(mktemp -d /tmp/harbor-actor-volumes.XXXXXX)"
trap 'rm -rf "$dir"' EXIT
base="games/harbor-district"
out="${1:-$dir}"
mkdir -p "$out" "$dir/build"
resources="${display_resources:-$repo/build/HarborDistrict.app/Contents/Resources}"
export HARBOR_TEST_MAP="${HARBOR_TEST_MAP:-$repo/$base/data/maps/smena}"
if [[ ! -s "$resources/city/$(basename "$HARBOR_TEST_MAP")/City.metallib" ]]; then
    echo "Native actor-shadow checks require City.metallib. Run GAME=harbor-district ./build.sh first." >&2
    exit 1
fi
ln -s "$resources/city" "$dir/build/city"
ln -s "$repo/LocalCharacterPacks" "$dir/LocalCharacterPacks"
bash "$base/tests/build-review.sh" "$dir/build" ActorShadows
HARBOR_FIXED_HOUR=12 HARBOR_FIXED_WEATHER=clear "$dir/build/review" "$out"
