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
for arm in control reference residency program light rail all; do
    app=$candidate
    mode=candidate
    flags=()
    case "$arm" in
        control) app=$control; mode=control ;;
        reference) flags=(NO_RAIL=1 NO_LIGHT_HEAP=1 NO_PROGRAM=1 NO_DIRECT_IMAGE=1) ;;
        residency) flags=(NO_RAIL=1 NO_LIGHT_HEAP=1 NO_PROGRAM=1) ;;
        program) flags=(NO_RAIL=1 NO_LIGHT_HEAP=1) ;;
        light) flags=(NO_RAIL=1) ;;
        rail) flags=(NO_LIGHT_HEAP=1) ;;
    esac
    trial "$arm" "$app" HARBOR_TURNS=1 HARBOR_PHOTO_MODE="$mode" HARBOR_PHOTO_DIR="$photos" "${flags[@]}"
done
for round in 1 2 3; do
    trial "sim-control-$round" "$control" SIMULATION_ONLY=1
    trial "sim-candidate-$round" "$candidate" SIMULATION_ONLY=1
    cmp "$out/sim-control-$round/state.bin" "$out/sim-candidate-$round/state.bin"
    echo "EXACT 240 physics ticks $round"
done
