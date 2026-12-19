# Use the same ID-to-source mapping as Make, including packs without a manifest.
typeset -A game_dirs
game_paths=$(Tools/packages.py games)
for pair in ${(f)game_paths}; do
    game_dirs[${pair%%=*}]=${pair#*=}
done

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
