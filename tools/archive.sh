#!/bin/zsh
# Builds a signed App Store package. Usage: tools/archive.sh ios|tvos|macos|racing-ios|racing-tvos
#
# ios         build/Archives/<app>-ios-<version>-<build>/<app>.ipa
# macos       build/Archives/<app>-macos-<version>-<build>/<app>.pkg (Apple silicon)
# racing-ios  build/Archives/Racing-ios-<version>-<build>/Racing.ipa (Arcline)
# racing-tvos build/Archives/Racing-tvos-<version>-<build>/Racing.ipa (Arcline)
#
# Each folder also holds the signed .app and its dSYMs. The version and build come
# from the app's source Info.plist (resources/Info-iOS.plist, resources/Info.plist,
# games/arcline/packaging/apple/Info.plist). Signing needs an Apple
# Distribution identity and the app's App Store profile (tools/sign-distribution.py);
# the Mac package also needs a Mac Installer Distribution identity. Nothing is
# uploaded: send the package with `asc builds upload` (tools/APPSTORE.md).
set -e
cd "$(dirname "$0")/.."

log() {
    printf '[archive +%ss] %s\n' "$SECONDS" "$*"
}

product=$1
entitlements=()
case $product in
    ios)        platform=ios; ./build.sh ios-device; app=build/iOS/iphoneos-arm64/KestrelFrontier.app
                entitlements=(resources/KestrelFrontier-iOS.entitlements) ;;
    tvos)       platform=tvos; ./build.sh tvos-device; app=build/tvOS/appletvos-arm64/KestrelFrontier.app
                entitlements=(resources/KestrelFrontier-tvOS.entitlements) ;;
    macos)      platform=macos; source tools/flight-packs.sh; select_game
                ./build.sh; app=build/$game_id.app
                entitlements=(resources/KestrelFrontier-macOS.entitlements) ;;
    racing-ios) platform=ios; make -C games/arcline ios-build; app=games/arcline/build/ios/iphoneos-arm64/Racing.app ;;
    racing-tvos) platform=tvos; make -C games/arcline tvos-build; app=games/arcline/build/tvos/appletvos-arm64/Racing.app ;;
    *)          print -u2 "Usage: tools/archive.sh ios|tvos|macos|racing-ios|racing-tvos"; exit 2 ;;
esac
info=$app/Info.plist
[[ $platform == macos ]] && info=$app/Contents/Info.plist

name=$(plutil -extract CFBundleExecutable raw -o - "$info")
version=$(plutil -extract CFBundleShortVersionString raw -o - "$info")
build=$(plutil -extract CFBundleVersion raw -o - "$info")
out=build/Archives/$name-$platform-$version-$build
staged=$out/${app:t}
log "Archiving $name $version ($build) for $platform in $out"
rm -rf "$out"
mkdir -p "$out/dSYMs"
ditto "$app" "$staged"

# Keep the debug information beside the package for symbolicating crash reports,
# then strip the shipped binaries as Xcode's Release configuration does.
if [[ $platform != macos ]]; then
    binaries=("$staged/$name")
else
    binaries=("$staged/Contents/MacOS/$name")
fi
for binary in $binaries; do
    xcrun dsymutil "$binary" -o "$out/dSYMs/${binary:t}.dSYM"
    xcrun strip "$binary"
done

if [[ $platform == macos ]]; then
    private_entries=$(find "$staged" \( -type f ! -perm -004 -o -type d ! -perm -005 \) -print)
    if [[ -n $private_entries ]]; then
        print -u2 "Mac App Store package contains inaccessible files or directories"
        print -u2 "$private_entries"
        exit 1
    fi
fi
python3 tools/sign-distribution.py "$platform" "$staged" $entitlements

if [[ $platform != macos ]]; then
    mkdir "$out/Payload"
    ditto "$staged" "$out/Payload/${staged:t}"
    package=$out/$name.ipa
    ditto -c -k --keepParent "$out/Payload" "$package"
    rm -rf "$out/Payload"
    if (( $+commands[asc] )); then
        asc ipa-info --path "$package" --verify-signature --output json > "$out/ipa-info.json" ||
            { print -u2 "asc ipa-info rejected the signature; see $out/ipa-info.json"; exit 1; }
        log "asc ipa-info: signature valid"
    fi
else
    installer=$(security find-identity -v -p basic |
        sed -nE 's/.*"((3rd Party Mac Developer Installer|Mac Installer Distribution): [^"]+)".*/\1/p' | head -1)
    if [[ -z $installer ]]; then
        print -u2 "No Mac Installer Distribution identity in the keychain, so the signed app in $out was not"
        print -u2 "packaged. Create one in Xcode Settings > Accounts > Manage Certificates, then rerun."
        exit 1
    fi
    package=$out/$name.pkg
    productbuild --component "$staged" /Applications --sign "$installer" "$package"
    pkgutil --check-signature "$package" | sed -n 1,3p
fi
log "Built $package"
