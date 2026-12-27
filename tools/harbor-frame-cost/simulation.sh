#!/bin/bash
set -eo pipefail
control=build/HarborChecks/Optimized/Reviews/Control/GrandMeridianReview/review
candidate=build/HarborChecks/Optimized/Reviews/GrandMeridianReview/review
map=games/harbor-district/data/maps/smena
out="$RUNNER_TEMP/measure"
photos=$(mktemp -d "$RUNNER_TEMP/test.XXXXXX")
mkdir -p "$out"
trial() {
    local key=$1 app=$2
    shift 2
    echo "SAMPLE $key"
    env HARBOR_FIXED_HOUR=12 "$@" "$app" "$map" "$out/$key" | tee "$out/$key.log"
}
for round in 1 2 3; do
    trial "sim-control-$round" "$control" SIMULATION_ONLY=1
    trial "sim-candidate-$round" "$candidate" SIMULATION_ONLY=1
    cmp "$out/sim-control-$round/state.bin" "$out/sim-candidate-$round/state.bin"
    echo "EXACT 240 physics ticks $round"
done
