// Built as a separate review. Reuse the stock setup, targets and counters.
#define main GrandMeridianMain
#import "../../games/harbor-district/tests/GrandMeridianReview.m"
#undef main
#include "variants.inc"
#include "early.inc"
#include "ledger.inc"
#include "shaders.inc"

static __weak id weakSession,weakScene,weakRenderer,weakWorld;
static void Measure(NSString *name) {
    SampleStartup(name);
    NSDictionary *r=ResidentStages[name];
    printf("MEM %s %llu %llu %llu %llu\n",name.UTF8String,[r[@"physicalBytes"] unsignedLongLongValue],
           [r[@"mallocLiveBytes"] unsignedLongLongValue],[r[@"deviceAllocatedBytes"] unsignedLongLongValue],
           [r[@"mallocAllocatedBytes"] unsignedLongLongValue]);fflush(stdout);
}
static void Milestone(const char *point) {
    LedgerReport(point);
    CountSources(point);Survivors(point);
    if (getenv("HARBOR_HEAP") && strcmp(point,"second")) {
        printf("HEAP %s\n",point);fflush(stdout);HCheck(getchar()!=EOF);
    }
}
static void Draw(HSession *session,SCNRenderer *renderer,NSString *name,BOOL first) {
    double gpu=0;
    for(int frame=0;frame<12;frame++) {
        @autoreleasepool {
            id<MTLCommandBuffer> commands=[ReviewQueue commandBuffer];HCheck(commands);
            [renderer renderAtTime:(session ? session.world.elapsed : 0)
                           viewport:CGRectMake(0,0,ReviewSize.width,ReviewSize.height)
                       commandBuffer:commands passDescriptor:ReviewPass];
            [commands commit];[commands waitUntilCompleted];HCheck(commands.status==MTLCommandBufferStatusCompleted);
            gpu+=commands.GPUEndTime-commands.GPUStartTime;
        }
        if (!frame && getenv("HARBOR_EARLY")) EarlyReport();
        if (first && !frame) {Measure(@"first");Milestone("first");}
        if (first && frame==1) Milestone("second");
    }
    Measure(name);
    if (first) Milestone("twelve");
    printf("GPU_MS %s %.4f\n",name.UTF8String,gpu*1000/12);
}
static void Settle(HSession *session,ReviewedWorldScene *presentation,simd_float4x4 *pose) {
    HRenderer *active=[session valueForKey:@"renderer"];
    for(int poll=0;poll<360;poll++) {
        if ((!pose || poll) && [(id)presentation.renderer buildingsReady]) break;
        @autoreleasepool {[active publishWorld:session.world dt:0 viewport:ReviewSize cameraPose:pose];}
        [NSThread sleepForTimeInterval:.01];
    }
    HCheck([(id)presentation.renderer buildingsReady]);[SCNTransaction flush];
}
#include "drive.inc"
static void MinimumRun(NSString *kind,NSURL *map) {
    id<MTLDevice> device=MTLCreateSystemDefaultDevice(); HCheck(device);
    ReviewDevice=device;
    if (getenv("HARBOR_EARLY")) EarlyStart(device);
    StartSources(device); LedgerStart(device);
    ReviewQueue=[device newCommandQueue]; HCheck(ReviewQueue);
    PrepareResidentTarget(device);
    SCNScene *scene=SCNScene.scene;
    SCNNode *camera=SCNNode.node; camera.camera=[SCNCamera camera];
    camera.position=SCNVector3Make(0,0,10); [scene.rootNode addChildNode:camera];
    SCNGeometry *geometry=nil; SCNMaterial *material=nil; id<MTLTexture> tex=nil,boundTexture=nil;
    NSUInteger copies=([kind isEqual:@"copies"] || [kind isEqual:@"simulation"]) ? 2838 :
                      ([kind isEqual:@"one"] ? 1 : 0);
    if (copies) {
        const SCNVector3 vertices[]={{-.035f,-.035f,0},{.035f,-.035f,0},{0,.035f,0}};
        const SCNVector3 normals[]={{0,0,1},{0,0,1},{0,0,1}};
        const CGPoint uvs[]={{0,0},{1,0},{.5,1}};
        const uint16_t indices[]={0,1,2};
        SCNGeometrySource *v=[SCNGeometrySource geometrySourceWithVertices:vertices count:3];
        SCNGeometrySource *n=[SCNGeometrySource geometrySourceWithNormals:normals count:3];
        SCNGeometrySource *u=[SCNGeometrySource geometrySourceWithTextureCoordinates:uvs count:3];
        SCNGeometryElement *e=[SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:indices length:sizeof(indices)]
            primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:1 bytesPerIndex:2];
        geometry=[SCNGeometry geometryWithSources:@[v,n,u] elements:@[e]];
        material=SCNMaterial.material; material.lightingModelName=SCNLightingModelConstant;
        MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
            width:1 height:1 mipmapped:NO]; d.usage=MTLTextureUsageShaderRead; d.storageMode=MTLStorageModeShared;
        tex=[device newTextureWithDescriptor:d]; HCheck(tex);
        uint32_t white=UINT32_MAX; [tex replaceRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0 withBytes:&white bytesPerRow:4];
        material.diffuse.contents=tex; geometry.materials=@[material];
        boundTexture=material.diffuse.contents;
        HCheck(boundTexture!=nil);
        NSUInteger added=0;
        for (NSUInteger i=0;i<copies;i++) {
            SCNNode *node=SCNNode.node; node.geometry=geometry;
            if (copies>1) {
                NSUInteger x=i%66,z=i/66;
                node.position=SCNVector3Make(((float)x-32.5f)*.1f,((float)z-21.f)*.1f,0);
            }
            [scene.rootNode addChildNode:node]; ++added;
        }
        HCheck(added==copies && geometry.materials.count==1 && geometry.firstMaterial==material && material.diffuse.contents==boundTexture);
    }
    HSession *session=nil;
    if ([kind isEqual:@"simulation"]) {
        session=[[HSession alloc]initSimulationWithMapDirectory:map]; HCheck(session && session.world);
    }
    if (getenv("HARBOR_VARIANT")) Substitute(scene);
    NSUInteger verifiedNodes=0,sharedGeometry=0; __block SCNGeometry *shared=nil;
    if (copies) [scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *node,BOOL *stop) {
        if (node.geometry) {
            ++verifiedNodes;
            if (!shared) shared=node.geometry;
            if (node.geometry==shared && node.geometry.firstMaterial==material &&
                node.geometry.firstMaterial.diffuse.contents==boundTexture) ++sharedGeometry;
        }
    }];
    if (copies) HCheck(verifiedNodes==copies && sharedGeometry==copies);
    printf("MINIMUM %s nodes=%lu sharedGeometry=%lu sharedMaterial=%d sharedTexture=%d textureAllocatedSize=%lu\n",
           kind.UTF8String,verifiedNodes,(unsigned long)sharedGeometry,
           copies>0 && shared.firstMaterial==material,copies>0 && material.diffuse.contents==boundTexture,
           (unsigned long)(boundTexture ? boundTexture.allocatedSize : 0)); fflush(stdout);
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil]; renderer.scene=scene; renderer.pointOfView=camera;
    Draw(session,renderer,kind,NO);
    LedgerReport("minimum");
}
static void Launch(NSURL *map,NSURL *out) {
    HCheck([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:NULL]);
    SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;[scene.rootNode addChildNode:cam];
    id device=MTLCreateSystemDefaultDevice();HCheck(device);
    if (getenv("HARBOR_EARLY")) EarlyStart(device);
    ReviewedWorldScene *presentation=[[ReviewedWorldScene alloc]initWithParent:scene.rootNode device:device];
    StartSources(device);LedgerStart(device);PrepareResidentTarget(device);
    ResidentReceiptURL=[out URLByAppendingPathComponent:@"resident-stages.plist"];
    Measure(@"target");
    HSession *session=nil; @autoreleasepool {
        session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:cam parent:scene.rootNode worldScene:presentation];
    }
    HWorld *w=session.world;HCheck(w&&!session.insideLocalInterior);
    Measure(@"cpu");
    SCNRenderer *renderer=nil;
    @autoreleasepool {renderer=[SCNRenderer rendererWithDevice:device options:nil];renderer.scene=scene;renderer.pointOfView=cam;}
    @autoreleasepool {
        renderer.overlaySKScene=session.hud;
        [session tick:1.f/60 input:(HarborInput){0} viewport:ReviewSize];
    }
    @autoreleasepool {
        Settle(session,presentation,NULL);
        Measure(@"original");
        @autoreleasepool {Substitute(scene);}
        Measure(@"ready");Milestone("ready");
        Draw(session,renderer,@"twelve",YES);
    }
    printf("ROSTER %lu %lu\n",w.cars.count,w.npcs.count);
    HCheck(w.cars.count==330 && w.npcs.count==121);
    if(getenv("HARBOR_TURNS")) {
        simd_float4x4 initial=cam.simdTransform;
        const float angles[]={1.57079633f,3.14159265f,-1.57079633f,0.f};
        for(int step=0;step<8;step++) @autoreleasepool {
            simd_float4x4 pose=simd_mul(initial,simd_matrix4x4(simd_quaternion(angles[step%4],(simd_float3){0,1,0})));
            Settle(session,presentation,&pose);
            Draw(session,renderer,[NSString stringWithFormat:@"turn-%d",(step+1)*90],NO);
            if (step==3 || step==7) LedgerReport(step==3?"turn1":"turn2");
        }
    }
    if(getenv("HARBOR_DRIVE")) @autoreleasepool {Drive(session,presentation,renderer);}
    SaveResidentStages();
    weakSession=session;weakScene=scene;weakWorld=w;weakRenderer=renderer;
    renderer.overlaySKScene=nil;renderer.scene=nil;renderer.pointOfView=nil;
    [SCNTransaction flush];
}
int main(int argc,char **argv){@autoreleasepool {
    HCheck(argc==3);HTestAcquireReviewSlot();FSSetGame(@"HarborDistrict");BSPRegister(EngineRegistry.shared);
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*out=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    HCheck([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSString *minimum=NSProcessInfo.processInfo.environment[@"HARBOR_MINIMUM"];
    if (minimum.length) { MinimumRun(minimum,map); return 0; }
    int launches=getenv("HARBOR_RELOAD")?2:1;
    for (int i=0;i<launches;i++) {
        printf("LAUNCH %d\n",i+1);
        @autoreleasepool {Launch(map,[out URLByAppendingPathComponent:[NSString stringWithFormat:@"run-%d",i+1] isDirectory:YES]);}
        if (getenv("HARBOR_RELOAD") || getenv("HARBOR_HEAP")) {
            @autoreleasepool {
                [SCNTransaction flush];
                [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.75]];
            }
            @autoreleasepool {
                Measure(@"unloaded");
                printf("ALIVE session=%d scene=%d world=%d renderer=%d\n",!!weakSession,!!weakScene,!!weakWorld,!!weakRenderer);
                Milestone("unloaded");
            }
        }
    }
    return 0;
}}
