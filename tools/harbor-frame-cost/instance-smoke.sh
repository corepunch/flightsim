#!/bin/bash
set -euo pipefail
out="$RUNNER_TEMP/instances"
mkdir -p "$out/shaders"
tools/build-rail-instances-shader.sh macosx "$out/shaders/RailInstances.metallib"
cat > "$out/Smoke.m" <<'SRC'
#import "RailInstances.h"
#import "MeshPickableAttributes.h"
static void ReviewRequire(BOOL ok,NSString *reason) { if(!ok) {NSLog(@"Failed %@",reason); exit(1);} }
SRC
sed -n '/^static void CheckRailMetal(/,/^}/p' plugins/city/tests/MarketRailAccessReview.m >> "$out/Smoke.m"
cat >> "$out/Smoke.m" <<'SRC'
int main(void) {
    @autoreleasepool {
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();
        NSLog(@"Device %@",device.name);
        CheckRailMetal(device);
    }
}
SRC
sed -i '' -e 's/    \[commands waitUntilCompleted\];/    [commands waitUntilCompleted];NSLog(@"Completed %@ %@", @(commands.status), commands.error);/' plugins/city/render/RailInstances.m
clang -O2 -Wall -fobjc-arc -framework Cocoa -framework SceneKit -framework Metal -Iplugins/city/render -Iplugins/mesh -Isources/audio -Isources/skeletal -Iplugins/character-pack -Isources/common -Isources/shared -Isources/world -Isources/render -Isources/collision -Isources/refresh -Iplugins/sandbox -Iplugins/locomotion "$out/Smoke.m" plugins/city/render/RailInstances.m -o "$out/check"
MTL_DEBUG_LAYER=1 "$out/check"
