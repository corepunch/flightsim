#!/bin/bash
# Real M1/Metal original-city checks; write captures outside the source tree.
set -euo pipefail
game=games/harbor-district; mk="$game/tests/Checks.mk"; map="${1:-$game/data/maps/smena}"; out="${2:?pass a scratch directory}"
review=build/HarborChecks/Reviews/ServiceResponseReview/review
mkdir -p "$out/round" "$out/report"
clang -x c -std=c17 -Wall -Wextra -Werror -I "$game/cgame" "$game/cgame/HCityResponse.m" "$game/tests/ServiceContactPolicy.c" -o "$out/check-policy"
"$out/check-policy"
make -j4 -f "$mk" review=ServiceResponseReview "$review" build/HarborChecks/checks
build/HarborChecks/checks --check-metal
# The command-line test is a real HSession. Mirror its tiny shipped string
# bundle explicitly; there is no fallback copy of the label in the verifier.
bundle="$(dirname "$review")/games/harbor-district";mkdir -p "$bundle/strings"
cp "$game/game.json" "$bundle/";cp "$game/strings/en.json" "$bundle/strings/"
export HARBOR_FIXED_HOUR=12 HARBOR_TEST_MAP="$map"
args=(wall 509 254 155.60000610351562 296 10)
"$review" round "$out/round"
HARBOR_RESPONSE_NEGATIVE=unseen "$review" "${args[@]}" 0
HARBOR_RESPONSE_NEGATIVE=coast HARBOR_RESPONSE_COAST_CONTROL=1 "$review" "${args[@]}" 0
"$review" "${args[@]}" 14 "$out/report"
