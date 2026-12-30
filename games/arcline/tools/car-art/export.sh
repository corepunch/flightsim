#!/bin/zsh
set -eu
out=${1:a}
cd "${0:a:h}/../../../.."
car=games/arcline/cgame/car
support=$(xcrun --sdk macosx --show-sdk-path)/System/iOSSupport
mkdir -p "$out"
xcrun --sdk macosx clang -target "$(uname -m)-apple-ios16.0-macabi" -fobjc-arc -O2 -Wno-deprecated-declarations \
    -iframework "$support/System/Library/Frameworks" -isystem "$support/usr/include" \
    -I"$car" -Isources/common -Isources/net/packet-core -Isources/shared/shop-core -Isources/shared/screen-tree \
    -Isources/shared -Isources/world -Iplugins/{tracks,mesh,vehicle,capture,procedural} \
    games/arcline/tools/car-art/ExportShells.m "$car"/{CarDesign,GarageBuild,CarMesh,CarTextures,GarageMesh}.m \
    plugins/mesh/MeshBuilder.m plugins/procedural/{Noise,ProceduralTextures}.m \
    -framework Foundation -framework UIKit -framework CoreGraphics -framework SceneKit -framework QuartzCore \
    -o "$out/export"
"$out/export" "$out"
