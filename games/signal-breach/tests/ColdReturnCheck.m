// Test executable only. Reuses the production game registration, renderer, assets,
// tactical actors, BSP collision provider and shader. Does not install on a device.
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import "Shared.h"
#import "Render.h"
#import "App.h"
#import "../cgame/BreachDepot.h"
#import "../cgame/BreachActorShadow.h"
#import "ColdReturnMetalCheck.h"
#define REQUIRE(p,why) do { if (!(p)) { NSLog(@"Cold Return native check: %@",(why));return 1; } } while(0)

static NSData *Snapshot(SCNRenderer *r, CGSize size, NSURL *out) {
    NSImage *img=[r snapshotAtTime:2 withSize:size antialiasingMode:SCNAntialiasingModeNone];
    CGImageRef frame=[img CGImageForProposedRect:NULL context:nil hints:nil];
    if (!frame) return nil;
    NSBitmapImageRep *rep=[[NSBitmapImageRep alloc] initWithCGImage:frame];
    NSData *png=[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return png.length>3500 && [png writeToURL:out atomically:YES] ? png : nil;
}
// Render the same actual paused scene through the composed technique, original
// depth/stencil technique and zero-strength roundtrip. Do not write Cvars or
// alter game settings. Only our QA camera's technique differs.
static BOOL BloomProof(SCNRenderer *r, CGSize size, NSURL *out,NSString *tag, BOOL actors){
    SCNCamera *cam=r.pointOfView.camera;
    NSURL *shaders=[[NSBundle.mainBundle URLForResource:@"Post" withExtension:@"metal" subdirectory:@"shaders"] URLByDeletingLastPathComponent];
    if(!shaders) return NO;
    NSDictionary *base=actors?[BreachActorShadow deckTechniqueDescription]:nil;
    SCNTechnique *old=cam.technique;
    SCNTechnique *b=actors?[BreachActorShadow deckTechnique]:nil;
    PostSettings zero={.bloom=0,.bloomKnee=.92f,.practicals=YES};
    PostSettings settings={.bloom=.18f,.bloomKnee=.92f,.practicals=YES};
    SCNTechnique *offPost=[PostProcess techniqueWithDevice:r.device shaderDirectory:shaders settings:zero sceneTechnique:base];
    SCNTechnique *on=[PostProcess techniqueWithDevice:r.device shaderDirectory:shaders settings:settings sceneTechnique:base];
    if(!offPost || !on) return NO;
    NSArray *cases=@[@"off",@"roundtrip",@"on",@"on-nosilhouette",@"off-nosilhouette"];
    NSMutableArray<SCNNode*> *hidden=[NSMutableArray array];
    __block NSUInteger shadowNodes=0;
    [r.scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode*n,BOOL*stop){
        if([n.name isEqual:@"Deck silhouette"]){shadowNodes++;if(!n.hidden)[hidden addObject:n];}
    }];
    for(NSString *label in cases){
        if(!actors && [label hasSuffix:@"nosilhouette"])continue;
        BOOL no=[label hasSuffix:@"nosilhouette"];
        for(SCNNode*n in hidden)n.hidden=no;
        cam.technique=[label isEqual:@"roundtrip"]?offPost:([label hasPrefix:@"on"]?on:b);
        [SCNTransaction flush];
        NSString *file=[NSString stringWithFormat:@"bloom-%@-%@.png",tag,label];
        if(!Snapshot(r,size,[out URLByAppendingPathComponent:file]))return NO;
    }
    for(SCNNode*n in hidden)n.hidden=NO;cam.technique=old;
    printf("BLOOM %s actual technique library=%s actorStencilNodes=%lu\n",tag.UTF8String,on.library?"Metal compiled":"missing",(unsigned long)shadowNodes);
    if(actors && !shadowNodes) return NO;
    return YES;
}
// Optional cross-game fixture. Read six actual BSPs/units/spawns from a
// separate Driftline checkout, never bundle it in Signal Breach. This measures
// WORLD rendering, not total Driftline gameplay with ships, UI and particles.
static BOOL CompareOtherWorlds(SCNRenderer *r, CGSize size, NSURL *out) {
    NSString *root=NSProcessInfo.processInfo.environment[@"COLD_RETURN_COMPARE_WORLDS"];
    if (!root.length) return YES;
    NSURL *maps=[NSURL fileURLWithPath:root isDirectory:YES];
    NSDictionary *reg=FSJSON(FSURL(@"industrial-surfaces",@"materials",@"json"));
    id<WorldLoaderV1> loader=[EngineRegistry.shared providerWithIdentifier:FSGameProviderIdentifier(@"world")
                    interface:@protocol(WorldLoaderV1) version:PluginInterfaceV1 error:NULL];
    for (NSString *map in @[@"drift",@"ship",@"sluice",@"cinder",@"helix",@"freeport"]) { @autoreleasepool {
        NSURL *url=[maps URLByAppendingPathComponent:[map stringByAppendingPathExtension:@"bsp"]];
        NSDictionary *meta=FSJSON([maps URLByAppendingPathComponent:[map stringByAppendingPathExtension:@"json"]]);
        NSArray *spawn=meta[@"spawn"];
        if (spawn.count!=3 || [meta[@"unitsPerMeter"] integerValue]!=32) return NO;
        id<WorldAssetV1> asset=[loader loadWorldAtURL:url unitsPerMeter:32 error:NULL];
        __block BOOL unknown=NO;
        id<WorldRenderer> world=[asset rendererWithMaterials:^SCNMaterial *(NSString *name, CGSize *pixelSize){
            if (![name hasPrefix:@"textures/"]) {unknown=YES;return nil;}
            NSString *role=[name substringFromIndex:9], *file=reg[role],*emit=reg[[role stringByAppendingString:@"-emit"]];
            if (![file isKindOfClass:NSString.class]) {unknown=YES;return nil;}
            SCNMaterial *m=[SCNMaterial material];m.name=role;m.lightingModelName=SCNLightingModelConstant;
            m.diffuse.contents=FSURL(@"industrial-surfaces",file.stringByDeletingPathExtension,file.pathExtension);
            NSArray *sampler=reg[@"samplers"][role];m.diffuse.wrapS=[sampler.firstObject isEqual:@"repeat"]?SCNWrapModeRepeat:SCNWrapModeClamp;
            m.diffuse.wrapT=[sampler.lastObject isEqual:@"repeat"]?SCNWrapModeRepeat:SCNWrapModeClamp;
            if (emit) m.emission.contents=FSURL(@"industrial-surfaces",emit.stringByDeletingPathExtension,emit.pathExtension);
            if (!m.diffuse.contents) unknown=YES;
            if (pixelSize) *pixelSize=CGSizeMake(256,256);return m;
        } error:NULL];
        if (!world.node || !asset.collision || unknown) return NO;
        SCNScene *scene=[SCNScene scene];[scene.rootNode addChildNode:world.node];
        SCNNode *cam=[SCNNode node];cam.camera=[SCNCamera camera];cam.camera.fieldOfView=65;cam.camera.zNear=.12;cam.camera.zFar=120;
        [scene.rootNode addChildNode:cam];cam.simdPosition=(simd_float3){[spawn[0] floatValue],[spawn[1] floatValue]+1.65f,[spawn[2] floatValue]};
        [cam simdLookAt:cam.simdPosition+(simd_float3){.12f,0,[map isEqual:@"ship"]?1.f:-1.f}];
        [world updateForCamera:cam viewport:size time:2];r.overlaySKScene=nil;r.pointOfView=cam;r.scene=scene;
        if (!Snapshot(r,size,[out URLByAppendingPathComponent:[map stringByAppendingPathExtension:@"png"]]) ||
           !BenchRender(r,size,[@"driftline-world/" stringByAppendingString:map])) return NO;
    }}
    return YES;
}
int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc<2 || argc>3) return 2;
        BOOL baseline=argc==3 && !strcmp(argv[2],"--baseline");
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
        REQUIRE(BloomProof(r,size,dir,@"gameplay",YES),@"actual actor stencil or bloom A/B failed");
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
                WorldTrace move=[depot.staticCollision traceFrom:p to:q mins:(simd_float3){-.476,0,-.476} maxs:(simd_float3){.476,0,.476} purpose:WorldTraceMovement];
                REQUIRE(!move.hit && !move.startSolid,@"BSP would obstruct an open board edge");edges++;
            }
        }
        __block int charts=0,missing=0;NSMutableSet *materials=[NSMutableSet set];
        [depot.node enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
            SCNMaterial *m=n.geometry.firstMaterial;
            if (![m.name hasPrefix:@"cold/"])return;
            ++charts;[materials addObject:m];
            if (!m.diffuse.contents || !m.multiply.contents || m.multiply.mappingChannel!=1 ||
                [n.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].count<2)++missing;
        }];
        REQUIRE(charts>0 && (baseline || (charts<1300 && materials.count<120)) && !missing && edges>900,@"invalid runtime lightmap or incomplete movement test");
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
        REQUIRE(BloomProof(r,size,dir,@"bridge",NO),@"actual reactor bloom A/B failed");
        REQUIRE(BenchRender(r,size,@"reactor"),@"native frame timing failed");
        BreachEffectLight pulse={.position=(simd_float3){30,1.3,-13},.color=(simd_float3){.5,.9,1},.radius=8,.energy=2};
        [depot updateEffectLight:pulse camera:camera.simdPosition orientation:camera.simdOrientation];
        NSData *lit=Snapshot(r,size,[dir URLByAppendingPathComponent:@"cold-return-flash.png"]);
        REQUIRE(lit && ![dark isEqual:lit],@"shot light did not change the rendered deck");
        REQUIRE(CompareOtherWorlds(r,size,dir),@"Driftline cross-world fixture failed");
        printf("PASS mode=%s GPU=%s physicalFloor=%d openSweeps=%d lightmappedBatches=%d sharedMaterials=%lu checkpoints=%lu units=%lu\n",
            NSStringFromClass(modeClass).UTF8String,device.name.UTF8String,floor,edges,charts,(unsigned long)materials.count,
            (unsigned long)[g[@"destinations"] count],(unsigned long)[g[@"units"] count]);
        return 0;
    }
}
