#!/usr/bin/env bash
# From the repository root on macOS with an available Metal device:
# games/harbor-district/tests/check-first-frame-memory.sh [log-directory]
set -euo pipefail

root=$(cd "$(dirname "$0")/../../.." && pwd)
if [[ $(uname -s) != Darwin ]]; then
    echo "The first-frame memory test requires macOS and Metal." >&2
    exit 1
fi

if [[ $# == 0 ]]; then
    logs=$(mktemp -d "${TMPDIR:-/tmp}/harbor-first-frame.XXXXXXXX")
else
    mkdir -p "$1"
    logs=$(cd "$1" && pwd)
fi
build=$(mktemp -d "${TMPDIR:-/tmp}/harbor-first-frame-build.XXXXXXXX")
trap 'rm -rf "$build"' EXIT
cd "$root"
printf 'First-frame logs in %s\n' "$logs"

tests=games/harbor-district/tests
xcrun clang -O2 -fobjc-arc -Iplugins/buildings/src \
    -framework Cocoa -framework SceneKit -framework Metal -framework ImageIO -framework QuartzCore \
    "$tests/FirstFrameMemory.m" "$tests/FirstFrameCottage.m" \
    plugins/buildings/src/*.m plugins/buildings/scene-kit/*.m -o "$build/probe"

verify_pixels() {
    awk '
        BEGIN { split("metal-clear empty triangle road house1 house4 house16", stages, " ") }
        $1 == "VISIBLE" { lit[$3, $4] = $5 }
        END {
            failed = 0
            for (frame = 1; frame <= 12; frame += 11) {
                for (i = 1; i <= 7; i++) {
                    current = lit[stages[i], frame]
                    if (current == "" || (i <= 2 && current != 0) ||
                        (i > 2 && current <= lit[stages[i-1], frame])) {
                        printf "Invalid lit pixel count for %s, frame %d: %s\n", stages[i], frame, current
                        failed = 1
                    }
                }
            }
            exit failed
        }
    ' "$1"
}

# Read back pixels in separate processes to keep staging buffers out of the
# measured runs. The native probe also checks every Metal command completion.
for plain in 0 1; do
    log="$logs/verify-plain$plain.log"
    RAMP_VERIFY=1 RAMP_PLAIN=$plain "$build/probe" "verify-plain$plain" 1280 -1 >"$log" 2>&1
    verify_pixels "$log"
done

unset RAMP_VERIFY
for repeat in 1 2 3; do
    for stage in -1 0 1 2 3 6 18; do
        run="r$repeat-s$stage"
        RAMP_PLAIN=0 "$build/probe" "$run" 1280 "$stage" >"$logs/$run.log" 2>&1
    done
    for stage in -1 3 6 18; do
        run="r$repeat-plain$stage"
        RAMP_PLAIN=1 "$build/probe" "$run" 1280 "$stage" >"$logs/$run.log" 2>&1
    done
    run="r$repeat-small"
    RAMP_PLAIN=0 "$build/probe" "$run" 640 -1 >"$logs/$run.log" 2>&1
done
