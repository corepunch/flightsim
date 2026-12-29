#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
out="build/authority-scenekit-probe"
mkdir -p "$out"
TMPDIR="$PWD/$out"
export TMPDIR
xcrun --sdk macosx clang -std=c11 -O2 -c tools/authority-test/RaceAuthority.c -o "$out/authority.o"
xcrun --sdk macosx clang -fobjc-arc -fmodules -fmodules-cache-path="$out/module-cache" -O2 \
    tools/authority-test/SceneKitDriverProbe.m "$out/authority.o" \
    -framework Foundation -framework Metal -framework SceneKit -o "$out/probe"
"$out/probe"
