#!/bin/bash
# Local acceptance with the verified surface pack. All media stays in build/.
set -euo pipefail
cd "$(dirname "$0")/../../.."

make macos GAME=signal-breach
make ios-simulator GAME=signal-breach
mac=build/SignalBreach.app
ios="build/iOS/iphonesimulator-$(uname -m)/SignalBreach.app"
codesign --verify --deep --strict "$mac"
codesign --verify --deep --strict "$ios"
minimum=$(plutil -extract MinimumOSVersion raw -o - "$ios/Info.plist")
executable=$(plutil -extract CFBundleExecutable raw -o - "$ios/Info.plist")
test "$(xcrun vtool -show-build "$ios/$executable" | awk '$1 == "minos" {print $2}')" = "$minimum"

# Private staging rewrites the source palette fields on both platforms.
campaign=games/signal-breach/environment
cmp "$mac/Contents/Resources/$campaign/levels.json" "$ios/$campaign/levels.json"
python3 games/signal-breach/tests/test_campaign.py outer-habitat --seeds 32 \
    --compare "$ios/$campaign/outer-habitat"

make -f games/signal-breach/tests/BSPChecks.mk GAME=signal-breach \
    check-multicell-bsp-native check-multicell-gameplay-native \
    check-combat-gameplay-native check-campaign-bsp-native

if command -v ffmpeg >/dev/null; then
    cd build/Native/SignalBreach/campaign-review
    encode() {
        ffmpeg -y -loglevel error -framerate 15 -i "$1-%03d.png" -c:v libx264 -pix_fmt yuv420p -an "$2.mp4"
    }
    encode freight-transfer-shot first-shot
    for clip in thermal-{plant-titan,stair-up,stair-down,titan-walk} \
        quarantine-infirmary-{shot,prism-dodge,stair-up,stair-down} \
        memory-archive-{prism-dodge,titan-walk,titan,stair-up,stair-down} \
        vector-control-{shot,stair-up,stair-down} outer-habitat-{shot,stair-up,stair-down}; do
        if [[ -f "$clip-000.png" ]]; then encode "$clip" "$clip"; fi
    done
fi
