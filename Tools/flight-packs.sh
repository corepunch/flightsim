# Flight packs have an engine module or its game.json manifest. Standalone
# projects in Games (such as Racing) intentionally use neither convention.
is_flight_pack() {
    [[ -d "$1/Game" || -f "$1/game.json" ]]
}

bundle_package_shaders() {
    local destination=$1 package existing
    shift
    local -a active=("$@")
    for existing in "$destination"/Packages/*/Shaders(N/); do
        package=${existing:h:t}
        if (( ! ${active[(Ie)$package]} )); then
            rm -rf -- "$existing"
            rmdir "${existing:h}" 2>/dev/null || true
        fi
    done
    for package in "$@"; do
        if [[ -d Packages/$package/Shaders ]]; then
            mkdir -p "$destination/Packages/$package/Shaders"
            rsync -a --delete "Packages/$package/Shaders/" "$destination/Packages/$package/Shaders/"
        fi
    done
}
