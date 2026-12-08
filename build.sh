#!/bin/zsh
# Builds KestrelFrontier.app. Usage: ./build.sh [run|ios-simulator|ios-device|iphone|ipad]
#
# Sources/Shared       protocol, flight model, file system and data tables (engine and game)
# Sources/<module>     the engine: server, client, renderer, UI and the app itself
# Games/<name>/Game    a game module: all gameplay, behind GameAPI (Sources/Shared/Shared.h)
# Games/<name>/...     that game's data, levels, campaign and art
#
# GAME picks the game the app starts with, and the only one the iOS app ships.
set -e
cd "$(dirname "$0")"

log() {
    printf '[build +%ss] %s\n' "$SECONDS" "$*"
}

source Tools/flight-packs.sh
GAME=${GAME:-KestrelFrontier}
if ! is_flight_pack "Games/$GAME"; then
    print -u2 "Not a flight pack: $GAME. For Arcline, run make racing-ios or make racing-simulator."
    exit 1
fi
mkdir -p build
zmodload zsh/system
: >> build/.lock
if ! zsystem flock -t 0 -f build_lock build/.lock 2>/dev/null; then
    log "Waiting for the current build to finish"
    zsystem flock -f build_lock build/.lock
fi

APP=build/$GAME.app
jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null) || jobs=1
platform=
case "$1" in
    ios-simulator) platform=iphonesimulator; arch=$(uname -m) ;;
    ios-device|iphone|ipad) platform=iphoneos; arch=arm64 ;;
esac
if [[ -n $platform ]]; then
    mobile=build/iOS/$platform-$arch
    APP=$mobile/$GAME.app
    log "Building for $platform ($arch)"
    make -j "$jobs" ios IOS_PLATFORM="$platform" GAME="$GAME"
    export GAMES=$GAME
else
    log "Checking native targets ($jobs parallel jobs)"
    make -j "$jobs" all
fi

python3 Tools/terrain-assets.py ${=GAMES}
log "Assembling $APP"
rm -rf "$APP"
if [[ -n $platform ]]; then
    bundle_resources=$APP
    mkdir -p "$APP"
    cp "$mobile/KestrelFrontier" "$APP/"
    cp Resources/Info-iOS.plist "$APP/Info.plist"
    info_plist=$APP/Info.plist
    plutil -insert CFBundleSupportedPlatforms -json "[\"$([[ $platform == iphoneos ]] && print iPhoneOS || print iPhoneSimulator)\"]" "$APP/Info.plist"
    plutil -insert MinimumOSVersion -string 16.0 "$APP/Info.plist"
    icon_info=$mobile/$GAME-AppIcon-Info.plist
    mobile_icons="Games/$GAME/Art/Assets.xcassets"
    [[ -d "$mobile_icons" ]] || mobile_icons=Resources/Assets.xcassets
    xcrun --sdk "$platform" actool --compile "$PWD/$APP" --platform "$platform" \
        --minimum-deployment-target 16.0 --target-device iphone --target-device ipad \
        --app-icon AppIcon --output-partial-info-plist "$PWD/$icon_info" "$PWD/$mobile_icons"
    /usr/libexec/PlistBuddy -c "Merge $icon_info" "$APP/Info.plist"
else
    bundle_resources=$APP/Contents/Resources
    mkdir -p "$APP/Contents/MacOS" "$bundle_resources"
    cp build/Native/KestrelFrontier "$APP/Contents/MacOS/"
    cp Resources/Info.plist "$APP/Contents/"
    info_plist=$APP/Contents/Info.plist
    plutil -insert CFBundleSupportedPlatforms -json '["MacOSX"]' "$info_plist"
    game_icon="Games/$GAME/Art/AppIcon.icns"
    [[ -f "$game_icon" ]] || game_icon=Resources/AppIcon.icns
    cp "$game_icon" "$bundle_resources/AppIcon.icns"
fi
/bin/zsh Tools/bundle-resources.sh "$bundle_resources" build
plutil -replace FSDefaultGame -string "$GAME" "$info_plist"
locales=$(plutil -extract locales json -o - "Games/$GAME/game.json" 2>/dev/null || true)
if [[ -n $locales ]]; then
    plutil -replace CFBundleLocalizations -json "$locales" "$info_plist"
fi
python3 Tools/stamp-bundle.py "$APP" "${platform:-macosx}"
if [[ $GAME != KestrelFrontier ]]; then
    game_title=$(plutil -extract title raw -o - "Games/$GAME/game.json")
    plutil -replace CFBundleName -string "$game_title" "$info_plist"
    plutil -replace CFBundleDisplayName -string "$game_title" "$info_plist"
    plutil -replace CFBundleIdentifier -string "com.corepunch.spacefight.${GAME:l}" "$info_plist"
fi
if [[ $1 == iphone || $1 == ipad ]]; then
    log "Signing and deploying $APP"
    python3 Tools/deploy-ios.py "$1" "$APP"
elif [[ $platform == iphoneos ]]; then
    log "Built an unsigned device app; sign with an Apple Development identity and provisioning profile before installing."
else
    log "Signing the app bundle"
    if [[ $platform == iphonesimulator ]]; then
        codesign --force --sign - "$APP"
    else
        codesign --force --sign - "$APP" || log "Code signing failed, continuing"
    fi
fi

log "Built $APP"
zsystem flock -u "$build_lock"
if [[ "$1" == "run" ]]; then
    log "Launching KestrelFrontier through macOS Launch Services"
    if ! /usr/bin/open -n -W "$PWD/$APP"; then
        print -u2 "Could not open KestrelFrontier.app. Run from your macOS desktop session or open the app in Finder."
        exit 1
    fi
fi
