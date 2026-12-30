#!/bin/zsh
# Compile the immutable city and actor shadow functions for one SDK.
set -eu
cd "${0:A:h:h}"
sdk=${1:?Apple SDK}
source=${2:?Cooked city program}
output=${3:?Destination library}
mkdir -p "${output:h}"
scratch=$(mktemp -d "${output:h}/.city-shaders.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
typeset -a inputs
for program in "$source" plugins/sky/shaders/HorizonTileSky.metal plugins/mesh/shaders/MeshShadow.metal; do
    air="$scratch/${program:t:r}.air"
    xcrun --sdk "$sdk" metal -fmodules-cache-path="$scratch/Modules" -std=metal3.0 -c "$program" -o "$air"
    inputs+=("$air")
done
xcrun --sdk "$sdk" metallib "${inputs[@]}" -o "$scratch/City.metallib"
mv -f "$scratch/City.metallib" "$output"
