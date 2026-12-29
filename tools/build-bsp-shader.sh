#!/bin/zsh
# Build the shared Quake III BSP shader library for one Apple SDK.
set -e
cd "${0:A:h:h}"

sdk=${1:?Expected an Apple SDK name}
output=${2:?Expected a metallib output path}
source=plugins/bsp/shaders/BSP.metal

if [[ ! -s $source ]]; then
    print -u2 "Missing shared BSP shader source: $source"
    exit 1
fi
if ! command -v xcrun >/dev/null 2>&1 || ! xcrun --no-cache --sdk "$sdk" --find metal >/dev/null 2>&1; then
    print -u2 "The BSP renderer requires the Metal toolchain."
    exit 1
fi

mkdir -p "${output:h}"
scratch=$(mktemp -d "${output:h}/.BSP.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
xcrun --no-cache --sdk "$sdk" metal -std=metal3.0 -fmodules-cache-path="$scratch/ModuleCache" \
    -c "$source" -o "$scratch/BSP.air"
xcrun --no-cache --sdk "$sdk" metallib "$scratch/BSP.air" -o "$scratch/BSP.metallib"
mv -f -- "$scratch/BSP.metallib" "$output"
