// Native ordinary gameplay review, not an actor injection harness. The route
// file supplies actual room goals and camera input; DMode owns all movement.
#import "../cgame/Driftline.h"
#import "Shared.h"
#import "App.h"
#import "Render.h"
#import "Audio.h"
#import "../../../tools/review/NativeSceneMovie.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <CommonCrypto/CommonDigest.h>

#define CHECK(x) do { if(!(x)) { fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);exit(1); } } while(0)
#import "StationWalkWitness.h"

static NSURL *DisposableSave(id self,SEL sel) {
    static NSURL *url;static dispatch_once_t once;
    dispatch_once(&once,^{url=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];});
    return url;
}
static id NoAudio(id self,SEL sel) { return nil; }
#include "EnvironmentFrame.h"
static NSArray *Cast(DWorld *world) {
    return [@[(id)world.player] arrayByAddingObjectsFromArray:world.crew];
}
static NSArray *Vec(simd_float3 p) { return @[@(p.x),@(p.y),@(p.z)]; }
static void WorldDigest(CC_SHA256_CTX *digest,DWorld *world) {
    for(DPerson *p in Cast(world)) {
        float row[]={p.position.x,p.position.y,p.position.z,p.yaw,p.speed};
        uint64_t visits=p.dutyVisits;
        CC_SHA256_Update(digest,row,sizeof(row));CC_SHA256_Update(digest,&visits,sizeof(visits));
    }
}
static void Step(id<LocalGameMode> mode,DWorld *world,ControlState input,CC_SHA256_CTX *digest,NSUInteger *ticks) {
    [mode step:1.f/60 controls:input actions:0];
    CHECK(mode.requiresPlayControls && world.activity==DOnFoot);
    WorldDigest(digest,world);++*ticks;
}
static void CameraInput(id<LocalGameMode> mode,DWorld *world,float yaw,float pitch,CC_SHA256_CTX *digest,NSUInteger *ticks) {
    float diff=atan2f(sinf(yaw-world.lookYaw),cosf(yaw-world.lookYaw));
    ControlState control={0};control.mouseLookX=diff/.004f;control.mouseLookY=(pitch-world.lookPitch)/.0032f;
    Step(mode,world,control,digest,ticks);
}
int main(int argc,char **argv) { @autoreleasepool {
    CHECK(argc==3);
    NSString *routePath=@(argv[1]);NSURL *output=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    CHECK([NSFileManager.defaultManager createDirectoryAtURL:output withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSData *routeBytes=[NSData dataWithContentsOfFile:routePath];
    NSDictionary *route=[NSJSONSerialization JSONObjectWithData:routeBytes options:0 error:NULL];
    NSString *station=route[@"station"];NSArray *goals=route[@"goals"],*angles=route[@"cameraDegrees"];
    CHECK(station.length && goals.count && angles.count);
    FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    method_setImplementation(class_getInstanceMethod(DWorld.class,@selector(saveURL)),(IMP)DisposableSave);
    method_setImplementation(class_getClassMethod(GameAudio.class,@selector(shared)),(IMP)NoAudio);
    Class modeClass=[EngineRegistry.shared localGameMode:FSGame()];
    CHECK(modeClass && [NSStringFromClass(modeClass) isEqual:@"DMode"]);
    CGSize size=CGSizeMake(1280,720);
    id<MTLDevice> gpu=MTLCreateSystemDefaultDevice();CHECK(gpu);
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:gpu options:nil];CHECK(renderer);
    SceneKitRefresh *refresh=[[SceneKitRefresh alloc]initWithRenderer:renderer size:size];
    [refresh buildLocalWorld];
    id<LocalGameMode> mode=[[modeClass alloc]initWithRefresh:refresh size:size];
    CHECK(mode.requiresPlayControls && [mode.overlay isKindOfClass:DHUD.class]);
    DWorld *world=[(id)mode valueForKey:@"world"];CHECK(world);
    renderer.scene=refresh.scene;renderer.pointOfView=refresh.cameraNode;renderer.overlaySKScene=mode.overlay;
    if (![station isEqual:@"drift"]) {
        // Use the supported legacy career migration as the isolated
        // scenario's starting station. A current fleet save must never have
        // its dock changed independently of the real owned hull placement.
        // All subsequent movement, duties and rendering use normal input.
        NSMutableDictionary *state=[world.careerState mutableCopy];
        [state removeObjectForKey:@"fleetWorld"];state[@"lastDock"]=station;state[@"dock"]=station;
        CHECK([world loadCareer:state]);
    }
    CHECK([world.interior isEqual:station] && world.activity==DOnFoot);
    id view=[(id)mode valueForKey:@"renderer"];CHECK(view);
    BOOL local=[DPeople localPackRequested];
    __block CC_SHA256_CTX worldDigest;CC_SHA256_Init(&worldDigest);__block NSUInteger ticks=0;
    for (int i=0;i<75;i++) Step(mode,world,(ControlState){0},&worldDigest,&ticks);
    NativeSceneMovie *movie=nil;
    if ([route[@"record"] boolValue]) {
        movie=[[NativeSceneMovie alloc]initWithURL:[output URLByAppendingPathComponent:@"gameplay.mp4"]
                                               size:size framesPerSecond:30];
        CHECK(movie);
    }
    CHECK(goals.count<=128);
    simd_float3 waypoints[128];
    for (NSUInteger i=0;i<goals.count;i++) {
        NSArray *g=goals[i];CHECK(g.count==3);
        waypoints[i]=(simd_float3){[g[0] floatValue],[g[1] floatValue],[g[2] floatValue]};
    }
    // Same exact contact-aware ordinary route helper as the production
    // station native witnesses, but drive the normal DMode input adapter
    // so the actual renderer/characters/HUD also advance every tick.
    float travelled=WalkWithStep(world,waypoints,goals.count,^(DInput input,size_t goal){
        ControlState control={0};control.leftX=input.move.x;control.leftY=input.move.y;
        Step(mode,world,control,&worldDigest,&ticks);
        if (movie && goal+2>=goals.count && ticks%2==0) @autoreleasepool {
            [SCNTransaction flush];
            CHECK([movie appendImage:[renderer snapshotAtTime:ticks/60. withSize:size antialiasingMode:SCNAntialiasingModeNone]]);
        }
    });
    NSMutableArray *captures=[NSMutableArray array];
    NSArray *actualCast=Cast(world);
    NSDictionary *nodes=[view valueForKey:@"people"];
    NSMutableDictionary *stable=[NSMutableDictionary dictionary];
    for(DPerson *p in actualCast) {
        SCNNode *node=nodes[p.identifier];CHECK(node);stable[p.identifier]=node;
    }
    for (NSUInteger i=0;i<angles.count;i++) {
        NSArray *angle=angles[i];CHECK(angle.count==2);
        CameraInput(mode,world,[angle[0] doubleValue]*M_PI/180,[angle[1] doubleValue]*M_PI/180,&worldDigest,&ticks);
        for (int j=0;j<90;j++) @autoreleasepool {
            Step(mode,world,(ControlState){0},&worldDigest,&ticks);
            if (movie && i==0 && ticks%2==0) {
                [SCNTransaction flush];
                CHECK([movie appendImage:[renderer snapshotAtTime:ticks/60. withSize:size antialiasingMode:SCNAntialiasingModeNone]]);
            }
        }
        nodes=[view valueForKey:@"people"];NSMutableArray *actors=[NSMutableArray array];
        for (DPerson *p in actualCast) {
            SCNNode *node=nodes[p.identifier];CHECK(node==stable[p.identifier]);
            NSDictionary *r=[DPeople animationReceipt:node];
            CHECK([r[@"provider"] isEqual:local?@"external":@"stock"]);
            if (local) {
                NSArray *materials=[DPeople externalMaterialsForNode:node];CHECK(materials.count);
                // The live BSP light-grid owns these same instance materials.
                CHECK([node.childNodes.firstObject.geometry.materials isEqualToArray:materials]);
                for(SCNMaterial *material in materials) CHECK(material.shaderModifiers[SCNShaderModifierEntryPointSurface]!=nil);
            }
            [actors addObject:@{@"id":p.identifier,@"role":p.role?:@"player",@"appearance":p.appearance,
                @"uniform":p.uniform?:@"", @"position":Vec(p.position),@"yaw":@(p.yaw),@"visits":@(p.dutyVisits),
                @"animation":r}];
        }
        [captures addObject:@{@"player":Vec(world.player.position),@"camera":Vec(refresh.cameraNode.simdPosition),
            @"lookYaw":@(world.lookYaw),@"lookPitch":@(world.lookPitch),@"actors":actors}];
        [SCNTransaction flush];
        SaveImage([renderer snapshotAtTime:ticks/60.+.00001 withSize:size antialiasingMode:SCNAntialiasingModeNone],
                  [output URLByAppendingPathComponent:[NSString stringWithFormat:@"game-%02lu.png",(unsigned long)i]]);
        if ([route[@"captureEnvironment"] boolValue]) {
            CHECK(nodes.count == actualCast.count);
            SaveEnvironmentFrame(renderer, nodes.allValues, ticks/60.+.00001, size,
                [output URLByAppendingPathComponent:[NSString stringWithFormat:@"environment-%02lu.png",(unsigned long)i]]);
        }
    }
    if(movie) {CHECK([movie finish]);printf("Native silent movie frames %lu\n",(unsigned long)movie.frameCount);}
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];CC_SHA256_Final(hash,&worldDigest);
    NSMutableString *digest=[NSMutableString string];for(NSUInteger i=0;i<sizeof(hash);i++)[digest appendFormat:@"%02x",hash[i]];
    NSDictionary *report=@{@"station":station,@"local":@(local),@"travelledMetres":@(travelled),@"ticks":@(ticks),
        @"worldDigest":digest,@"captures":captures,@"movieFrames":@(movie.frameCount)};
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:report format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    CHECK([data writeToURL:[output URLByAppendingPathComponent:@"receipt.plist"] atomically:YES]);
    printf("PASS real DMode %s %s %lu actors %.3fm %lu ticks world %s\n",station.UTF8String,local?"local":"stock",
          (unsigned long)actualCast.count,travelled,(unsigned long)ticks,digest.UTF8String);
    return 0;
}}
