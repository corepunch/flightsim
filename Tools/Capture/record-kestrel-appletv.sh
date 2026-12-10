#!/bin/zsh
# Capture native 1080p footage on an awake, paired Apple TV with a connected gamepad.
set -eu

if (( $# < 2 || $# > 3 )); then
    print -u2 "Usage: Tools/Capture/record-kestrel-appletv.sh DEVICE OUTPUT_DIRECTORY [GAME_LOCALE]"
    exit 2
fi

device=$1
output=$2
locale=${3:-en}
bundle=com.corepunch.spacefight
mkdir -p "$output"
output=${output:A}

for name in 01-overview.png 02-combat.png 03-briefing.png overview-take.mp4 combat-take.mp4; do
    if [[ -e "$output/$name" ]]; then
        print -u2 "Capture already exists: $output/$name"
        exit 1
    fi
done

launch() {
    xcrun devicectl device process launch --device "$device" --timeout 20 --terminate-existing "$bundle" -- \
        -AppleLanguages "($locale)" +set ui_reduceMotion 1 +set cl_autoStart 1 +set sv_cheats 1 \
        +set ui_unlockAll 1 +set g_god 1 "$@"
}

screenshot() {
    xcrun devicectl device capture screenshot --device "$device" --timeout 20 --destination "$output/$1"
}

record() {
    xcrun devicectl device capture screen-record --device "$device" --timeout 35 --codec h264 \
        --duration "$1" --destination "$output/$2"
}

launch +set in_throttle 0.13 +set g_warp corvette +set g_warpDistance 4.5 +map 4
sleep 9
screenshot 01-overview.png
record 12 overview-take.mp4

launch +set in_throttle 0.18 +set cl_testFire 1 +set g_warp corvette +set g_warpDistance 2.4 \
    +map 4 +sleep 12 +secondary
sleep 9
screenshot 02-combat.png
record 12 combat-take.mp4

launch +briefing 4 2
sleep 8
screenshot 03-briefing.png
