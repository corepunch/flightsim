#!/bin/zsh
# Builds KestrelFrontier.app for macOS, iOS or tvOS.
#
# sources/shared       protocol, flight model, file system and data tables (engine and game)
# sources/<module>     the engine: server, client, renderer, UI and the app itself
# games/<name>/game    a game module: all gameplay, behind GameAPI (sources/shared/Shared.h)
# games/<name>/...     that game's data, levels, campaign and art
#
# GAME picks the game the app starts with. Retail tvOS ships Kestrel Frontier; local prototypes can be built unsigned.
set -e
cd "$(dirname "$0")"

log() {
    printf '[build +%ss] %s\n' "$SECONDS" "$*"
}

source tools/flight-packs.sh
select_game
# Preflight the external runtime pack before compiling, replacing an app, or
# invoking the packaging phase. Source-only `make all` needs no private assets.
if [[ $game_id == Driftline ]]; then
    python3 tools/art/stage_driftline_crew.py --check
fi
game_dir=${game_dirs[$game_id]}
# Arcline has UIKit menus and separate store metadata for its two mobile platforms.
if [[ $game_id == Arcline ]]; then
    case "$1" in
        ios-simulator|tvos-simulator|iphone|ipad) target=$1 ;;
        ios-device) target=ios-build ;;
        tvos-device) target=tvos-build ;;
        *) print -u2 "Arcline supports iOS and tvOS. Use make ios-simulator GAME=arcline or make tvos-simulator GAME=arcline."; exit 1 ;;
    esac
    exec make -C "$game_dir" "$target"
fi
export GAMES=$game_id
game_suffix=
if [[ $game_id != KestrelFrontier ]]; then game_suffix=/$game_id; fi
mkdir -p build
zmodload zsh/system
: >> build/.lock
if ! zsystem flock -t 0 -f build_lock build/.lock 2>/dev/null; then
    log "Waiting for the current build to finish"
    zsystem flock -f build_lock build/.lock
fi

APP=build/$game_id.app
installed_app=
launcher=
jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null) || jobs=1
platform=
platform_name=
device_family=()
case "$1" in
    ios-simulator) platform=iphonesimulator; platform_name=iPhoneSimulator; arch=$(uname -m) ;;
    ios-device|iphone|ipad) platform=iphoneos; platform_name=iPhoneOS; arch=arm64 ;;
    tvos-simulator) platform=appletvsimulator; platform_name=AppleTVSimulator; arch=$(uname -m) ;;
    tvos-device|appletv) platform=appletvos; platform_name=AppleTVOS; arch=arm64 ;;
esac
if [[ -n $platform ]]; then
    if [[ $platform == appletv* ]]; then
        if [[ $game_id != KestrelFrontier && $game_id != HarborDistrict ]]; then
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
    if [[ $game_id == HarborDistrict ]]; then mobile=$mobile/HarborDistrict; fi
    APP=$mobile/$game_id.app
    log "Building for $platform ($arch)"
    make -j "$jobs" ios IOS_PLATFORM="$platform" GAME="$GAME"
else
    log "Checking native targets ($jobs parallel jobs)"
    make -j "$jobs" all GAME="$GAME"
fi

python3 tools/terrain-assets.py ${=GAMES}
if [[ -z $platform && $game_id == HarborDistrict ]]; then
    installed_app=$APP
    staging=$(mktemp -d build/.harbor-bundle.XXXXXXXX)
    trap 'rm -rf -- "$staging"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    APP=$staging/$game_id.app
fi
log "Assembling $APP"
rm -rf "$APP"
if [[ -n $platform ]]; then
    bundle_resources=$APP
    mkdir -p "$APP"
    cp "$mobile_native/KestrelFrontier" "$APP/"
    cp resources/Info-iOS.plist "$APP/Info.plist"
    info_plist=$APP/Info.plist
    plutil -insert CFBundleSupportedPlatforms -json "[\"$platform_name\"]" "$info_plist"
    plutil -insert MinimumOSVersion -string 16.0 "$info_plist"
    icon_info=$mobile/$game_id-AppIcon-Info.plist
    if [[ $platform == appletv* ]]; then
        for key in CFBundleShortVersionString CFBundleVersion; do
            value=$(plutil -extract "$key" raw -o - resources/Info-tvOS.plist)
            plutil -replace "$key" -string "$value" "$info_plist"
        done
        for key in LSRequiresIPhoneOS UIRequiresFullScreen UISupportedInterfaceOrientations UILaunchScreen; do
            plutil -remove "$key" "$info_plist"
        done
        plutil -replace UIDeviceFamily -json '[3]' "$info_plist"
        plutil -insert GCSupportsControllerUserInteraction -bool YES "$info_plist"
        plutil -insert GCSupportedGameControllers -json '[{"ProfileName":"ExtendedGamepad"}]' "$info_plist"
        mobile_icons=games/kestrel-frontier/art/tv-assets.xcassets
        app_icon='App Icon & Top Shelf Image'
    else
        orientations=$(plutil -extract iosOrientations json -o - "$game_dir/game.json" 2>/dev/null || true)
        if [[ -n $orientations ]]; then
            plutil -replace UISupportedInterfaceOrientations -json "$orientations" "$info_plist"
        fi
        mobile_icons="$game_dir/art/assets.xcassets"
        [[ -d "$mobile_icons" ]] || mobile_icons=resources/assets.xcassets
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
    cp resources/Info.plist "$APP/Contents/"
    info_plist=$APP/Contents/Info.plist
    plutil -insert CFBundleSupportedPlatforms -json '["MacOSX"]' "$info_plist"
    if [[ $game_id == HarborDistrict ]]; then
        launcher=LaunchHarborDistrict
        cp "$native/$launcher" "$APP/Contents/MacOS/"
        plutil -replace CFBundleExecutable -string "$launcher" "$info_plist"
    fi
    game_icon="$game_dir/art/AppIcon.icns"
    [[ -f "$game_icon" ]] || game_icon=resources/AppIcon.icns
    cp "$game_icon" "$bundle_resources/AppIcon.icns"
fi
/bin/zsh tools/bundle-resources.sh "$bundle_resources" build "${platform:-macosx}"
# A local game opts in through the same manifest the host reads at runtime.
# Build once for this SDK/architecture; never ship source or per-material variants.
hud_kind=$(plutil -extract presentation.desktopHUD raw -o - "$game_dir/game.json" 2>/dev/null || true)
if [[ -z "$platform" && ( "$hud_kind" == triangles || "$hud_kind" == finalDrawable ) ]]; then
    hud_name=TriangleHUD
    if [[ "$hud_kind" == finalDrawable ]]; then hud_name=FinalHUD; fi
    hud_build="build/metal-hud/$(xcrun --sdk macosx --show-sdk-version)"
    mkdir -p "$hud_build" "$bundle_resources/shaders"
    hud_src=sources/app/$hud_name.metal
    if [[ ! -s "$hud_build/$hud_name.metallib" || "$hud_src" -nt "$hud_build/$hud_name.metallib" ]]; then
        scratch=$(mktemp -d "$hud_build/cook.XXXXXX")
        xcrun --sdk macosx metal -std=metal3.0 -c "$hud_src" -o "$scratch/$hud_name.air"
        xcrun --sdk macosx metallib "$scratch/$hud_name.air" -o "$scratch/$hud_name.metallib"
        mv "$scratch/$hud_name.metallib" "$hud_build/$hud_name.metallib"
        rm -f "$scratch/$hud_name.air"
        rmdir "$scratch"
    fi
    cp "$hud_build/$hud_name.metallib" "$bundle_resources/shaders/$hud_name.metallib"
fi
plutil -replace FSDefaultGame -string "$game_id" "$info_plist"
locales=$(plutil -extract locales json -o - "$game_dir/game.json" 2>/dev/null || true)
if [[ -n $locales ]]; then
    plutil -replace CFBundleLocalizations -json "$locales" "$info_plist"
fi
python3 tools/stamp-bundle.py "$APP" "${platform:-macosx}"
if [[ $game_id != KestrelFrontier ]]; then
    game_title=$(plutil -extract title raw -o - "$game_dir/game.json")
    plutil -replace CFBundleName -string "$game_title" "$info_plist"
    plutil -replace CFBundleDisplayName -string "$game_title" "$info_plist"
    if [[ $game_id == HarborDistrict ]]; then
        plutil -replace CFBundleIdentifier -string "com.corepunch.harbor-prototype" "$info_plist"
    else
        plutil -replace CFBundleIdentifier -string "com.corepunch.spacefight.${game_id:l}" "$info_plist"
    fi
fi
if [[ $1 == iphone || $1 == ipad || $1 == appletv ]]; then
    log "Signing and deploying $APP"
    python3 tools/deploy-ios.py "$1" "$APP"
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
    # The Finder launcher would build the bundle a second time.
    if [[ -n $launcher ]]; then
        exec "$APP/Contents/MacOS/KestrelFrontier"
    fi
    log "Launching $game_id through macOS Launch Services"
    if ! /usr/bin/open -n -W "$PWD/$APP"; then
        print -u2 "Could not open $APP. Run from your macOS desktop session or open the app in Finder."
        exit 1
    fi
fi
