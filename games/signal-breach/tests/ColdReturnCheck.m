// Test executable only. Reuses the production game registration, renderer, assets,
// tactical actors, BSP collision provider and shader. Does not install on a device.
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import "Shared.h"
#import "Render.h"
#import "App.h"
#import "../cgame/BreachDepot.h"
#define REQUIRE(p,why) do { if (!(p)) { NSLog(@"Cold Return native check: %@",(why));return 1; } } while(0)

static NSData *Snapshot(SCNRenderer *r, CGSize size, NSURL *out) {
    NSImage *img=[r snapshotAtTime:2 withSize:size antialiasingMode:SCNAntialiasingModeNone];
    CGImageRef frame=[img CGImageForProposedRect:NULL context:nil hints:nil];
    if (!frame) return nil;
    NSBitmapImageRep *rep=[[NSBitmapImageRep alloc] initWithCGImage:frame];
    NSData *png=[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return png.length>3500 && [png writeToURL:out atomically:YES] ? png : nil;
}
int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc!=2) return 2;
        [NSApplication sharedApplication];
        NSURL *dir=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        EngineRegisterPackages(EngineRegistry.shared);FSSetGame(@"SignalBreach");
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();REQUIRE(device,@"Metal device unavailable");
        SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];
        CGSize size=CGSizeMake(540,720);
        SceneKitRefresh *refresh=[[SceneKitRefresh alloc] initWithRenderer:r size:size];[refresh buildLocalWorld];
        Class modeClass=[EngineRegistry.shared localGameMode:FSGame()];REQUIRE(modeClass,@"game registration missing");
        id<LocalGameMode> mode=[[modeClass alloc] initWithRefresh:refresh size:size];
        BreachDepot *depot=(BreachDepot *)refresh.worldScene.renderer;
        REQUIRE([depot isKindOfClass:BreachDepot.class] && depot.collision,@"real tactics game failed entry");
        r.scene=refresh.scene;r.pointOfView=refresh.cameraNode;r.overlaySKScene=mode.overlay;
        for (int i=0;i<30;i++) [mode step:1.f/60 controls:(ControlState){.hat=-1} actions:0];
        [refresh.worldScene bakeWithQueue:r.commandQueue];
        REQUIRE(Snapshot(r,size,[dir URLByAppendingPathComponent:@"cold-return-gameplay.png"]),@"gameplay screenshot empty");
        NSDictionary *meta=FSJSON(FSURL(@"environment/cold-return",@"battlefield",@"json"));
        NSDictionary *g=meta[@"tactics"];NSString *tiles=g[@"tiles"];int w=[g[@"width"] intValue];
        int floor=0, edges=0;float ox=[g[@"origin"][0] floatValue],oz=[g[@"origin"][1] floatValue];
        for (int i=0;i<(int)tiles.length;i++) {
            unichar t=[tiles characterAtIndex:i];if(t!='.' && t!='E')continue;
            simd_float3 p={ox+i%w*1.5f,.18f,oz+i/w*1.5f},zero={0};
            WorldTrace h=[depot.collision traceFrom:p to:p-(simd_float3){0,.36,0} mins:zero maxs:zero purpose:WorldTraceSolid];
            REQUIRE(h.hit && !h.startSolid && h.fraction>.35 && h.fraction<.6,@"missing physical support at a walkable cell");floor++;
            for(int d=0;d<2;d++) {
                if ([g[@"edges"][i] intValue]&(1<<d))continue;
                simd_float3 q=p+(d ? (simd_float3){1.5,0,0}:(simd_float3){0,0,-1.5});
                WorldTrace move=[depot.collision traceFrom:p to:q mins:(simd_float3){-.476,0,-.476} maxs:(simd_float3){.476,0,.476} purpose:WorldTraceMovement];
                REQUIRE(!move.hit && !move.startSolid,@"BSP would obstruct an open board edge");edges++;
            }
        }
        __block int charts=0,missing=0;
        [depot.node enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
            SCNMaterial *m=n.geometry.firstMaterial;
            if (![m.name hasPrefix:@"cold/"])return;
            ++charts;
            if (!m.diffuse.contents || !m.multiply.contents || m.multiply.mappingChannel!=1 ||
                [n.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].count<2)++missing;
        }];
        REQUIRE(charts>0 && !missing && edges>900,@"invalid runtime lightmap or incomplete movement test");
        // A verified, isolated scene: keep the actual BSP in its original nodes
        // (visibility updates refer to those nodes) and remove only tactical fog;
        // it must not conceal the unvisited reactor in an environment review.
        [depot.node enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
            for (SCNMaterial *m in n.geometry.materials) {
                NSMutableDictionary *mods=[m.shaderModifiers mutableCopy];
                [mods removeObjectForKey:SCNShaderModifierEntryPointFragment];m.shaderModifiers=mods;
            }
        }];
        SCNScene *scene=[SCNScene scene];[depot.node removeFromParentNode];[scene.rootNode addChildNode:depot.node];
        SCNNode *camera=[SCNNode node];camera.camera=[SCNCamera camera];[scene.rootNode addChildNode:camera];
        camera.camera.fieldOfView=56;camera.camera.zNear=.1;camera.camera.zFar=120;
        camera.simdPosition=(simd_float3){35,6,-6.5};[camera simdLookAt:(simd_float3){29,0,-17.5}];
        [depot updateForCamera:camera viewport:size time:2];r.overlaySKScene=nil;r.scene=scene;r.pointOfView=camera;
        NSData *dark=Snapshot(r,size,[dir URLByAppendingPathComponent:@"cold-return-bridge.png"]);
        REQUIRE(dark,@"reactor bridge screenshot empty");
        BreachEffectLight pulse={.position=(simd_float3){30,1.3,-13},.color=(simd_float3){.5,.9,1},.radius=8,.energy=2};
        [depot updateEffectLight:pulse camera:camera.simdPosition orientation:camera.simdOrientation];
        NSData *lit=Snapshot(r,size,[dir URLByAppendingPathComponent:@"cold-return-flash.png"]);
        REQUIRE(lit && ![dark isEqual:lit],@"shot light did not change the rendered deck");
        printf("PASS mode=%s GPU=%s physicalFloor=%d openSweeps=%d lightmappedBatches=%d checkpoints=%lu units=%lu\n",
            modeClass.description.UTF8String,device.name.UTF8String,floor,edges,charts,
            (unsigned long)[g[@"destinations"] count],(unsigned long)[g[@"units"] count]);
        return 0;
    }
}
