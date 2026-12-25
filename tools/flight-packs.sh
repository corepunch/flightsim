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
        if (( ! ${active[(Ie)$package]} )); then
            rm -rf -- "$existing"
            rmdir "${existing:h}" 2>/dev/null || true
        fi
    done
    for package in "$@"; do
        if [[ -d plugins/$package/shaders ]]; then
            mkdir -p "$destination/plugins/$package/shaders"
            rsync -a --delete "plugins/$package/shaders/" "$destination/plugins/$package/shaders/"
        fi
    done
}

# Copy game sources, preserving model-baker exclusions and incremental pruning.
# Kept separate from native model baking so tests exercise the production copy.
bundle_game_sources() {
    local game=$1 source_dir=$2 output_dir=$3 webp relative city_filters filter
    local -a art_filters
    # usdzip can leave private scratch directories beside its output. Hide
    # them on the sender so incremental bundles also drop old copies.
    art_filters=(--filter 'H (A Document Being Saved By usdzip*)/')
    if [[ $game == HarborDistrict ]]; then
        # Authored plans, guides and the desktop launcher are not runtime.
        # Cooked city map directories are allowlisted by the cooker itself.
        art_filters+=(--filter 'H /examples/' --filter 'H /*.md' --filter 'H /maps/'
                     --filter 'H /guides/' --filter 'H /Play-PortFortune.command' --filter 'H .DS_Store')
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
    rsync -a --delete --exclude '/game/' --exclude '/cgame/' --exclude '/tests/' --exclude '/tools/' --exclude '/art/' --exclude '*.obj' --exclude '*.mtl' --exclude '*.scn' \
        --exclude '*.meshpack' "${art_filters[@]}" "$source_dir/" "$output_dir/"
}

