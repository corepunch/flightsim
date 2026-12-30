#!/bin/zsh
# Compile cooker-emitted city shader source into one offline Metal library.
set -e
cd "${0:A:h:h:h:h:h}"
source=${1:?Expected generated .metal source}
output=${2:?Expected .metallib output path}
if [[ ! -s $source ]]; then
    print -u2 "Missing generated city shader source: $source"
    exit 1
fi
if ! command -v xcrun >/dev/null 2>&1 || ! xcrun --find metal >/dev/null 2>&1; then
    print -u2 "Apple Metal compiler is required to build the city shader library"
    exit 1
fi
mkdir -p "${output:h}"
scratch=$(mktemp -d "${output:h}/.CityShaders.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
xcrun --sdk macosx metal -fmodules-cache-path="$scratch/Modules" -std=metal3.0 "${@:3}" -c "$source" -o "$scratch/CityShaders.air"
xcrun --sdk macosx metal -fmodules-cache-path="$scratch/Modules" -std=metal3.0 -c plugins/sky/shaders/HorizonTileSky.metal -o "$scratch/HorizonTileSky.air"
xcrun --sdk macosx metallib "$scratch/CityShaders.air" "$scratch/HorizonTileSky.air" -o "$scratch/CityShaders.metallib"
mv -f -- "$scratch/CityShaders.metallib" "$output"
