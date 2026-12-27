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
for mode in final position origin full end reversed; do
    echo "TEST $mode"
    cp "$out/base" "$file"
    case $mode in
        final|full) sed -i '' 's/p.xz+=(across-m.x.xz)\*dot(local,m.x.xyz);/p.xz=fma(across-m.x.xz,float2(dot(local,m.x.xyz)),p.xz);/' "$file" ;;
    esac
    case $mode in
        position|full) sed -i '' 's/float3 p=origin+u.xyz\*a+w.xyz\*b;/float3 p=fma(w.xyz,float3(b),fma(u.xyz,float3(a),origin));/' "$file" ;;
    esac
    case $mode in
        origin|full) sed -i '' 's/(normal.xyz\*normal.w-u.xyz\*u.w-w.xyz\*w.w)/(fma(-w.xyz,float3(w.w),fma(-u.xyz,float3(u.w),normal.xyz*normal.w)))/' "$file" ;;
        end) sed -i '' 's/float2 across=m.across.xy+(m.across.zw-m.across.xy)\*t;/float2 across=fma(m.across.zw-m.across.xy,float2(t),m.across.xy);/' "$file" ;;
        reversed) sed -i '' 's/dot(local,m.z.xyz)/fma(local.z,m.z.z,local.x*m.z.x)/;s/dot(local,m.x.xyz)/fma(local.z,m.x.z,local.x*m.x.x)/' "$file" ;;
    esac
    tools/build-rail-instances-shader.sh macosx "$out/shaders/RailInstances.metallib"
    "$out/check"
done
