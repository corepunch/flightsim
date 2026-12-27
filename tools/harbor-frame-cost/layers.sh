#!/bin/bash
set -euo pipefail
map=games/harbor-district/data/maps/smena
app=build/HarborChecks/After/Reviews/GrandMeridianReview/review
out="$RUNNER_TEMP/layers"
mkdir -p "$out"
export HARBOR_FIXED_HOUR=12 HUD_SRGB=1 HUD_TILE_DEPTH=1 CITY_VIEW_METRES=100
failures=0
run(){
    local label=$1 omit=$2
    shift 2
    echo "SAMPLE $label"
    if ! env HARBOR_OMIT="$omit" "$@" "$app" "$map" "$out/$label" > "$out/$label.log" 2>&1;then
        echo "TRIAL_FAILED $label"
        tail -10 "$out/$label.log"
        failures=$((failures+1))
        return
    fi
    grep -E '^(MEM |VM |RAIL phase|LAUNCH |TEST triangles turn-360|ROSTER |COUNT |STAGE |SIM |ALIVE |DRIVE )' "$out/$label.log"
}
declare -a levels=(metal scene simulation blank hud base sky ground roads houses trees props rail cars people)
measure(){
    local key=$1 n=$2
    case "$key" in
      metal) run "$key-$n" '' QA_CLEAR=1 ;;
      scene) run "$key-$n" '' HUD_CONTROL=1 ;;
      simulation) run "$key-$n" '' SIMULATION_ONLY=1 QA_STAGES=1 ;;
      blank) run "$key-$n" 'city,actors,hud' QA_BLANK=1 HARBOR_TURNS=1 ;;
      hud) run "$key-$n" 'city,actors' QA_BLANK=1 HUD_TRIANGLES=1 HARBOR_TURNS=1 ;;
      *)
        case "$key" in
          base) omit='sky,ground,roads,houses,trees,props,rail,actors';;
          sky) omit='ground,roads,houses,trees,props,rail,actors';;
          ground) omit='roads,houses,trees,props,rail,actors';;
          roads) omit='houses,trees,props,rail,actors';;
          houses) omit='trees,props,rail,actors';;
          trees) omit='props,rail,actors';;
          props) omit='rail,actors';;
          rail) omit='actors';;
          cars) omit='people';;
          people) omit='';;
        esac
        run "$key-$n" "$omit" HUD_TRIANGLES=1 HARBOR_TURNS=1 ;;
    esac
}
for key in "${levels[@]}"; do measure "$key" 1; done
for ((i=${#levels[@]}-1;i>=0;i--)); do measure "${levels[i]}" 2;done
echo 'SAMPLE empty-vmmap'
env HARBOR_OMIT=city,actors,hud HARBOR_TURNS=1 python3 tools/harbor-frame-cost/heap.py "$app" "$map" "$out/heap"
test "$failures" = 0
