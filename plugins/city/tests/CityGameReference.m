#import "Review.h"
#import "route/Route.h"
#import <mach/mach.h>
#import <mach/mach_time.h>
#import <malloc/malloc.h>
#import <unistd.h>
#import <math.h>
#import <stdlib.h>
#import <string.h>

// MARK: - One live presentation and the same camera path for both renderers
static void Settle(LCCityScenery *scenery,id<HCityPresentation> presentation,SCNNode *camera,int frame) {
    for (int retry=0;retry<=1200;retry++) {
        if (retry) usleep(2500);
        [presentation updateCamera:camera viewport:(CGSize){SCWidth,SCHeight} time:0 vehicles:@[]];
        [SCNTransaction flush];
        if (scenery.buildingsReady) return;
    }
    ReviewRequire(NO,[NSString stringWithFormat:@"City stream did not settle at frame %d",frame]);
}

// Keep only identities between checkpoints. Retaining removed nodes here would
// also keep their materials, models and pooled buffers alive in the benchmark.
static NSSet *TraceCells(LCCityScenery *scenery,NSSet *previous,int frame) {
    NSMutableSet *cells=[NSMutableSet set];
    NSUInteger fixtures=0,entered=0,exited=0;
    for (SCNNode *node in scenery.node.childNodes) {
        if (![node.name isEqual:@"CityMap:terrain"]) continue;
        [cells addObject:[NSValue valueWithNonretainedObject:node]];
        for (SCNNode *child in node.childNodes)
            if ([child.name isEqual:@"CityMap:fixtures"]) fixtures++;
    }
    if (previous) {
        for (NSValue *cell in cells) if (![previous containsObject:cell]) entered++;
        for (NSValue *cell in previous) if (![cells containsObject:cell]) exited++;
        ReviewRequire(entered && exited,@"Route did not exercise cell streaming");
    }
    fprintf(stderr,"route_frame=%d terrain_cells=%lu fixture_roots=%lu entered=%lu exited=%lu ready=%d\n",
            frame,cells.count,fixtures,entered,exited,scenery.buildingsReady);
    return cells;
}

static void SaveFrame(id<MTLTexture> texture,NSString *backend,NSString *output,int shot) {
    NSMutableData *data=[NSMutableData dataWithLength:(NSUInteger)SCWidth*SCHeight*4];
    [texture getBytes:data.mutableBytes bytesPerRow:SCWidth*4
           fromRegion:MTLRegionMake2D(0,0,SCWidth,SCHeight) mipmapLevel:0];
    NSString *path=[output stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%d.bgra",backend,shot]];
    ReviewRequire([data writeToFile:path atomically:YES],[NSString stringWithFormat:@"Cannot write %@",path]);
}

// MARK: - Measurements
static double NowMS(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW)*1e-6; }
typedef struct { uint64_t footprint,allocated; } Memory;
static Memory SampleMemory(id<MTLDevice> device) {
    task_vm_info_data_t vm={0};
    mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    kern_return_t result=task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&count);
    ReviewRequire(result==KERN_SUCCESS,@"Cannot measure physical footprint");
    return (Memory){vm.phys_footprint,device.currentAllocatedSize};
}
static uint64_t SampleMalloc(void) {
    malloc_statistics_t stats={0};
    malloc_zone_statistics(malloc_default_zone(),&stats);
    return stats.size_in_use;
}
static void Inventory(int frame,id<MTLDevice> device) {
    Memory sample=SampleMemory(device);
    fprintf(stderr,"inventory_frame=%d phys=%llu malloc=%llu mtl=%llu\n",
            frame,sample.footprint,SampleMalloc(),sample.allocated);
}
static int CompareMS(const void *a,const void *b) {
    double x=*(const double *)a,y=*(const double *)b;
    return (x>y)-(x<y);
}
static double SortAndMedian(double *values) {
    qsort(values,SCIRouteFrames,sizeof(double),CompareMS);
    return (values[(SCIRouteFrames-1)/2]+values[SCIRouteFrames/2])*.5;
}

int main(int argc,const char **argv) { @autoreleasepool {
    BOOL capture=argc==4 && !strcmp(argv[3],"--capture");
    BOOL residency=argc==4 && !strcmp(argv[3],"--residency");
    BOOL inventory=argc==4 && !strcmp(argv[3],"--inventory");
    ReviewRequire(argc==3 || capture || residency || inventory,@"usage: CityGameReference MAP OUTPUT [--capture | --residency | --inventory]");
    double processStart=NowMS();
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    ReviewRequire(device!=nil,@"Metal unavailable");
    id<MTLCommandQueue> queue=[device newCommandQueue];
    ReviewRequire(queue!=nil,@"Cannot create Metal queue");
    NSError *error=nil;
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    NSString *output=@(argv[2]);
    ReviewRequire([NSFileManager.defaultManager createDirectoryAtPath:output withIntermediateDirectories:YES attributes:nil error:&error],error.localizedDescription?:@"Cannot create output directory");
    HSurvey *survey=[[HSurvey alloc]initWithDirectory:map error:&error];
    ReviewRequire(survey.city!=nil,error.localizedDescription?:@"Cannot load survey");
    if (inventory) Inventory(-2,device);
    SCNScene *scene=SCNScene.scene; SCNNode *camera=SCNNode.node; camera.camera=SCNCamera.camera;
#ifdef RC_METAL
    // Metal consumes the model nodes directly. Mounting them in a renderable
    // SCNScene without a SceneKit renderer retains changes across cell unloads.
    // Keep the scene for presentation settings such as fog only.
    SCNNode *root=SCNNode.node;
#else
    SCNNode *root=scene.rootNode;
#endif
    camera.camera.fieldOfView=57; camera.camera.projectionDirection=SCNCameraProjectionDirectionVertical;
    camera.camera.zNear=.1; camera.camera.zFar=900;
    camera.camera.wantsHDR=NO;
    camera.camera.wantsExposureAdaptation=NO;
    camera.camera.bloomIntensity=0;
    [root addChildNode:camera];
    WorldScene *worldScene=[[WorldScene alloc]initWithParent:root device:device];
    worldScene.commandQueue=queue;
    id<HCityPresentation> presentation=HCityPresentationCreate(survey.city,scene,root,worldScene,survey.gates);
    ReviewRequire(presentation!=nil,@"Cannot create production city presentation");
    LCCityScenery *scenery=(LCCityScenery *)worldScene.renderer;
    ReviewRequire(scenery!=nil,@"Production city scenery missing");
    MTLTextureDescriptor *td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB width:SCWidth height:SCHeight mipmapped:NO];
    td.storageMode=MTLStorageModeShared; td.usage=MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead;
    id<MTLTexture> color=[device newTextureWithDescriptor:td];
    ReviewRequire(color!=nil,@"Cannot allocate color target");
    td.pixelFormat=MTLPixelFormatDepth32Float; td.storageMode=MTLStorageModePrivate; td.usage=MTLTextureUsageRenderTarget;
    id<MTLTexture> depth=[device newTextureWithDescriptor:td];
    ReviewRequire(depth!=nil,@"Cannot allocate depth target");
    MTLRenderPassDescriptor *pass=MTLRenderPassDescriptor.renderPassDescriptor;
    pass.colorAttachments[0].texture=color; pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore; pass.colorAttachments[0].clearColor=MTLClearColorMake(.69,.80,.90,1);
    pass.depthAttachment.texture=depth;
    pass.depthAttachment.loadAction=MTLLoadActionClear; pass.depthAttachment.storeAction=MTLStoreActionDontCare; pass.depthAttachment.clearDepth=1;
#ifdef RC_METAL
    NSString *backend=@"hybrid";
    RCRenderer *renderer=[[RCRenderer alloc]initWithDevice:device queue:queue scene:scene root:root];
    ReviewRequire(renderer!=nil,@"Cannot create native route renderer");
#else
    NSString *backend=@"game";
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];
    renderer.scene=scene;
    renderer.pointOfView=camera;
    renderer.playing=YES;
#endif
    enum { Warmup=12 };
    double firstMS=0,cpu[SCIRouteFrames],submit[SCIRouteFrames],gpu[SCIRouteFrames],wall[SCIRouteFrames];
    Memory first={0},warm={0},finish={0};
    uint64_t peak=0;
    int shots=0;
    NSSet *previous=nil;
    int laps=residency ? 3 : 1;
    for (int iteration=0;iteration<Warmup+SCIRouteFrames*laps;iteration++) {
        int frame=iteration<Warmup ? 0 : (iteration-Warmup)%SCIRouteFrames+1;
        @autoreleasepool {
            SCPose pose=SCIView(frame);
            camera.simdPosition=pose.eye;
            [camera simdLookAt:pose.target up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
            double start=NowMS();
            Settle(scenery,presentation,camera,frame);
            double ready=NowMS();
            id<MTLCommandBuffer> command=[queue commandBuffer];
#ifdef RC_METAL
            [renderer render:command pass:pass camera:camera time:0];
#else
            [renderer renderAtTime:0 viewport:CGRectMake(0,0,SCWidth,SCHeight)
                     commandBuffer:command passDescriptor:pass];
#endif
            [command commit];
            double committed=NowMS();
            [command waitUntilCompleted];
            double end=NowMS();
            ReviewRequire(command.status==MTLCommandBufferStatusCompleted,
                          command.error.localizedDescription?:@"City frame failed");
            if (iteration==0) firstMS=end-processStart;
            if (frame) {
                cpu[frame-1]=committed-start;
                submit[frame-1]=committed-ready;
                gpu[frame-1]=(command.GPUEndTime-command.GPUStartTime)*1000;
                wall[frame-1]=end-start;
            }
            if (!iteration || frame==70 || frame==SCIRouteFrames)
                previous=TraceCells(scenery,previous,frame);
            if (capture && shots<SCIShotCount && frame==SCIShots[shots])
                SaveFrame(color,backend,output,shots++);
        }
        Memory sample=SampleMemory(device);
        peak=MAX(peak,sample.footprint);
        if (!iteration) first=sample;
        if (iteration==Warmup-1) warm=sample;
        if (inventory && iteration==0) Inventory(0,device);
        if (inventory && iteration==Warmup-1) Inventory(-1,device);
        if (inventory && (frame==40 || frame==70 || frame==SCIRouteFrames)) Inventory(frame,device);
        if (frame==SCIRouteFrames) {
            finish=sample;
            if (residency)
                printf("{\"lap\":%d,\"footprint\":%llu,\"allocated\":%llu}\n",
                       (iteration-Warmup+1)/SCIRouteFrames,finish.footprint,finish.allocated);
        }
    }
    if (residency) return 0;
    ReviewRequire(!capture || shots==SCIShotCount,@"Not all route views were captured");
    double frameMS=SortAndMedian(wall);
    printf("{\"backend\":\"%s\",\"device\":\"%s\","
           "\"first_bytes\":%llu,\"warm_bytes\":%llu,\"finish_bytes\":%llu,\"peak_bytes\":%llu,"
           "\"first_gpu_bytes\":%llu,\"gpu_bytes\":%llu,\"finish_gpu_bytes\":%llu,"
           "\"first_ms\":%.3f,\"cpu_ms\":%.3f,\"submit_ms\":%.3f,\"gpu_ms\":%.3f,"
           "\"frame_ms\":%.3f,\"p95_ms\":%.3f,\"max_ms\":%.3f}\n",
           backend.UTF8String,device.name.UTF8String,first.footprint,warm.footprint,finish.footprint,peak,
           first.allocated,warm.allocated,finish.allocated,firstMS,SortAndMedian(cpu),SortAndMedian(submit),
           SortAndMedian(gpu),frameMS,wall[(int)ceil(SCIRouteFrames*.95)-1],wall[SCIRouteFrames-1]);
    return 0;
} }
