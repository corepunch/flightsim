// Built as a separate review. Reuse the stock setup, targets and counters.
#define main GrandMeridianMain
#import "../../games/harbor-district/tests/GrandMeridianReview.m"
#undef main
#import <mach/mach.h>
#include <malloc/malloc.h>
#include "variants.inc"
#include "ledger.inc"
#include "shaders.inc"

static __weak id weakSession,weakScene,weakRenderer,weakWorld;
static NSMutableSet<NSString *> *PhotoViews;
#import "../../sources/app/FinalHUD.m"
static FXFinalHUD *DirectHUD;
static FXTriangleHUD *Triangles;
static void RemoveCrop(SKNode *parent) {
    for(SKNode *node in parent.children.copy) {
        if ([node isKindOfClass:SKCropNode.class]) {
            SKNode *group=SKNode.node;group.position=node.position;group.zPosition=node.zPosition;
            for(SKNode *n in node.children.copy) {[n removeFromParent];[group addChild:n];}
            [node removeFromParent];[parent addChild:group];
        } else RemoveCrop(node);
    }
}
static void PhotoCheck(NSString *view) {
    const char *mode=getenv("HARBOR_PHOTO_MODE"),*folder=getenv("HARBOR_PHOTO_DIR"),*hour=getenv("HARBOR_FIXED_HOUR");
    if(!mode||!folder||!hour)return;
    if(!PhotoViews)PhotoViews=[NSMutableSet set];
    NSString *key=[NSString stringWithFormat:@"%s-%@",hour,view];
    if([PhotoViews containsObject:key])return;
    [PhotoViews addObject:key];
    id<MTLTexture> texture=ReviewPass.colorAttachments[0].texture;
    NSUInteger row=texture.width*4,size=row*texture.height;
    id<MTLBuffer> data=[ReviewDevice newBufferWithLength:size options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> commands=[ReviewQueue commandBuffer];
    id<MTLBlitCommandEncoder> blit=[commands blitCommandEncoder];
    [blit copyFromTexture:texture sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
               sourceSize:MTLSizeMake(texture.width,texture.height,1) toBuffer:data destinationOffset:0
   destinationBytesPerRow:row destinationBytesPerImage:size];
    [blit endEncoding];[commands commit];[commands waitUntilCompleted];
    HCheck(data&&commands.status==MTLCommandBufferStatusCompleted);
    NSString *path=[[NSString stringWithUTF8String:folder] stringByAppendingPathComponent:[key stringByAppendingString:@".rgba"]];
    if(!strcmp(mode,"control")) {
        HCheck([[NSData dataWithBytes:data.contents length:size] writeToFile:path atomically:YES]);
        printf("PHOTOREF %s %s %s %lu\n",mode,hour,view.UTF8String,(unsigned long)size);
        return;
    }
    NSData *reference=[NSData dataWithContentsOfFile:path];HCheck(reference.length==size);
    const uint8_t *a=reference.bytes,*b=data.contents;
    uint64_t changed=0,strong=0;unsigned worst=0;
    for(NSUInteger p=0;p<size;p+=4) {
        unsigned peak=0;
        for(unsigned c=0;c<4;c++){unsigned delta=(unsigned)abs((int)a[p+c]-(int)b[p+c]);if(delta>peak)peak=delta;}
        changed+=peak!=0;strong+=peak>8;if(peak>worst)worst=peak;
    }
    printf("PHOTODIFF %s %s %s pixels=%llu gt8=%llu max=%u\n",mode,hour,view.UTF8String,changed,strong,worst);
}
static NSUInteger MeshProgramNodes(SCNScene *scene) {
    __block NSUInteger count=0;
    [scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *node,BOOL *stop){
        for(SCNMaterial *material in node.geometry.materials) {
            if([material.program.vertexFunctionName isEqualToString:@"meshSurfaceVertex"]){++count;break;}
        }
    }];
    return count;
}
static void Measure(NSString *name) {
    SampleStartup(name);
    task_vm_info_data_t vm={0};
    mach_msg_type_number_t n=TASK_VM_INFO_COUNT;
    HCheck(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)==KERN_SUCCESS);
    printf("VM %s peak=%lld internal=%llu compressed=%llu external=%llu reusable=%llu resident=%llu device=%llu\n",
           name.UTF8String,(long long)vm.ledger_phys_footprint_peak,(unsigned long long)vm.internal,
           (unsigned long long)vm.compressed,(unsigned long long)vm.external,(unsigned long long)vm.reusable,
           (unsigned long long)vm.resident_size,(unsigned long long)vm.device);
    NSDictionary *r=ResidentStages[name];
    printf("MEM %s %llu %llu %llu %llu\n",name.UTF8String,[r[@"physicalBytes"] unsignedLongLongValue],
           [r[@"mallocLiveBytes"] unsignedLongLongValue],[r[@"deviceAllocatedBytes"] unsignedLongLongValue],
           [r[@"mallocAllocatedBytes"] unsignedLongLongValue]);fflush(stdout);
}
// No object walks, readbacks or allocator queries while timing these boundaries.
static void RailPhase(const char *phase) {
    task_vm_info_data_t vm={0};
    mach_msg_type_number_t n=TASK_VM_INFO_COUNT;
    HCheck(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)==KERN_SUCCESS);
    printf("RAIL phase=%s now=%llu peak=%lld metal=%lu\n",phase,(unsigned long long)vm.phys_footprint,
           (long long)vm.ledger_phys_footprint_peak,(unsigned long)ReviewDevice.currentAllocatedSize);
}
static void Milestone(const char *point) {
    LedgerReport(point);
    CountSources(point);Survivors(point);
    if (getenv("HARBOR_HEAP") && strcmp(point,"second")) {
        printf("HEAP %s\n",point);fflush(stdout);HCheck(getchar()!=EOF);
    }
}
static void Draw(HSession *session,SCNRenderer *renderer,NSString *name,BOOL first) {
    BOOL returning=[name isEqualToString:@"rail-return"];
    if (getenv("QA_TRIM")) {
        @autoreleasepool { malloc_zone_pressure_relief(NULL,0); }
        RailPhase("preframe");
    }
    double gpu=0;
    for(int frame=0;frame<12;frame++) {
        @autoreleasepool {
            id<MTLCommandBuffer> commands=[ReviewQueue commandBuffer];HCheck(commands);
            [renderer renderAtTime:session.world.elapsed viewport:CGRectMake(0,0,ReviewSize.width,ReviewSize.height)
                       commandBuffer:commands passDescriptor:ReviewPass];
            if(Triangles){
                HCheck(!session.hud && !renderer.overlaySKScene && [session.hudController isKindOfClass:HPolygonHUD.class]);
                HCheck([Triangles encodeHUD:(HPolygonHUD *)session.hudController buffer:commands output:ReviewPass.colorAttachments[0].texture]);
                HCheck(Triangles.vertexCount && Triangles.vertexCount%3==0 && Triangles.batchCount);
            }
            if (DirectHUD) {
                MTLRenderPassDescriptor *pass=[DirectHUD prepareDrawable:ReviewPass.colorAttachments[0].texture];
                HCheck(pass && pass.colorAttachments[0].texture.parentTexture==ReviewPass.colorAttachments[0].texture);
                HCheck(pass.stencilAttachment.texture.storageMode==MTLStorageModeMemoryless);
                if (getenv("HUD_RECOVER")) {
                    HCheck(![DirectHUD encodeScene:session.hud time:session.world.elapsed buffer:commands pass:nil]);
                    HCheck([DirectHUD encodeFallbackScene:session.hud time:session.world.elapsed buffer:commands output:ReviewPass.colorAttachments[0].texture]);
                } else HCheck([DirectHUD encodeScene:session.hud time:session.world.elapsed buffer:commands pass:pass]);
            }
            [commands commit];[commands waitUntilCompleted];HCheck(commands.status==MTLCommandBufferStatusCompleted);
            gpu+=commands.GPUEndTime-commands.GPUStartTime;
        }
        if (returning && !frame) RailPhase("rendered");
        if (first && !frame) {Measure(@"first");Milestone("first");}
        if (first && frame==1) Milestone("second");
    }
    Measure(name);
    if([name isEqual:@"turn-360"] && getenv("HARBOR_HEAP")) Milestone("panorama");
    if (!first && LedgerOn) { LedgerReport(name.UTF8String);CountSources(name.UTF8String); }
    if(!first){
        NSUInteger n=0;
        for(HCar *car in session.world.cars)if([session.world.physics rideFor:car.identifier])n++;
        printf("TEST physics %s active=%lu wheels=%lu\n",name.UTF8String,n,4*n);
        HCheck(n<=12);
    }
    if(Triangles)printf("TEST triangles %s vertices=%lu batches=%lu\n",name.UTF8String,Triangles.vertexCount,Triangles.batchCount);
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
#include "hud.inc"
#include "drive.inc"
#include "empty.inc"
#include "early.inc"
#include "owners.inc"
#include "sharing.inc"
static void Launch(NSURL *map,NSURL *out) {
    HCheck([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:NULL]);
    ResidentStages=[NSMutableDictionary dictionary];Measure(@"boot");
    id device=MTLCreateSystemDefaultDevice();HCheck(device);ReviewDevice=device;
    Measure(@"metal");
    if(getenv("HARBOR_WHITE")) EarlyStart(device);
    StartSources(device);LedgerStart(device);
    PrepareResidentTarget(device,YES,YES,NO);
    Measure(@"target");
    if(getenv("QA_CLEAR")){
        for(int i=0;i<12;i++)@autoreleasepool{
            id<MTLCommandBuffer> cb=[ReviewQueue commandBuffer];
            id<MTLRenderCommandEncoder> enc=[cb renderCommandEncoderWithDescriptor:ReviewPass];
            [enc endEncoding];[cb commit];[cb waitUntilCompleted];HCheck(cb.status==MTLCommandBufferStatusCompleted);
            if(!i)Measure(@"first");
        }
        Measure(@"twelve");return;
    }
    SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;[scene.rootNode addChildNode:cam];
    Measure(@"graph");
    ReviewedWorldScene *presentation=[[ReviewedWorldScene alloc]initWithParent:scene.rootNode device:device];
    Measure(@"presentation");
    ResidentReceiptURL=[out URLByAppendingPathComponent:@"resident-stages.plist"];
    if(getenv("HUD_CONTROL")){RenderControl(device,scene,cam);return;}
    HSession *session=nil; @autoreleasepool {
        session=[[HSession alloc]initWithMapDirectory:map questPack:nil checkpoints:NO checkpointDirectory:nil scene:scene camera:cam parent:scene.rootNode worldScene:presentation hudClass:getenv("HUD_TRIANGLES")?HPolygonHUD.class:HHUD.class];
    }
    HWorld *w=session.world;HCheck(w&&!session.insideLocalInterior);
    Measure(@"cpu");
    SCNRenderer *renderer=nil;
    @autoreleasepool {renderer=[SCNRenderer rendererWithDevice:device options:nil];renderer.scene=scene;renderer.pointOfView=cam;}
    @autoreleasepool {
        SKScene *hud=session.hud;
        if(getenv("HUD_UNBOUND")) hud=nil;
        if(getenv("HUD_EMPTY")) {
            hud=[SKScene sceneWithSize:ReviewSize];hud.backgroundColor=SKColor.clearColor;
            if(getenv("HUD_SHAPE")) {
                SKShapeNode *q=[SKShapeNode shapeNodeWithCircleOfRadius:50];
                q.position=CGPointMake(100,100);q.fillColor=SKColor.whiteColor;[hud addChild:q];
            }
        }
        if(getenv("HUD_UNCLIPPED")) RemoveCrop(hud);
        if(getenv("HUD_TRIANGLES") && session.hudController){
            NSURL *url=[NSURL fileURLWithPath:@"build/TriangleHUD.metallib"];
            id<MTLLibrary> lib=[ReviewDevice newLibraryWithURL:url error:NULL];
            Triangles=[[FXTriangleHUD alloc] initWithDevice:ReviewDevice library:lib];HCheck(Triangles);
        } else if(getenv("HUD_DIRECT")) {
            NSURL *url=[NSURL fileURLWithPath:@"build/FinalHUD.metallib"];
            id<MTLLibrary> lib=[ReviewDevice newLibraryWithURL:url error:NULL];
            HCheck(![[FXFinalHUD alloc]initWithDevice:ReviewDevice library:nil]);
            DirectHUD=[[FXFinalHUD alloc] initWithDevice:ReviewDevice library:lib];HCheck(DirectHUD);
            HCheck(![DirectHUD prepareDrawable:ReviewPass.depthAttachment.texture]);
        } else renderer.overlaySKScene=hud;
        [session tick:1.f/60 input:(HarborInput){0} viewport:ReviewSize];
    }
    @autoreleasepool {
        Settle(session,presentation,NULL);
        if(getenv("HUD_NO_SHADOW")) {
            SCNNode *sun=[scene.rootNode childNodeWithName:@"CityMap:sun" recursively:YES];
            HCheck(sun.light && sun.light.castsShadow);
            sun.light.castsShadow=NO;[SCNTransaction flush];
        }
        Measure(@"original");
        @autoreleasepool {
            if (getenv("HARBOR_EMPTY_MODELS")) AuditEmpty(scene,session,presentation,"ready");
            else Substitute(scene);
        }
        Measure(@"ready");Milestone("ready");
        if(getenv("HARBOR_LEDGER")) printf("MESH_PROGRAM_NODES %lu\n",(unsigned long)MeshProgramNodes(scene));
        Draw(session,renderer,@"twelve",YES);
        PhotoCheck(@"spawn");
    }
    NSUInteger rides=0;
    for(HCar *car in w.cars)if([w.physics rideFor:car.identifier])rides++;
    printf("TEST active chassis=%lu wheels=%lu\n",rides,4*rides);
    printf("ROSTER %lu %lu\n",w.cars.count,w.npcs.count);
    HCheck(w.cars.count==330 && w.npcs.count==121);
    AuditEmpty(scene,session,presentation,"drawn");
    void (^census)(void)=^{
        __block NSUInteger nodes=0,meshes=0,skins=0,lights=0;
        [scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
            ++nodes;meshes+=n.geometry!=nil;skins+=n.skinner!=nil;lights+=n.light!=nil;
        }];
        printf("COUNT nodes=%lu meshes=%lu skins=%lu lights=%lu hud=%d\n",nodes,meshes,skins,lights,!!session.hudController);
        if(getenv("QA_BLANK"))HCheck(!meshes && !skins);
    };
    if (getenv("QA_LINGER")) census();
    else if (!getenv("QA_NO_COUNT")) @autoreleasepool {census();}
    if(getenv("RAIL_STATIONS")) @autoreleasepool {
        LCCityMap *city=(LCCityMap *)w.city;
        NSArray *stations=city.elevatedRail[@"stations"];
        HCheck(stations.count>=3);
        simd_float4x4 original=cam.simdTransform;
        float railHeight=[city.elevatedRail[@"height"] floatValue];
        int circuits=getenv("RAIL_REPEAT")?atoi(getenv("RAIL_REPEAT")):1;
        for(int trip=1;trip<=circuits;trip++) @autoreleasepool {
        printf("RAIL trip=%d\n",trip);
        for(NSUInteger i=0;i<3;i++) {
            NSDictionary *station=stations[i];
            NSArray *point=station[@"center"],*direction=station[@"along"];
            simd_float2 center={(float)[point[0] doubleValue],(float)[point[1] doubleValue]};
            simd_float2 along=simd_normalize((simd_float2){(float)[direction[0] doubleValue],(float)[direction[1] doubleValue]});
            SCNNode *observer=SCNNode.node;
            observer.simdPosition=(simd_float3){center.x-along.x*36,railHeight+9,center.y-along.y*36};
            [observer simdLookAt:(simd_float3){center.x,railHeight+1.5f,center.y} up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
            simd_float4x4 pose=observer.simdTransform;
            Settle(session,presentation,&pose);
            NSString *name=[NSString stringWithFormat:@"station-%lu",(unsigned long)i];
            Draw(session,renderer,name,NO);
            PhotoCheck(name);
            printf("RAIL %s center=%.2f,%.2f height=%.2f\n",name.UTF8String,center.x,center.y,railHeight);fflush(stdout);
        }
        RailPhase("leaving");
        Settle(session,presentation,&original);
        RailPhase("assembled");
        Draw(session,renderer,@"rail-return",NO);
        printf("RAIL rail-return\n");fflush(stdout);
        }
    }
    if (getenv("HARBOR_COMPARE_TICKS")) {
        CompareTicks(session,cam,out);
        AuditEmpty(scene,session,presentation,"ticks240");
    }
    if(getenv("HUD_MAP") && Triangles)@autoreleasepool{
        const float initial=w.elapsed;
        HPolygonHUD *hud=(HPolygonHUD *)session.hudController;
        HCheck(!hud.mapOpen);
        [hud pointerClick:CGPointMake(92/hud.size.width,102/hud.size.height)];
        HCheck(hud.mapOpen);
        [session tick:0 input:(HarborInput){0} viewport:ReviewSize];
        HCheck(!CGRectIsEmpty(hud.pane) && renderer.scene.paused && w.elapsed==initial);
        Draw(session,renderer,@"map",NO);
        [hud moveMapCursor:CGPointMake(12,12)];[hud confirmMapWaypoint];HCheck(hud.waypoint);
        [hud zoomMap:.3];[hud pointerMagnify:.15 at:CGPointMake(.4,.4)];
        [hud pointerDown:CGPointMake(.3,.4)];[hud pointerDrag:CGPointMake(.4,.5)];[hud pointerUp:CGPointMake(.4,.5)];
        [session tick:0 input:(HarborInput){0} viewport:CGSizeMake(959,721)];
        Draw(session,renderer,@"zoom",NO);
        [hud clearMapWaypoint]; HCheck(!hud.waypoint);
        hud.mapOpen=NO;
        [session tick:0 input:(HarborInput){0} viewport:ReviewSize];
        HCheck(!renderer.scene.paused && w.elapsed==initial);
        Draw(session,renderer,@"resume",NO);
        printf("TEST triangle HUD pointer, overview, waypoint, resize, zoom, drag, clear and resume\n");
    }else if(getenv("HUD_MAP")) ExerciseMap(session,renderer);
    if(getenv("HARBOR_TURNS")) {
        simd_float4x4 initial=cam.simdTransform;
        const float angles[]={1.57079633f,3.14159265f,-1.57079633f,0.f};
        for(int step=0;step<(getenv("HARBOR_PHOTO_MODE") ? 4 : 8);step++) @autoreleasepool {
            simd_float4x4 pose=simd_mul(initial,simd_matrix4x4(simd_quaternion(angles[step%4],(simd_float3){0,1,0})));
            Settle(session,presentation,&pose);
            Draw(session,renderer,[NSString stringWithFormat:@"turn-%d",(step+1)*90],NO);
            PhotoCheck([NSString stringWithFormat:@"turn-%d",(step%4+1)*90]);
            if (step==3 || step==7) LedgerReport(step==3?"turn1":"turn2");
        }
    }
    if(getenv("HARBOR_DRIVE")) @autoreleasepool {Drive(session,presentation,renderer);}
    if (getenv("HARBOR_WHITE")) EarlyReport();
    if (getenv("HARBOR_CENSUS")) @autoreleasepool { Producers(session,scene,presentation,cam); }
    if (getenv("HARBOR_SHARING")) @autoreleasepool { Sharing(session); }
    if(getenv("HARBOR_FIXTURES")) {
        LCCityMap *city=(LCCityMap *)w.city;
        NSDictionary *cells=[city valueForKey:@"cells"];
        NSUInteger layers=0;
        for(id cell in cells.allValues) for(NSString *key in @[@"decks",@"rails",@"underways"]) if([cell valueForKey:key]) ++layers;
        printf("TEST fixtures=%lu size=%lu cells=%lu layers=%lu\n",city.fixtures.count,class_getInstanceSize(LCFixture.class),cells.count,layers);
    }
    SaveResidentStages();
    weakSession=session;weakScene=scene;weakWorld=w;weakRenderer=renderer;
    DirectHUD=nil;Triangles=nil;
    renderer.overlaySKScene=nil;renderer.scene=nil;renderer.pointOfView=nil;
    [SCNTransaction flush];
}
#include "simulation.inc"
int main(int argc,char **argv){@autoreleasepool {
    HCheck(argc==3);HTestAcquireReviewSlot();FSSetGame(@"HarborDistrict");BSPRegister(EngineRegistry.shared);
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*out=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    HCheck([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:NULL]);
    if (getenv("SIMULATION_ONLY")) { SimulationTrial(map,out);return 0; }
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
