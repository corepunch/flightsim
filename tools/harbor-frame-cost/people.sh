#!/bin/bash
# Matched cold processes. Counters that retain objects run separately.
set -euo pipefail
app=build/HarborChecks/Optimized/Reviews/GrandMeridianReview/review
map=games/harbor-district/data/maps/smena
out="$RUNNER_TEMP/measure"
mkdir -p "$out"
export HARBOR_FIXED_HOUR=12
failures=0
trial() {
    local label=$1 omit=$2
    shift 2
    echo "SAMPLE $label cut=${omit:-none}"
    if ! env HARBOR_OMIT="$omit" "$@" "$app" "$map" "$out/$label" > "$out/$label.log" 2>&1; then
        echo "TRIAL_FAILED $label"
        tail -45 "$out/$label.log"
        failures=$((failures+1))
    fi
    grep -E '^(TEX |MEM |SHARE |PHOTODIFF |ALIVE |OWNER |MOUNT |EARLY_|OMIT |ROSTER |SOURCES |DRIVE |GPU_MS |VARIANT |LEDGER( |_(TYPE|SMALL) ))' "$out/$label.log" || true
}
base=city,cars,people
actors=city,cars
case "$1" in
    hud)
        for i in 1 2 3; do
            trial "no-hud-$i" "$base,hud"
            trial "hud-$i" "$base"
            trial "unbound-$i" "$base" HUD_UNBOUND=1
            trial "empty-overlay-$i" "$base,hud" HUD_EMPTY=1
            trial "shape-$i" "$base,hud" HUD_EMPTY=1 HUD_SHAPE=1
            trial "unclipped-$i" "$base" HUD_UNCLIPPED=1
            trial "srgb-$i" "$base" HUD_SRGB=1
            trial "direct-$i" "$base" HUD_DIRECT=1
            trial "direct-unclipped-$i" "$base" HUD_DIRECT=1 HUD_UNCLIPPED=1
        done
        folder="$RUNNER_TEMP/photo"
        mkdir -p "$folder"
        trial srgb-control "$base" HUD_SRGB=1 HARBOR_PHOTO_MODE=control HARBOR_PHOTO_DIR="$folder"
        trial direct-photo "$base" HUD_DIRECT=1 HARBOR_PHOTO_MODE=direct HARBOR_PHOTO_DIR="$folder"
        for i in 1 2 3; do
            trial "regular-$i" "" HUD_SRGB=1
            trial "display-$i" "" HUD_DIRECT=1
        done ;;
    people)
        for i in 1 2 3; do
            trial "people-$i" "$actors" HARBOR_CENSUS=1
            trial "people-no-hud-$i" "$actors,hud" HARBOR_CENSUS=1
            trial "people-source-$i" "$actors" HARBOR_CENSUS=1 HARBOR_STOCK_TRACKS_DIR=
            trial "people-white-$i" "$actors" HARBOR_CENSUS=1 HARBOR_WHITE_CLOTH=1
            trial "people-base-$i" "$actors" HARBOR_CENSUS=1 HARBOR_BASE_CLOTH=1
            trial "bones-$i" "$actors" HARBOR_CENSUS=1 HARBOR_BONES_ONLY=1
            trial "templates-static-$i" "$actors,motions" HARBOR_CENSUS=1 HARBOR_RIG_LIMIT=0
            for n in 0 1 12 36; do
                trial "rig$n-$i" "$actors" HARBOR_CENSUS=1 HARBOR_RIG_LIMIT="$n"
            done
        done ;;
    ledger|heap)
        for arm in no-hud hud unbound empty-overlay shape unclipped srgb direct direct-unclipped people people-white people-base templates-static rig0 bones; do
            omit=$base
            args=(HARBOR_SOURCES=1)
            case "$arm" in
                no-hud) omit="$base,hud";;
                unbound) args+=(HUD_UNBOUND=1);;
                empty-overlay) omit="$base,hud";args+=(HUD_EMPTY=1);;
                shape) omit="$base,hud";args+=(HUD_EMPTY=1 HUD_SHAPE=1);;
                unclipped) args+=(HUD_UNCLIPPED=1);;
                srgb) args+=(HUD_SRGB=1);;
                direct) args+=(HUD_DIRECT=1);;
                direct-unclipped) args+=(HUD_DIRECT=1 HUD_UNCLIPPED=1);;
                people) omit=$actors;;
                people-white) omit=$actors;args+=(HARBOR_WHITE_CLOTH=1);;
                people-base) omit=$actors;args+=(HARBOR_BASE_CLOTH=1);;
                templates-static) omit="$actors,motions";args+=(HARBOR_RIG_LIMIT=0);;
                rig0) omit=$actors;args+=(HARBOR_RIG_LIMIT=0);;
                bones) omit=$actors;args+=(HARBOR_BONES_ONLY=1);;
            esac
            if [[ $1 == ledger ]]; then
                trial "ledger-$arm" "$omit" HARBOR_LEDGER=1 "${args[@]}"
            else
                case "$arm" in no-hud|hud|rig0|templates-static|people|bones) ;; *) continue;; esac
                echo "SAMPLE heap-$arm"
                env HARBOR_OMIT="$omit" "${args[@]}" python3 tools/harbor-frame-cost/heap.py "$app" "$map" "$out/heap-$arm" | tee "$out/heap-$arm.log" || failures=$((failures+1))
            fi
        done ;;
    *) exit 2 ;;
esac
test "$failures" = 0
