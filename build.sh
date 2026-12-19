#!/bin/zsh
# Builds KestrelFrontier.app for macOS, iOS or tvOS.
#
# Sources/Shared       protocol, flight model, file system and data tables (engine and game)
# Sources/<module>     the engine: server, client, renderer, UI and the app itself
# Games/<name>/Game    a game module: all gameplay, behind GameAPI (Sources/Shared/Shared.h)
# Games/<name>/...     that game's data, levels, campaign and art
#
# GAME picks the game the app starts with. Retail tvOS ships Kestrel Frontier; local prototypes can be built unsigned.
set -e
cd "$(dirname "$0")"

log() {
    printf '[build +%ss] %s\n' "$SECONDS" "$*"
}

source Tools/flight-packs.sh
GAME=${GAME:-KestrelFrontier}
cold_return=0
if [[ $1 == cold-return-device ]]; then
    GAME=SignalBreach
    cold_return=1
fi
if ! is_flight_pack "Games/$GAME"; then
    print -u2 "Not a flight pack: $GAME. For Arcline, run make racing-ios or make racing-simulator."
    exit 1
fi
export GAMES=$GAME
game_suffix=
if [[ $GAME != KestrelFrontier ]]; then game_suffix=/$GAME; fi
mkdir -p build
zmodload zsh/system
: >> build/.lock
if ! zsystem flock -t 0 -f build_lock build/.lock 2>/dev/null; then
    log "Waiting for the current build to finish"
    zsystem flock -f build_lock build/.lock
fi

APP=build/$GAME.app
installed_app=
jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null) || jobs=1
platform=
platform_name=
device_family=()
case "$1" in
    ios-simulator) platform=iphonesimulator; platform_name=iPhoneSimulator; arch=$(uname -m) ;;
    ios-device|iphone|ipad|cold-return-device) platform=iphoneos; platform_name=iPhoneOS; arch=arm64 ;;
    tvos-simulator) platform=appletvsimulator; platform_name=AppleTVSimulator; arch=$(uname -m) ;;
    tvos-device|appletv) platform=appletvos; platform_name=AppleTVOS; arch=arm64 ;;
esac
if [[ -n $platform ]]; then
    if [[ $platform == appletv* ]]; then
        if [[ $GAME != KestrelFrontier && $GAME != HarborDistrict ]]; then
            print -u2 "The Apple TV target ships Kestrel Frontier or builds the local Harbor District prototype."
            exit 1
        fi
        mobile=build/tvOS/$platform-$arch
        device_family=(--target-device tv)
    else
        mobile=build/iOS/$platform-$arch
        device_family=(--target-device iphone --target-device ipad)
    fi
    mobile_native=$mobile$game_suffix
    if [[ $GAME == HarborDistrict ]]; then mobile=$mobile/HarborDistrict; fi
    if (( cold_return )); then
        mobile_native=$mobile_native/ColdReturn
        mobile=$mobile/ColdReturn
        APP=$mobile/ColdReturn.app
        device_family=(--target-device iphone)
    else
        APP=$mobile/$GAME.app
    fi
    log "Building for $platform ($arch)"
    make -j "$jobs" ios IOS_PLATFORM="$platform" GAME="$GAME" COLD_RETURN_DEVICE="$cold_return"
else
    log "Checking native targets ($jobs parallel jobs)"
    make -j "$jobs" all GAME="$GAME"
fi

python3 Tools/terrain-assets.py ${=GAMES}
if [[ -z $platform && $GAME == HarborDistrict ]]; then
    installed_app=$APP
    staging=$(mktemp -d build/.harbor-bundle.XXXXXXXX)
    trap 'rm -rf -- "$staging"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    APP=$staging/$GAME.app
fi
log "Assembling $APP"
rm -rf "$APP"
if [[ -n $platform ]]; then
    bundle_resources=$APP
    mkdir -p "$APP"
    cp "$mobile_native/KestrelFrontier" "$APP/"
    cp Resources/Info-iOS.plist "$APP/Info.plist"
    info_plist=$APP/Info.plist
    plutil -insert CFBundleSupportedPlatforms -json "[\"$platform_name\"]" "$info_plist"
    plutil -insert MinimumOSVersion -string 16.0 "$info_plist"
    icon_info=$mobile/$GAME-AppIcon-Info.plist
    if [[ $platform == appletv* ]]; then
        for key in CFBundleShortVersionString CFBundleVersion; do
            value=$(plutil -extract "$key" raw -o - Resources/Info-tvOS.plist)
            plutil -replace "$key" -string "$value" "$info_plist"
        done
        for key in LSRequiresIPhoneOS UIRequiresFullScreen UISupportedInterfaceOrientations UILaunchScreen; do
            plutil -remove "$key" "$info_plist"
        done
        plutil -replace UIDeviceFamily -json '[3]' "$info_plist"
        plutil -insert GCSupportsControllerUserInteraction -bool YES "$info_plist"
        plutil -insert GCSupportedGameControllers -json '[{"ProfileName":"ExtendedGamepad"}]' "$info_plist"
        mobile_icons=Games/KestrelFrontier/Art/TVAssets.xcassets
        app_icon='App Icon & Top Shelf Image'
    else
        mobile_icons="Games/$GAME/Art/Assets.xcassets"
        [[ -d "$mobile_icons" ]] || mobile_icons=Resources/Assets.xcassets
        app_icon=AppIcon
    fi
    xcrun --sdk "$platform" actool --compile "$PWD/$APP" --platform "$platform" \
        --minimum-deployment-target 16.0 "${device_family[@]}" \
        --app-icon "$app_icon" --output-partial-info-plist "$PWD/$icon_info" "$PWD/$mobile_icons"
    /usr/libexec/PlistBuddy -c "Merge $icon_info" "$APP/Info.plist"
else
    bundle_resources=$APP/Contents/Resources
    mkdir -p "$APP/Contents/MacOS" "$bundle_resources"
    native=build/Native$game_suffix
    cp "$native/KestrelFrontier" "$APP/Contents/MacOS/"
    cp Resources/Info.plist "$APP/Contents/"
    info_plist=$APP/Contents/Info.plist
    plutil -insert CFBundleSupportedPlatforms -json '["MacOSX"]' "$info_plist"
    if [[ $GAME == HarborDistrict ]]; then
        cp "$native/LaunchHarborDistrict" "$APP/Contents/MacOS/"
        plutil -replace CFBundleExecutable -string LaunchHarborDistrict "$info_plist"
    fi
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
    if [[ $GAME == HarborDistrict ]]; then
        plutil -replace CFBundleIdentifier -string "com.corepunch.harbor-prototype" "$info_plist"
    else
        plutil -replace CFBundleIdentifier -string "com.corepunch.spacefight.${GAME:l}" "$info_plist"
    fi
fi
if (( cold_return )); then
    plutil -replace CFBundleVersion -string 90 "$info_plist"
    plutil -replace UIDeviceFamily -json '[1]' "$info_plist"
    plutil -replace UISupportedInterfaceOrientations -json '["UIInterfaceOrientationPortrait"]' "$info_plist"
    plutil -insert ColdReturnDevelopment -bool true "$info_plist"
fi
if [[ $1 == iphone || $1 == ipad || $1 == appletv ]]; then
    log "Signing and deploying $APP"
    python3 Tools/deploy-ios.py "$1" "$APP"
elif [[ $platform == iphoneos || $platform == appletvos ]]; then
    log "Built an unsigned device app; sign with an Apple Development identity and provisioning profile before installing."
else
    log "Signing the app bundle"
    if [[ -n $installed_app ]]; then
        codesign --force --sign - --identifier com.corepunch.harbor-prototype "$APP/Contents/MacOS/KestrelFrontier"
    fi
    if [[ $platform == *simulator || -n $installed_app ]]; then
        codesign --force --sign - "$APP"
    else
        codesign --force --sign - "$APP" || log "Code signing failed, continuing"
    fi
fi

if [[ -n $installed_app ]]; then
    # Keep the desktop shortcut usable if packaging fails or another launch starts.
    codesign --verify --deep --strict "$APP"
    python3 - "$APP" "$installed_app" <<'PY'
import ctypes
import os
import sys

staged, installed = map(os.fsencode, sys.argv[1:])
if os.path.exists(installed):
    rename_swap = 0x00000002  # RENAME_SWAP from the macOS SDK
    rename = ctypes.CDLL(None, use_errno=True).renamex_np
    rename.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
    if rename(staged, installed, rename_swap):
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error), os.fsdecode(installed))
else:
    os.rename(staged, installed)
PY
    APP=$installed_app
    rm -rf -- "$staging"
    trap - EXIT INT TERM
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
