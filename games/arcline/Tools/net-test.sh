#!/bin/sh
# Run the LAN netcode checks over loopback and UDP on 127.0.0.1.
set -eu
cd "$(dirname "$0")/.."
out="build/nettest"
mkdir -p "$out"
TMPDIR="$PWD/$out"
export TMPDIR
includes="-I ../../sources/net/packet-core -I ../../sources/shared/shop-core -I ../../sources/shared/screen-tree"
for header in $(find Sources/Racing -type f -name '*.h'); do
    includes="$includes -I $(dirname "$header")"
done
# The include paths are repository paths without spaces.
# shellcheck disable=SC2086
xcrun --sdk macosx clang -fobjc-arc -fmodules -fmodules-cache-path="$out/module-cache" -O2 $includes \
    Sources/Racing/Net/*.m Tools/nettest/main.m \
    -framework Foundation -framework Network -framework QuartzCore -o "$out/nettest"
"$out/nettest"
