# Flight packs have an engine module or its game.json manifest. Standalone
# projects in Games (such as Racing) intentionally use neither convention.
is_flight_pack() {
    [[ -d "$1/Game" || -f "$1/game.json" ]]
}

bundle_package_shaders() {
    local destination=$1 package existing
    shift
    local -a active=("$@")
    for existing in "$destination"/Plugins/*/Shaders(N/); do
        package=${existing:h:t}
        if (( ! ${active[(Ie)$package]} )); then
            rm -rf -- "$existing"
            rmdir "${existing:h}" 2>/dev/null || true
        fi
    done
    for package in "$@"; do
        if [[ -d Plugins/$package/Shaders ]]; then
            mkdir -p "$destination/Plugins/$package/Shaders"
            rsync -a --delete "Plugins/$package/Shaders/" "$destination/Plugins/$package/Shaders/"
        fi
    done
}
