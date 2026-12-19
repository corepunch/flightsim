#!/bin/zsh
# Run from the repository root. Used by both build.sh and the Xcode resource phase.
set -e
destination=${1:?Expected a bundle resource directory}
working_dir=${2:?Expected a build directory}
source tools/flight-packs.sh
# Resolve exactly the same game and package closure as the executable.
games=(${=${GAMES:-KestrelFrontier}})
selected=()
for game in $games; do
    if [[ -z ${game_dirs[$game]} ]]; then
        print -u2 "Not a flight pack: $game. See games/README.md for standalone targets."
        exit 1
    fi
    chain=$(tools/packages.py chain "$game")
    for member in ${=chain}; do
        if (( ! ${selected[(Ie)$member]} )); then selected+=($member); fi
    done
done
packages=$(tools/packages.py folders "${games[@]}")
games=("${selected[@]}")

python3 tools/terrain-assets.py "${games[@]}"
baker=$working_dir/tools/BakeModels
cache=$working_dir/ModelCache

mkdir -p "$baker:h" "$destination"
for source in tools/BakeModels.m tools/ObjLoader.m tools/ObjLoader.h tools/PackModel.m tools/PackModel.h \
              sources/collision/PackedModel.m sources/collision/Collision.h; do
    if [[ ! -x $baker || $source -nt $baker ]]; then
        print 'Building the macOS model baker'
        # Xcode sets SDKROOT to the target iOS SDK. The baker runs on the Mac.
        mac_sdk=$(xcrun --sdk macosx --show-sdk-path)
        xcrun --sdk macosx clang -isysroot "$mac_sdk" -fobjc-arc -O2 -Wall -mmacosx-version-min=13.0 \
            -Itools -Isources/collision -Isources/shared tools/BakeModels.m tools/ObjLoader.m tools/PackModel.m \
            sources/collision/PackedModel.m -framework Cocoa -framework SceneKit -o "$baker"
        break
    fi
done

# The engine's own resources, at the top level of the bundle.
for directory in Audio Fonts Shaders Particles Strings UI; do
    if [[ -d $destination/$directory ]]; then
        rsync -a --delete "resources/${directory:l}/" "$destination/$directory/"
    else
        cp -cR "resources/${directory:l}" "$destination/$directory"
    fi
done
bundle_package_shaders "$destination" ${=packages}

# Harbor and Terrain use different parts of the Buildings catalogue.
textures=plugins/buildings/textures
if [[ " $packages " == *" terrain "* ]]; then
    mkdir -p "$destination/Terrain/Buildings"
    rsync -a --delete "$textures/flight/" "$destination/Terrain/Buildings/"
else
    rm -rf -- "$destination/Terrain/Buildings"
fi
if (( ${games[(Ie)HarborDistrict]} )); then
    mkdir -p "$destination/$textures"
    rsync -a --delete "$textures/architecture" "$textures/environment" "$textures/facades" "$destination/$textures/"
else
    rm -rf -- "$destination/$textures"
fi
for localized in resources/localizations/*.lproj(N/); do
    mkdir -p "$destination/${localized:t}"
    rsync -a --delete "$localized/" "$destination/${localized:t}/"
done
cp -p CREDITS.md "$destination/"
cp -p resources/PrivacyInfo.xcprivacy "$destination/"

mkdir -p "$destination/Games"
for existing in "$destination"/Games/*(N/); do
    if (( ! ${games[(Ie)${existing:t}]} )); then rm -rf -- "$existing"; fi
done
baked=0
for game in $games; do
    source_dir=${game_dirs[$game]}
    output_dir=$destination/Games/$game
    mkdir -p "$output_dir"
    # usdzip can leave private scratch directories beside its output. Hide
    # them on the sender so incremental bundles also drop old copies.
    art_filters=(--filter 'H (A Document Being Saved By usdzip*)/')
    if [[ $game == HarborDistrict ]]; then
        # The quest cooker and examples are desktop authoring tools, never
        # runtime content. Sender-only filters also delete stale copies.
        art_filters+=(--filter 'H /Examples/' --filter 'H /*.md')
    fi
    for webp in "$source_dir"/Briefing/**/*.webp(N.); do
        relative=${webp#$source_dir/}
        # A sender-only filter keeps the master out of the bundle and prunes old copies.
        art_filters+=(--filter "H /${relative:r}.png")
    done
    rsync -a --delete --exclude '/Game/' --exclude '/Native/' --filter 'H /Swift/' --exclude '/Tests/' --exclude '/Tools/' --exclude '/Art/' --exclude '*.obj' --exclude '*.mtl' --exclude '*.scn' \
        --exclude '*.meshpack' "${art_filters[@]}" "$source_dir/" "$output_dir/"
    if [[ -f $source_dir/Art/generate_textures.py ]]; then
        texture_cache=$working_dir/TextureCache/$game/textures
        python3 "$source_dir/Art/generate_textures.py" --out "$texture_cache" --if-needed
        mkdir -p "$output_dir/textures"
        rsync -a --delete --exclude '/.generator-sha256' "$texture_cache/" "$output_dir/textures/"
    fi
    for existing in $output_dir/Models/**/*.scn(N) $output_dir/Terrain/**/*.scn(N) $output_dir/Models/Capital/**/*.meshpack(N); do
        relative=${existing#$output_dir/}
        if [[ ! -f $source_dir/${relative:r}.obj || $relative == Models/Capital/*.scn ]]; then
            rm -- "$existing"
        fi
    done
    for obj in $source_dir/Models/**/*.obj(N) $source_dir/Terrain/*/{terrain,buildings}.obj(N); do
        relative=${obj#$source_dir/}
        mode=(--scenekit)
        extension=scn
        case "$relative" in
            Models/Cockpit.obj|Models/Hangar/*.obj) mode=() ;;
            Models/Capital/*) mode=(--packed); extension=meshpack ;;
            Models/*.obj) if [[ $game == KestrelFrontier ]]; then mode=(); fi ;;
        esac
        scene=$cache/$game/${relative:r}.$extension
        mtl=${obj:r}.mtl
        if [[ ! -f $scene || $obj -nt $scene || $mtl -nt $scene || $baker -nt $scene ]]; then
            "$baker" "${mode[@]}" "$scene:h" "$obj"
            baked=$((baked + 1))
        fi
        if [[ $game == KestrelFrontier && $relative == Models/Capital/Cruiser.obj ]] &&
           (( $(stat -f %z "$scene") > 1000000 )); then
            print -u2 'Cruiser.meshpack exceeds its 1 MB budget.'
            exit 1
        fi
        output=$output_dir/${relative:r}.$extension
        if [[ ! -f $output || $scene -nt $output ]]; then
            mkdir -p "$output:h"
            cp -pc "$scene" "$output"
        fi
    done
done
# Bundles from before the Games/ layout.
for stale in Briefing Menu Missions Models Ships Capitals Styles Projectiles Story Textures; do
    if [[ -e $destination/$stale ]]; then rm -rf -- "$destination/$stale"; fi
done
print "Bundled resources for ${games[*]} ($baked models baked)"
