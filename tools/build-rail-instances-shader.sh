#!/bin/zsh
# Build the shared elevated rail instance library for one Apple SDK.
set -e
cd "${0:A:h:h}"

sdk=${1:?Expected an Apple SDK name}
output=${2:?Expected a metallib output path}
source=plugins/city-authoring/render/RailInstances.metal

# The shared source is part of the build contract. Only the toolchain is
# optional on source-only CI hosts.
if [[ ! -s $source ]]; then
    print -u2 "Missing shared rail instance shader source: $source"
    exit 1
fi
if ! command -v xcrun >/dev/null 2>&1 || ! xcrun --find metal >/dev/null 2>&1; then
    # Remove any stale result so callers naturally take their legacy path.
    rm -f -- "$output"
    exit 0
fi

mkdir -p "${output:h}"
scratch=$(mktemp -d "${output:h}/.RailInstances.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
xcrun --sdk "$sdk" metal -std=metal3.0 -fno-fast-math -I plugins/city-authoring/render -I plugins/mesh \
    -c "$source" -o "$scratch/RailInstances.air"
xcrun --sdk "$sdk" metallib "$scratch/RailInstances.air" -o "$scratch/RailInstances.metallib"
mv -f -- "$scratch/RailInstances.metallib" "$output"
