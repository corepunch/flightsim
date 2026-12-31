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
        print -u2 "Unknown game: $game. See games/README.md."
        exit 1
    fi
    chain=$(tools/packages.py chain "$game")
    for member in ${=chain}; do
        if (( ! ${selected[(Ie)$member]} )); then selected+=($member); fi
    done
done
packages=$(tools/packages.py folders "${games[@]}")
games=("${selected[@]}")
# Direct callers (including archives) must also validate the exact crew pack.
if (( ${games[(Ie)Driftline]} )); then
    python3 tools/art/stage_driftline_crew.py --check
fi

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
for directory in audio fonts shaders particles strings ui; do
    if [[ -d $destination/$directory ]]; then
        rsync -a --delete "resources/$directory/" "$destination/$directory/"
    else
        cp -cR "resources/$directory" "$destination/$directory"
    fi
done
bundle_package_shaders "$destination" ${=packages}
# Xcode sets PLATFORM_NAME, while build.sh passes its chosen SDK explicitly.
local_packages=(${=packages})
if (( ${local_packages[(Ie)mesh]} )); then
    tools/build-mesh-shader.sh "${3:-${PLATFORM_NAME:-macosx}}" "$destination/shaders/MeshSurface.metallib"
fi
# The rail section builder is used only by the authoring and review tools.
rm -f -- "$destination/shaders/RailInstances.metallib"
if (( ${local_packages[(Ie)bsp]} )); then
    tools/build-bsp-shader.sh "${3:-${PLATFORM_NAME:-macosx}}" "$destination/shaders/BSP.metallib"
else
    rm -f -- "$destination/shaders/BSP.metallib"
fi

# This library is shared once, not copied per game or into unrelated titles.
if (( ${games[(Ie)SignalBreach]} || ${games[(Ie)Driftline]} )); then
    python3 tools/art/industrial_profile.py --dest "$destination/industrial-surfaces"
else
    rm -rf -- "$destination/industrial-surfaces"
fi

# Resolve data-only libraries through the same game and plugin closure, once per bundle.
python3 -B tools/art/texture_sets.py stage "$destination" "${games[@]}"
for localized in resources/localizations/*.lproj(N/); do
    mkdir -p "$destination/${localized:t}"
    rsync -a --delete "$localized/" "$destination/${localized:t}/"
done
cp -p CREDITS.md "$destination/"
cp -p resources/PrivacyInfo.xcprivacy "$destination/"

mkdir -p "$destination/games"
for existing in "$destination"/games/*(N/); do
    existing_id=${game_ids[${existing:t}]:-}
    if [[ -z $existing_id ]] || (( ! ${games[(Ie)$existing_id]} )); then rm -rf -- "$existing"; fi
done
baked=0
city_games=()
for game in $games; do
    source_dir=${game_dirs[$game]}
    city_games+=("$source_dir")
    output_dir=$destination/$source_dir
    mkdir -p "$output_dir"
    bundle_game_sources "$game" "$source_dir" "$output_dir"
    if [[ $game == Driftline ]]; then
        python3 tools/art/stage_driftline_crew.py --dest "$output_dir"
    fi
    if [[ $game == SignalBreach || $game == Driftline ]]; then
        python3 tools/art/industrial_profile.py --dest "$output_dir" --game "${source_dir:t}"
    fi
    if [[ -f $source_dir/art/generate_textures.py ]]; then
        texture_cache=$working_dir/TextureCache/$game/textures
        python3 "$source_dir/art/generate_textures.py" --out "$texture_cache" --if-needed
        mkdir -p "$output_dir/textures"
        rsync -a --delete --exclude '/.generator-sha256' "$texture_cache/" "$output_dir/textures/"
    fi
    # Static Driftline fixtures are already vertices inside the selected
    # cooked BSP. Keep only the meshes which a staged level actually requests
    # separately (movable cargo, or a legacy unbaked development map).
    drift_runtime_props=()
    if [[ $game == Driftline ]]; then
        runtime_list=$(python3 -B "$source_dir/art/station_static_models.py" --runtime "$output_dir/maps")
        drift_runtime_props=("${(@f)runtime_list}")
    fi
    for existing in $output_dir/models/**/*.scn(N) $output_dir/terrain/**/*.scn(N) $output_dir/models/capital/**/*.meshpack(N); do
        relative=${existing#$output_dir/}
        if [[ ! -f $source_dir/${relative:r}.obj || $relative == models/capital/*.scn ]]; then
            rm -- "$existing"
        elif [[ $game == Driftline && $relative == models/props/*.scn ]] && (( ! ${drift_runtime_props[(Ie)${relative:t:r}]} )); then
            rm -- "$existing"
        fi
    done
    for obj in $source_dir/models/**/*.obj(N) $source_dir/terrain/*/{terrain,buildings}.obj(N); do
        relative=${obj#$source_dir/}
        if [[ $game == Driftline && $relative == models/props/*.obj ]] && (( ! ${drift_runtime_props[(Ie)${relative:t:r}]} )); then
            continue
        fi
        mode=(--scenekit)
        extension=scn
        case "$relative" in
            models/Cockpit.obj|models/hangar/*.obj) mode=() ;;
            # Authorial Driftline fixtures carry explicit normal, tangent and
            # opt-in vertex AO; the built-in OBJ importer loses this contract.
            models/props/*.obj) if [[ $game == Driftline ]]; then mode=(); fi ;;
            models/capital/*) mode=(--packed); extension=meshpack ;;
            models/*.obj) if [[ $game == KestrelFrontier ]]; then mode=(); fi ;;
        esac
        scene=$cache/$game/${relative:r}.$extension
        mtl=${obj:r}.mtl
        if [[ ! -f $scene || $obj -nt $scene || $mtl -nt $scene || $baker -nt $scene ]]; then
            "$baker" "${mode[@]}" "$scene:h" "$obj"
            baked=$((baked + 1))
        fi
        if [[ $game == KestrelFrontier && $relative == models/capital/Cruiser.obj ]] &&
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
if (( ${local_packages[(Ie)city]} )) || [[ -d "$destination/city" ]]; then
    python3 -B plugins/city-authoring/tools/metal/stage.py "$destination" "$working_dir/CityMetal" \
        "${3:-${PLATFORM_NAME:-macosx}}" "${city_games[@]}"
fi
# Bundles from before the games/ layout.
for stale in briefing Menu Missions models Ships Capitals Styles Projectiles Story Textures; do
    if [[ -e $destination/$stale ]]; then rm -rf -- "$destination/$stale"; fi
done
print "Bundled resources for ${games[*]} ($baked models baked)"
