#!/bin/zsh
# Build the shared Mesh shader library for one Apple SDK.
set -e
cd "${0:A:h:h}"

sdk=${1:?Expected an Apple SDK name}
output=${2:?Expected a metallib output path}
source=plugins/mesh/shaders/MeshSurface.metal

# The shared source is part of the build contract. Only the toolchain is
# optional on source-only CI hosts.
if [[ ! -s $source ]]; then
    print -u2 "Missing shared Mesh shader source: $source"
    exit 1
fi
if ! command -v xcrun >/dev/null 2>&1 || ! xcrun --find metal >/dev/null 2>&1; then
    # Remove any stale result so callers naturally take their legacy path.
    rm -f -- "$output"
    exit 0
fi

mkdir -p "${output:h}"
scratch=$(mktemp -d "${output:h}/.MeshSurface.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
xcrun --sdk "$sdk" metal -std=metal3.0 -c "$source" -o "$scratch/MeshSurface.air"
xcrun --sdk "$sdk" metallib "$scratch/MeshSurface.air" -o "$scratch/MeshSurface.metallib"
mv -f -- "$scratch/MeshSurface.metallib" "$output"
