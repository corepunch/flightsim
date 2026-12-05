#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."

device=${1:?Usage: record-bastion-preview.sh device output-directory [--action-only]}
directory=${2:?Choose an output directory}
mkdir -p "$directory"
directory=$(cd "$directory" && pwd)
bundle=com.corepunch.spacefight

video=
finish() {
    if [ -n "$video" ]; then
        kill -INT "$video" 2>/dev/null || true
        wait "$video" || true
    fi
    xcrun simctl terminate "$device" "$bundle" >/dev/null 2>&1 || true
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

capture() {
    name=$1
    warmup=$2
    duration=$3
    shift 3
    xcrun simctl launch --terminate-running-process "$device" "$bundle" +set net_port 0 "$@"
    sleep "$warmup"
    xcrun simctl io "$device" recordVideo --codec=h264 --mask=ignored "$directory/$name.mp4" &
    video=$!
    sleep "$duration"
    kill -INT "$video"
    wait "$video"
    video=
}

xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "build/iOS/iphonesimulator-$(uname -m)/KestrelFrontier.app"
capture action 13 14 +set cl_autoStart 1 +set sv_cheats 1 +set g_god 1 +set cl_testFire 1 \
    +set g_warp corvette +set g_warpDistance 4.5 +map 4 \
    +sleep 10 +secondary +sleep 1.4 +secondary +sleep 1.4 +secondary
[ "${3:-}" = --action-only ] && exit 0
capture story 10 8 +briefing 2 1
capture strike 10 10 +set cl_autoStart 1 +set sv_cheats 1 +set g_god 1 +set cl_testFire 1 +set g_warp corvette +set g_warpDistance 2.2 +map 4 +sleep 10 +secondary
