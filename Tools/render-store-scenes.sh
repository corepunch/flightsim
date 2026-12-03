#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
app=build/KestrelFrontier.app/Contents/MacOS/KestrelFrontier
output=${1:-build/StoreFree/Revised}
if [ ! -x "$app" ]; then
    echo 'Build the macOS app with ./build.sh first.' >&2
    exit 1
fi
mkdir -p "$output/iPhone" "$output/iPad"
render() {
    "$app" --render-scene "Tools/Capture/bastion-$2.json" "$output/iPhone/$1-$2.jpg" 2868 1320
    "$app" --render-scene "Tools/Capture/bastion-$2.json" "$output/iPad/$1-$2.jpg" 2752 2064
}
render 01 frontier
render 02 kite
render 03 osprey
render 04 torpedo-run
