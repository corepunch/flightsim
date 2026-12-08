// Adapt the depot's authoring geometry and fixtures to the shared brush compiler.
#import "../Native/BreachDepot.h"
#import "../Game/BreachRules.h"
#import <Cocoa/Cocoa.h>

NSURL *FSURL(NSString *directory, NSString *name, NSString *extension) {
    if ([extension isEqual:@"bsp"]) return nil;
    NSString *path = [[[@"Games/SignalBreach" stringByAppendingPathComponent:directory]
                        stringByAppendingPathComponent:name] stringByAppendingPathExtension:extension];
    return [[NSFileManager defaultManager] fileExistsAtPath:path] ? [NSURL fileURLWithPath:path] : nil;
}

static NSDictionary *ClipBox(NSString *kind, float minX, float maxX, float minZ, float maxZ) {
    return @{@"kind":kind,@"min":@[@(minX),@(-maxZ),@(-.25f)],@"max":@[@(maxX),@(-minZ),@2.5f]};
}

static NSArray *DepotClipBoxes(void) {
    const float edge=BreachRouteHalfX, near=BreachRouteNearZ, far=BreachRouteFarZ;
    const BreachCrossing bridge=BreachSpillwayCrossing;
    return @[
        ClipBox(@"playerclip",-edge-1,-edge,far,near),
        ClipBox(@"playerclip",edge,edge+1,far,near),
        ClipBox(@"solidclip",-edge-1,edge+1,far-1,far),
        ClipBox(@"solidclip",-edge-1,edge+1,near,near+1),
        ClipBox(@"playerclip",-edge,-bridge.halfWidth,bridge.southZ,bridge.northZ),
        ClipBox(@"playerclip",bridge.halfWidth,edge,bridge.southZ,bridge.northZ),
    ];
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSMutableArray *lights=[NSMutableArray array], *solids=[NSMutableArray array], *patches=[NSMutableArray array];
        void (^patch)(NSString *, NSArray *)=nil;
        if (argc>1 && strcmp(argv[1],"--patches")==0)
            patch=^(NSString *name, NSArray *rows) { [patches addObject:@{@"material":name,@"points":rows}]; };
        BreachDepot *depot=[[BreachDepot alloc] initRecordingSolids:^(NSString *name, NSArray *faces) {
            [solids addObject:@{@"material":name,@"faces":faces}];
        } patches:patch];
        NSArray *sun=@[];
        for (SCNNode *n in depot.node.childNodes) {
            if (![n.light.type isEqual:SCNLightTypeOmni] && ![n.light.type isEqual:SCNLightTypeDirectional]) continue;
            NSColor *c=[n.light.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            simd_float3 p=n.simdPosition;
            if ([n.light.type isEqual:SCNLightTypeDirectional]) {
                simd_float3 d=simd_act(n.simdOrientation,simd_make_float3(0,0,1));
                sun=@[@(d.x),@(-d.z),@(d.y),@(n.light.intensity*.25),
                      @(c.redComponent),@(c.greenComponent),@(c.blueComponent)];
                continue;
            }
            [lights addObject:@[@(p.x),@(-p.z),@(p.y),@(n.light.attenuationEndDistance),
                                @(c.redComponent),@(c.greenComponent),@(c.blueComponent)]];
        }
        NSMutableDictionary *colors=[NSMutableDictionary dictionary];
        for (SCNNode *n in depot.node.childNodes) {
            SCNMaterial *m=n.geometry.firstMaterial;
            if (![m.diffuse.contents isKindOfClass:NSColor.class] || !m.name.length) continue;
            NSColor *c=[m.diffuse.contents colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            colors[m.name]=[NSString stringWithFormat:@"#%02x%02x%02x",(int)lround(c.redComponent*255),
                            (int)lround(c.greenComponent*255),(int)lround(c.blueComponent*255)];
        }
        NSDictionary *world=@{@"ambient":@.30,@"sun":sun,@"colors":colors,@"solids":solids,@"patches":patches,
                              @"clip_boxes":patch?DepotClipBoxes():@[],@"lights":lights,@"start":@[@(BreachStartX),@(-BreachStartZ),@1.5]};
        NSData *data=[NSJSONSerialization dataWithJSONObject:world options:0 error:NULL];
        [NSFileHandle.fileHandleWithStandardOutput writeData:data];
    }
}
