#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."

raw=${1:-build/StoreFree/Revised}
output=${2:-build/StoreFree/Showcase/Dynamic}
app=build/KestrelFrontier.app/Contents/MacOS/KestrelFrontier
mkdir -p "$output"
if [ ! -f "$raw/iPhone/04-torpedo-run.jpg" ] || [ ! -f "$raw/iPad/04-torpedo-run.jpg" ]; then
    ./Tools/render-store-scenes.sh "$raw"
fi
mkdir -p "$output/iPhone" "$output/iPad"
xcrun clang -fobjc-arc -fmodules Tools/Capture/StoreDialogue.m -framework AppKit -framework ImageIO -o "$output/StoreDialogue"
"$app" --render-scene Tools/Capture/bastion-varn-strike.json "$raw/iPhone/varn-strike.jpg" 2868 1320
"$app" --render-scene Tools/Capture/bastion-varn-strike.json "$raw/iPad/varn-strike.jpg" 2752 2064
for device in iPhone iPad; do
    cp "$raw/$device/04-torpedo-run.jpg" "$output/$device/01-torpedo-run.jpg"
    cp "$raw/$device/03-osprey.jpg" "$output/$device/02-osprey.jpg"
    "$output/StoreDialogue" "$raw/$device" "$output/$device"
done
