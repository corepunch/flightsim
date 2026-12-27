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
cat tools/harbor-frame-cost/Bend.inc >> "$out/Smoke.m"
cat >> "$out/Smoke.m" <<'SRC'
int main(void) {
    @autoreleasepool {
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();
        NSLog(@"Device %@",device.name);
        CheckRailMetal(device);
        CheckBend(device);
    }
}
SRC
sed -i '' -e 's/    \[commands waitUntilCompleted\];/    [commands waitUntilCompleted];NSLog(@"Completed %@ %@", @(commands.status), commands.error);/' plugins/city/render/RailInstances.m
clang -O2 -Wall -fobjc-arc -framework Cocoa -framework SceneKit -framework Metal -Iplugins/city/render -Iplugins/mesh -Isources/audio -Isources/skeletal -Iplugins/character-pack -Isources/common -Isources/shared -Isources/world -Isources/render -Isources/collision -Isources/refresh -Iplugins/sandbox -Iplugins/locomotion "$out/Smoke.m" plugins/city/render/RailInstances.m -o "$out/check"
MTL_DEBUG_LAYER=1 "$out/check"
file=plugins/city/render/RailInstances.metal
cp "$file" "$out/base"
for mode in first second third; do
    echo "TEST $mode"
    case $mode in
        first) outcode='uv=origin.xz;' ;;
        second) outcode='uv=float2(dot(local,m.x.xyz),dot(local,m.z.xyz));p=float3(t,across.x,across.y);' ;;
        third) outcode='uv=float2((across.y-m.x.z)*dot(local,m.x.xyz),p.z);' ;;
    esac
    sed "s/p.xz+=(across-m.x.xz)\*dot(local,m.x.xyz);/if(m.first==160) { $outcode } else p.xz+=(across-m.x.xz)*dot(local,m.x.xyz);/" "$out/base" > "$file"
    tools/build-rail-instances-shader.sh macosx "$out/shaders/RailInstances.metallib"
    "$out/check"
done
