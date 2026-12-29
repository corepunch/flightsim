#!/bin/zsh
# Direct entry for platform-specific packagers; sourced by build.sh as well.
if [[ $ZSH_EVAL_CONTEXT == toplevel ]]; then
    set -eu
    cd -- "${0:A:h:h}"
fi
# Use the same ID-to-source mapping as Make, including packs without a manifest.
typeset -A game_dirs game_ids
game_paths=$(tools/packages.py games)
for pair in ${(f)game_paths}; do
    game_ids[${pair##*/}]=${pair%%=*}
    game_dirs[${pair%%=*}]=${pair#*=}
done

select_game() {
    GAME=${GAME:-kestrel-frontier}
    game_id=${game_ids[$GAME]:-}
    if [[ -z $game_id ]]; then
        print -u2 "Unknown game folder: $GAME."
        return 1
    fi
}

bundle_package_shaders() {
    local destination=$1 package existing
    shift
    local -a active=("$@")
    for existing in "$destination"/plugins/*/shaders(N/); do
        package=${existing:h:t}
        if [[ $package == mesh ]] || (( ! ${active[(Ie)$package]} )); then
            rm -rf -- "$existing"
            rmdir "${existing:h}" 2>/dev/null || true
        fi
    done
    for package in "$@"; do
        # MeshSurface is shipped exclusively as an SDK-specific metallib.
        if [[ $package != mesh && -d plugins/$package/shaders ]]; then
            mkdir -p "$destination/plugins/$package/shaders"
            rsync -a --delete "plugins/$package/shaders/" "$destination/plugins/$package/shaders/"
        fi
    done
}

# Copy game sources, preserving model-baker exclusions and incremental pruning.
# Kept separate from native model baking so tests exercise the production copy.
bundle_game_sources() {
    local game=$1 source_dir=$2 output_dir=$3 webp relative city_filters filter
    local -a art_filters layout_filters
    local root
    # usdzip can leave private scratch directories beside its output. Hide
    # them on the sender so incremental bundles also drop old copies.
    art_filters=(--filter 'H (A Document Being Saved By usdzip*)/' --filter 'H .*'
                 --filter 'H LocalCharacterPacks/' --filter 'H model-*.plist' --filter 'H rig-*.plist'
                 --filter 'H *.skb' --filter 'H *.ska' --filter 'H *.obj' --filter 'H *.mtl'
                 --filter 'H *.scn' --filter 'H *.meshpack')
    if [[ $game == HarborDistrict ]]; then
        # Authored plans, guides and the desktop launcher are not runtime.
        # Cooked city map directories are allowlisted by the cooker itself.
        art_filters+=(--filter 'H /maps/' --filter 'H /data/people/stock-tracks/')
        # Deprecated generated panoramas, even if a stale local copy remains.
        # Sender-only excludes also make --delete prune old bundle copies.
        art_filters+=(--filter 'H /data/coast/sky.jpg' --filter 'H /data/coast/sky-overcast.jpg'
                      --filter 'H /data/coast/horizon.png' --filter 'H /data/coast/horizon.json')
        city_filters=$(python3 -B plugins/city/tools/prepare_cities.py "$source_dir" --bundle-filters) || return
        for filter in ${(f)city_filters}; do art_filters+=(--filter "$filter"); done
    fi
    if [[ $game == Driftline ]]; then
        # The owner-private crew cache is the sole binary source. A manually
        # copied or historical people directory must not leak via ordinary rsync.
        # Editable convex source geometry belongs in the source checkout;
        # the runtime needs the final BSP, gameplay and cooked lighting sidecars.
        art_filters+=(--filter 'H /data/people/' --filter 'H /maps/*.world.json')
    fi
    for webp in "$source_dir"/briefing/**/*.webp(N.); do
        relative=${webp#$source_dir/}
        # A sender-only filter keeps the master out of the bundle and prunes old copies.
        art_filters+=(--filter "H /${relative:r}.png")
    done
    # One layout for every game, including Arcline's native app packager.
    # Admit only recognised resource roots; never copy a new project folder
    # (or retain one from an older bundle) just because it exists on disk.
    layout_filters=(--filter '+ /game.json' --filter '+ /default.cfg'
                    --filter '+ CREDITS.md' --filter '+ LICENSE.md' --filter '+ NOTICE.md'
                    --filter '+ /LICENSE' --filter '+ /LICENSE.txt' --filter '+ /NOTICE'
                    --filter '+ /NOTICE.txt' --filter '+ /COPYING' --filter '+ /COPYING.txt'
                    --filter 'H *.md')
    for root in audio briefing campaign data environment levels maps menu models story strings terrain textures ui; do
        layout_filters+=(--filter "+ /$root/")
    done
    layout_filters+=(--filter 'H /*')
    # Baked scenes are owned and pruned by the model baker, not by rsync.
    rsync -a --safe-links --delete --filter 'P /models/**.scn' --filter 'P /terrain/**.scn' \
        --filter 'P /models/capital/**.meshpack' \
        "${art_filters[@]}" "${layout_filters[@]}" "$source_dir/" "$output_dir/"
}

# Stage only validated clips beside the exact stock USDZ inputs. The game
# can still play the authored takes when OpenUSD is unavailable on the host.
bundle_harbor_tracks() {
    local people=$1
    [[ ${HARBOR_COOK_STOCK_TRACKS:-1} == 1 ]] || return 0
    local -a cook=(uv run --no-project --python 3.12 --cache-dir build/TerrainCache/python --with usd-core==26.11)
    if ! "${cook[@]}" python3 tools/characters/cook_stock_tracks.py "$people" "$people/stock-tracks" --batch; then
        print -u2 "Harbor stock track cook incomplete. Unavailable or incompatible sets will use the source animations."
    fi
}

if [[ $ZSH_EVAL_CONTEXT == toplevel ]]; then
    (( $# == 3 )) || { print -u2 'Expected GAME_ID source_dir bundle_game_dir'; exit 2; }
    bundle_game_sources "$@"
fi
