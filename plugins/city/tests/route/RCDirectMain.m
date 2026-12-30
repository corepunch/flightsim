#import "Route.h"
#import <CommonCrypto/CommonDigest.h>
#import <mach/mach.h>
#import <mach/mach_time.h>
#import <malloc/malloc.h>
#import <poll.h>
#import <unistd.h>
#import <math.h>
#import <stdlib.h>
#import <string.h>

static double RCTimeMS(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) * 1e-6;
}

static void RCRequire(BOOL ok, NSString *message) {
    if (!ok) {
        fprintf(stderr, "direct: %s\n", message.UTF8String);
        exit(2);
    }
}

static int RCCompare(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}

static double RCMedian(double *values) {
    qsort(values, SCIRouteFrames, sizeof(double), RCCompare);
    return (values[(SCIRouteFrames-1)/2] + values[SCIRouteFrames/2]) * .5;
}

static uint64_t RCFootprint(void) {
    task_vm_info_data_t vm = {0};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    RCRequire(task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &count) == KERN_SUCCESS,
              @"Cannot measure footprint");
    return vm.phys_footprint;
}

static uint64_t RCMallocBytes(void) {
    malloc_statistics_t stats = {0};
    malloc_zone_statistics(malloc_default_zone(), &stats);
    return stats.size_in_use;
}

static void RCSave(id<MTLTexture> texture, NSString *output, int shot) {
    NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)SCWidth * SCHeight * 4];
    [texture getBytes:data.mutableBytes bytesPerRow:SCWidth * 4
           fromRegion:MTLRegionMake2D(0, 0, SCWidth, SCHeight) mipmapLevel:0];
    if (!output) {
        RCRequire(fwrite(data.bytes,1,data.length,stdout)==data.length,@"Cannot stream BGRA frame");
        return;
    }
    NSString *path = [output stringByAppendingPathComponent:
        [NSString stringWithFormat:@"native-%d.bgra", shot]];
    RCRequire([data writeToFile:path atomically:YES], [NSString stringWithFormat:@"Cannot write %@", path]);
}

static void RCInventory(int frame, RCPStats stats, id<MTLDevice> device) {
    fprintf(stderr,
            "inventory_frame=%d phys=%llu malloc=%llu mtl=%llu vertices=%llu indices=%llu heaps=%llu texture_bytes=%llu targets=%llu active_meshes=%llu index_file=%llu\n",
            frame, RCFootprint(), RCMallocBytes(), (unsigned long long)device.currentAllocatedSize,
            stats.vertices, stats.indices, stats.heaps, stats.textures, stats.targets,
            stats.activeMeshes, stats.indexFile);
}

static NSString *RCFrameDigest(id<MTLTexture> texture,NSMutableData *readback) {
    [texture getBytes:readback.mutableBytes bytesPerRow:SCWidth*4
           fromRegion:MTLRegionMake2D(0,0,SCWidth,SCHeight) mipmapLevel:0];
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(readback.bytes,(CC_LONG)readback.length,hash);
    char hex[2*CC_SHA256_DIGEST_LENGTH+1];
    for (NSUInteger i=0;i<sizeof(hash);i++) snprintf(hex+2*i,3,"%02x",hash[i]);
    return @(hex);
}

// The observer reads only completed frames, after their autorelease pool
// drains. An optional pipe handshake lets footprint inspect this same step.
static void RCMemory(int step,int frame,id<MTLDevice> device,RCDirect *renderer,
                     id<MTLTexture> color,id<MTLTexture> depth,BOOL observe,double gpuMS) {
    RCPStats s={0};
    if (renderer) @autoreleasepool { s=[renderer memoryStats]; }
    task_vm_info_data_t vm={0};
    mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    RCRequire(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&count)==KERN_SUCCESS &&
              count>=TASK_VM_INFO_REV3_COUNT,@"Cannot read process ledger");
    malloc_statistics_t heap={0};
    malloc_zone_statistics(NULL,&heap);
    printf("step=%d frame=%d phys=%llu high_water=%lld graphics=%lld compressed=%llu "
           "malloc=%zu malloc_reserved=%zu metal=%zu color=%zu depth=%zu shadow=%llu "
           "textures=%llu texture_count=%u vertices=%llu indices=%llu geometry=%llu "
           "vertex_count=%llu index_count=%llu color_tables=%llu "
           "color_triangles=%llu shadow_triangles=%llu "
           "model_bytes=%llu heap_used=%llu heaps=%llu sky_indices=%llu uniforms=%llu "
           "meshes=%llu draws=%u shadow_draws=%u draw_list=%llu pipelines=%u index_file=%llu gpu_ms=%.6f balcony_slabs=%u\n",
           step,frame,vm.phys_footprint,vm.ledger_phys_footprint_peak,vm.ledger_tag_graphics_footprint,
           vm.compressed,heap.size_in_use,heap.size_allocated,device.currentAllocatedSize,
           color.allocatedSize,depth.allocatedSize,s.shadow,s.textures,s.textureCount,s.vertices,s.indices,
           s.geometry,s.vertexCount,s.indexCount,s.colorTables,s.colorTriangles,s.shadowTriangles,
           s.modelBytes,s.heapUsed,s.heaps,s.skyIndices,s.uniforms,s.activeMeshes,
           s.drawCalls,s.shadowCalls,s.drawList,s.programs,s.indexFile,gpuMS,s.slabs);
    fflush(stdout);
    if (observe) {
        struct pollfd input={.fd=STDIN_FILENO,.events=POLLIN};
        RCRequire(poll(&input,1,20000)>0 && getchar()=='\n',@"Missing memory observer");
    }
}

// MARK: - Parked-car A/B
static int RCStreetComparison(const char **argv,RCDirect *renderer,id<MTLCommandQueue> queue,
                  MTLRenderPassDescriptor *pass,NSString *pack,NSString *output) {
    // Match the Street captures in their original order, including LOD history.
    static const SCPose early[]={
        {{-124,3.5,58},{-116,2.8,31}}, {{-118.55,2.15,40.85},{-113.45,.96,36.8}},
        {{-121,7.6,23},{-113.8,2.8,38.5}}, {{-131,5.3,47},{-106,3.75,30.8}},
        {{-119.65,2.3,37.6},{-113.35,.95,36.8}}, {{-125,31,64},{-121,1,32}}
    };
    static const SCPose late[]={
        {{-122,2.45,57},{-116,2.8,25}}, {{-131,4.9,34.3},{-105,5.2,23}},
        {{-121,7.2,20.5},{-111,3.7,38}}, {{-125,31,64},{-121,1,32}}
    };
    // Use real survey lights in the next block. The ten original car
    // views remain first so their streaming and LOD history stay intact.
    static const SCPose lights[]={
        {{-100.5,4.6,116},{-94.5,1.25,124}},
        {{-90.6,5.5,129.4},{-95.1,.9,124.4}},
        {{-117,2.7,136.5},{-109,1.3,140}}
    };
    BOOL props=!strcmp(argv[3],"--props");
    BOOL first=!strcmp(argv[4],"1639"),pairs=!strcmp(argv[5],"pairs"),on=!strcmp(argv[5],"on");
    BOOL lamps=props && first && !strcmp(argv[5],"lamps");
    BOOL cameraViews=props && !strcmp(argv[5],"views");
    RCRequire((first || !strcmp(argv[4],"1718")) && (pairs || on || lamps || cameraViews || !strcmp(argv[5],"off")),
              @"Expected --cars or --props with 1639|1718 and off|on|pairs, --props views or --props 1639 lamps");
    id<MTLTexture> color=pass.colorAttachments[0].texture,depth=pass.depthAttachment.texture;
    RCRequire([NSFileManager.defaultManager fileExistsAtPath:[pack stringByAppendingPathComponent:@"parked.bin"]],
              @"Missing parked-car pack");
    if (props || pairs || on) @autoreleasepool { [renderer prepareParkedShadows:pack]; }
    if (cameraViews) {
        // Replay survey coordinates in both packs without moving any fixtures.
        renderer.parkedShadows=renderer.propShadows=YES;
        int shot=0;
        float x,y,z,u,v,w;
        int fields;
        while ((fields=scanf("%f %f %f %f %f %f",&x,&y,&z,&u,&v,&w))!=EOF) @autoreleasepool {
            RCRequire(fields==6 && shot<32,@"Expected up to 32 eye and target pairs");
            SCPose pose={{x,y,z},{u,v,w}};
            simd_float3 ray=pose.target-pose.eye;
            RCRequire(isfinite(simd_length_squared(ray)) && simd_length_squared(ray.xz)>1e-8f,
                      @"Invalid prop camera");
            [renderer update:pose];
            id<MTLCommandBuffer> cb=[queue commandBuffer];
            [renderer render:cb pass:pass];
            [cb commit]; [cb waitUntilCompleted];
            RCRequire(cb.status==MTLCommandBufferStatusCompleted,cb.error.localizedDescription ?: @"Prop view failed");
            RCSave(color,output,shot++);
        }
        RCRequire(shot>0,@"Expected prop camera coordinates on stdin");
        return 0;
    }
    if (lamps) {
        // Survey lamp at (-99, 127). Inspect the head, street and both
        // sides of the 22 m camera-depth transition with identical receivers.
        const SCPose review[]={
            {{-103,2.4,122.5},{-99,2.1,126.5}},
            {{-100.5,4.35,127.6},{-99,3.85,126.6}},
            {{-100.4,3.25,124.9},{-99,3.86,126.4}},
            lights[1],
            {{-77.8,2.3,121.5},{-99,2.1,127}},
            {{-77.6,2.3,121.5},{-99,2.1,127}}
        };
        renderer.parkedShadows=renderer.propShadows=YES;
        for (unsigned i=0;i<sizeof(review)/sizeof(*review);i++) {
            for (unsigned active=0;active<2;active++) @autoreleasepool {
                renderer.omit=active ? 0 : RCOmitLamps;
                [renderer update:review[i]];
                id<MTLCommandBuffer> cb=[queue commandBuffer];
                [renderer render:cb pass:pass];
                [cb commit]; [cb waitUntilCompleted];
                RCRequire(cb.status==MTLCommandBufferStatusCompleted,cb.error.localizedDescription ?: @"Lamp frame failed");
                RCSave(color,output,2*i+active);
            }
        }
        return 0;
    }
    fprintf(stderr,"device=%s parked_bytes=%zu volume_triangles=%zu\n",
            queue.device.name.UTF8String,renderer.parkedBytes,renderer.parkedTriangles);
    int views=first ? sizeof(early)/sizeof(*early) : sizeof(late)/sizeof(*late);
    int count=views+(props && first ? sizeof(lights)/sizeof(*lights) : 0);
    for (int i=0;i<count;i++) {
        SCPose pose=i>=views ? lights[i-views] : (first ? early[i] : late[i]);
        // Warm both states, time frames in alternating ABBA/BAAB blocks, then read
        // back two additional frames. Memory-only processes never read pixels.
        int warm=12,measured=pairs ? 128 : 4;
        for (int j=-warm;j<measured+(pairs ? 2 : 0);j++) {
            BOOL active=pairs ? (((j&3)==1 || (j&3)==2) != !!(j&4)) : on;
            double ms;
            @autoreleasepool {
                renderer.parkedShadows=props || active;
                // Keep both states resident for timing. Memory trials run
                // independently with only the requested interactions.
                renderer.propShadows=props && (pairs || on);
                [renderer update:pose];
                renderer.propShadows=props && active;
                id<MTLCommandBuffer> cb=[queue commandBuffer];
                [renderer render:cb pass:pass];
                [cb commit]; [cb waitUntilCompleted];
                RCRequire(cb.status==MTLCommandBufferStatusCompleted,cb.error.localizedDescription ?: @"Car frame failed");
                ms=(cb.GPUEndTime-cb.GPUStartTime)*1000+renderer.visibilityGPUTime;
                if (pairs && j>=measured) RCSave(color,output,2*i+active);
            }
            if (!pairs) RCMemory(i*(warm+measured)+j+warm,i+1,queue.device,renderer,color,depth,NO,ms);
            else if (j>=0 && j<measured) printf("%d %d %d %.6f\n",i,j,active,ms);
        }
        if (props) fprintf(stderr,"view=%d objects=%zu lamps=%zu calls=%zu triangles=%zu bytes=%zu\n",
            i,renderer.propInstances,renderer.lampInstances,renderer.propDraws,renderer.propTriangles,renderer.propBytes);
    }
    return 0;
}

// MARK: - Matched animated frames
static int RCWalkComparison(const char *mode,unsigned crowd,BOOL combined,RCDirect *renderer,id<MTLCommandQueue> queue,
                    MTLRenderPassDescriptor *pass,NSString *pack,NSString *output,NSString *map) {
    BOOL compare=combined && !strcmp(mode,"compare");
    BOOL pairs=compare || !strcmp(mode,"pairs"),capture=!strcmp(mode,"capture"),samples=!strcmp(mode,"samples");
    BOOL on=!strcmp(mode,"on"),timing=combined && !strcmp(mode,"timing");
    BOOL memory=combined ? !strcmp(mode,"memory") : on || !strcmp(mode,"off");
    BOOL stream=combined && !strcmp(mode,"stream");
    BOOL breakdown=combined && !strcmp(mode,"breakdown");
    BOOL volumes=[NSProcessInfo.processInfo.environment[@"CITY_BUILDING_SHADOWS"] isEqual:@"volume"];
    BOOL props=combined && volumes && !strcmp(mode,"prop-cost");
    if (combined) RCRequire(timing || memory || samples || stream || breakdown || props || compare || (pairs && volumes),
        @"Expected --all-shadows timing|memory|samples|stream|breakdown|compare or pairs|prop-cost with volumes");
    else RCRequire(pairs || capture || samples || memory,@"Expected --walk pairs|off|on|capture|samples");
    @autoreleasepool { [renderer prepareWalker:pack crowd:crowd combined:combined]; }
    RCDirect *control=renderer,*candidate=nil;
    if (compare) @autoreleasepool {
        NSString *other=NSProcessInfo.processInfo.environment[@"CITY_COMPARE_PACK"];
        RCRequire(other.length && ![other isEqual:pack],@"Expected a second crossing pack in CITY_COMPARE_PACK");
        candidate=[[RCDirect alloc] initWithDevice:queue.device queue:queue directory:other map:map];
        RCRequire(candidate!=nil,@"Cannot open comparison pack");
        [candidate prepareWalker:other crowd:crowd combined:YES];
    }
    fprintf(stderr,"device=%s frames=%d fps=%d walkers=%zu\n",queue.device.name.UTF8String,RCWalkFrames,RCWalkFPS,
            renderer.walker.count);
    id<MTLTexture> color=pass.colorAttachments[0].texture,depth=pass.depthAttachment.texture;
    static const RCShadowOmission omissions[]={0,RCOmitBuildings,RCOmitParked,RCOmitProps,RCOmitPeople,
        RCOmitCasters,RCOmitCasters|RCOmitResolve,RCProbePeopleScissor,RCOmitLamps,RCOmitOtherProps};
    int variants=volumes ? sizeof(omissions)/sizeof(*omissions) : 6;
    for (int i=0;i<RCWalkFrames;i++) {
        if (samples && i!=0 && i!=37 && i!=74 && i!=(combined ? RCWalkFrames-1 : 129)) continue;
        // Reverse ABBA on alternate blocks. Both states see exactly the same
        // skeleton, route distance, receiver geometry and tracking camera.
        int warm=(((timing || breakdown || props) && !i) || (pairs && i%(RCWalkFrames/2)==0)) ? 12 : 0;
        int repeats=breakdown ? variants*4 : pairs ? 16 : combined ? 1 : capture || samples ? 2 : 1;
        NSData *costs=nil;
        for (int j=-warm;j<repeats;j++) @autoreleasepool {
            BOOL reverse=!!(j&4) != !!(i&1);
            BOOL active=memory ? on : pairs ? (((j&3)==1 || (j&3)==2) != reverse) : j==1;
            // Both packs replay the same camera. Keep their buffers independent.
            if (compare) renderer=active ? candidate : control;
            else if (combined && pairs) renderer.walker.simpleProxy=active;
            SCPose pose=[renderer walkFrame:i shadows:combined || active verify:capture || samples || stream];
            [renderer update:pose];
            int variant=0;
            if (props && !j) {
                costs=renderer.propCosts;
                variants=2+(int)(costs.length/sizeof(RCPropCost));
                repeats=variants*4;
            }
            if ((breakdown || props) && j>=0) {
                // Rotate a forward/reverse sweep to balance order at each pose.
                int k=j%variants;
                if ((j/variants)&1) k=variants-1-k;
                variant=(k+i+j/(variants*2))%variants;
                renderer.omit=props ? (variant==1 ? RCOmitOtherProps : 0) : omissions[variant];
                if (props) renderer.omitPropModel=variant<2 ? 0 : ((const RCPropCost *)costs.bytes)[variant-2].model+1;
            }
            id<MTLCommandBuffer> cb=[queue commandBuffer];
            [renderer render:cb pass:pass];
            [cb commit];
            // Both the animated vertices and the shadow staging slot are
            // reused only after this frame has completed.
            [cb waitUntilCompleted];
            RCRequire(cb.status==MTLCommandBufferStatusCompleted,cb.error.localizedDescription ?: @"Walk frame failed");
            double ms=(cb.GPUEndTime-cb.GPUStartTime)*1000+renderer.visibilityGPUTime;
            if (memory) {
                RCMemory(i,i+1,queue.device,renderer,color,depth,NO,ms);
                if (combined) fprintf(stderr,"pose=%d props=%zu lamps=%zu walker_tris=%zu walker_bytes=%zu walker_ms=%.6f "
                    "prop_tris=%zu lamp_tris=%zu lamp_sides=%zu\n",
                    i,renderer.propInstances,renderer.lampInstances,renderer.walker.volume.triangles,
                    renderer.walker.volume.bytes,renderer.walker.shadowMS,renderer.propTriangles,renderer.lampTriangles,renderer.lampSides);
            } else if (props) {
                if (j>=0) {
                    RCPropCost row=variant<2 ? (RCPropCost){0} : ((const RCPropCost *)costs.bytes)[variant-2];
                    printf("%d %d %.6f %u %u %u %u %u\n",i,variant<2 ? -1-variant : (int)row.model,
                           ms,row.instances,row.draws,row.triangles,row.sides,row.bytes);
                }
            } else if (breakdown) {
                if (j>=0) printf("%d %u %.6f %.6f\n",i,renderer.omit,ms,renderer.visibilityGPUTime);
            } else if (timing) {
                if (j>=0) printf("%d %.6f\n",i,ms);
            } else if (stream) RCSave(color,nil,i);
            else if (capture || samples) RCSave(color,output,combined ? i : 2*i+active);
            else if (j>=0) printf("%d %d %d %.6f %.6f %zu %zu\n",i,j,active,ms,renderer.walker.shadowMS,
                                  renderer.walker.volume.triangles,renderer.walker.volume.bytes);
        }
    }
    return 0;
}

// MARK: - Standard route
static int RCRoute(int argc,const char **argv,id<MTLDevice> device,id<MTLCommandQueue> queue,
                   double launch,BOOL memory,BOOL observe) {
    @autoreleasepool {
        BOOL cars=argc==6 && (!strcmp(argv[3],"--cars") || !strcmp(argv[3],"--props"));
        BOOL walk=argc==5 && !strcmp(argv[3],"--walk");
        BOOL crowd=argc==6 && !strcmp(argv[3],"--crowd");
        BOOL combined=argc==5 && !strcmp(argv[3],"--all-shadows");
        BOOL capture = argc == 4 && !strcmp(argv[3], "--capture");
        BOOL residency = argc == 4 && !strcmp(argv[3], "--residency");
        BOOL inventory = argc == 4 && !strcmp(argv[3], "--inventory");
        BOOL textures = argc == 4 && !strcmp(argv[3], "--textures");
        BOOL profile = argc == 4 && !strcmp(argv[3], "--profile");
        RCRequire(argc == 3 || cars || walk || crowd || combined || capture || residency || inventory || textures || memory || profile,
                  @"usage: RCDirect MAP OUTPUT [--capture | --residency | --inventory | --textures | --profile | --memory [--observe] | --cars TIME MODE | --props TIME MODE | --walk MODE | --crowd COUNT MODE | --all-shadows MODE]");
        NSString *output = @(argv[2]);
        NSError *error = nil;
        RCRequire([NSFileManager.defaultManager createDirectoryAtPath:output
            withIntermediateDirectories:YES attributes:nil error:&error],
            error.localizedDescription ?: @"Cannot create output directory");
        if (inventory) RCInventory(-2, (RCPStats){0}, device);
        NSString *pack = NSProcessInfo.processInfo.environment[@"CITY_ROUTE_PACK"] ?: @"build/CityRoute/Pack";
        RCDirect *renderer;
        @autoreleasepool {
            renderer = [[RCDirect alloc] initWithDevice:device queue:queue directory:pack map:@(argv[1])];
        }
        RCRequire(renderer != nil, @"Cannot open native city pack");
        if (memory) RCMemory(-2,-1,device,renderer,nil,nil,observe,0);

        MTLTextureDescriptor *descriptor = [MTLTextureDescriptor
            texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB
            width:SCWidth height:SCHeight mipmapped:NO];
        descriptor.storageMode = MTLStorageModeShared;
        descriptor.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        id<MTLTexture> color = [device newTextureWithDescriptor:descriptor];
        RCRequire(color != nil, @"Cannot allocate color target");
        descriptor.pixelFormat = MTLPixelFormatDepth32Float;
        // Each pass clears and discards depth independently. Tile GPUs
        // need no persistent backing between visibility and color.
        descriptor.storageMode = [device supportsFamily:MTLGPUFamilyApple1] ?
            MTLStorageModeMemoryless : MTLStorageModePrivate;
        descriptor.usage = MTLTextureUsageRenderTarget;
        id<MTLTexture> depth = [device newTextureWithDescriptor:descriptor];
        RCRequire(depth != nil, @"Cannot allocate depth target");
        MTLRenderPassDescriptor *pass = MTLRenderPassDescriptor.renderPassDescriptor;
        pass.colorAttachments[0].texture = color;
        pass.colorAttachments[0].loadAction = MTLLoadActionClear;
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        pass.colorAttachments[0].clearColor = MTLClearColorMake(.69, .80, .90, 1);
        pass.depthAttachment.texture = depth;
        pass.depthAttachment.loadAction = MTLLoadActionClear;
        pass.depthAttachment.storeAction = MTLStoreActionDontCare;
        pass.depthAttachment.clearDepth = 1;

        if (memory) RCMemory(-1,-1,device,renderer,color,depth,observe,0);
        if (cars) return RCStreetComparison(argv,renderer,queue,pass,pack,output);
        if (walk || combined) return RCWalkComparison(argv[4],combined ? RCWalkLimit : 0,combined,renderer,queue,pass,pack,output,@(argv[1]));
        if (crowd) {
            char *end=NULL;
            long count=strtol(argv[4],&end,10);
            RCRequire(!*end && count>0 && count<=RCWalkLimit,@"Expected --crowd 1..24 MODE");
            return RCWalkComparison(argv[5],(unsigned)count,NO,renderer,queue,pass,pack,output,@(argv[1]));
        }
        enum { Warmup = 12 };
        int laps = residency ? 3 : 1;
        double firstMS = 0, cpu[SCIRouteFrames], submit[SCIRouteFrames];
        double gpu[SCIRouteFrames], wall[SCIRouteFrames], update[SCIRouteFrames], probe[SCIRouteFrames];
        BOOL pixels=textures && [NSProcessInfo.processInfo.environment[@"CITY_ROUTE_PIXELS"] isEqual:@"1"];
        uint64_t first = 0, warm = 0, finish = 0, peak = 0;
        uint64_t firstGPU = 0, warmGPU = 0, finishGPU = 0;
        int shot = 0;
        if (profile) [renderer enableProfile];
        NSMutableArray *audit=(textures || profile) ? [NSMutableArray array] : nil;
        NSMutableData *readback=textures ? [NSMutableData dataWithLength:SCWidth*SCHeight*4] : nil;

        for (int iteration = 0; iteration < Warmup + SCIRouteFrames * laps; iteration++) {
            int frame = iteration < Warmup ? 0 : (iteration - Warmup) % SCIRouteFrames + 1;
            @autoreleasepool {
                SCPose pose = SCIView(frame);
                double start = RCTimeMS();
                [renderer update:pose];
                double ready = RCTimeMS();
                id<MTLCommandBuffer> command = [queue commandBuffer];
                [renderer render:command pass:pass];
                [command commit];
                double committed = RCTimeMS();
                [command waitUntilCompleted];
                double end = RCTimeMS();
                RCRequire(command.status == MTLCommandBufferStatusCompleted,
                          command.error.localizedDescription ?: @"Native city frame failed");
                if (iteration == 0) firstMS = end - launch;
                if (frame) {
                    cpu[frame - 1] = committed - start;
                    submit[frame - 1] = committed - ready;
                    update[frame - 1] = ready - start;
                    probe[frame - 1] = renderer.visibilityGPUTime;
                    gpu[frame - 1] = (command.GPUEndTime - command.GPUStartTime) * 1000 + probe[frame - 1];
                    wall[frame - 1] = end - start;
                }

                BOOL checkpoint = iteration == 0 || iteration == Warmup - 1 ||
                    frame == 40 || frame == 70 || frame == SCIRouteFrames;
                if (checkpoint && (inventory || iteration == 0 || frame == 70 || frame == SCIRouteFrames)) {
                    RCPStats stats = [renderer stats];
                    if (iteration == 0 || frame == 70 || frame == SCIRouteFrames) {
                        fprintf(stderr,
                                "route_frame=%d terrain_cells=%u fixture_roots=%u entered=%u exited=%u ready=1\n",
                                frame, stats.terrain, stats.detail, stats.entered, stats.exited);
                    }
                    if (inventory) RCInventory(iteration == Warmup - 1 ? -1 : frame, stats, device);
                }

                if (profile && (iteration==0 || frame)) {
                    NSMutableDictionary *row=[[renderer generationProfile] mutableCopy];
                    row[@"frame"]=@(frame);
                    row[@"frame_ms"]=@(end-start);
                    row[@"update_ms"]=@(ready-start);
                    row[@"submit_ms"]=@(committed-ready);
                    row[@"gpu_ms"]=@((command.GPUEndTime-command.GPUStartTime)*1000+renderer.visibilityGPUTime);
                    [audit addObject:row];
                }
                if (textures && (iteration==0 || frame)) {
                    NSMutableDictionary *row=[[renderer textureAudit] mutableCopy];
                    row[@"frame"]=@(frame);
                    row[@"visibility"]=[renderer visibilityAudit];
                    row[@"sha256"]=RCFrameDigest(color,readback);
                    if (pixels) {
                        NSString *name=[NSString stringWithFormat:@"native-%d.bgra",frame];
                        RCRequire([readback writeToFile:[output stringByAppendingPathComponent:name] atomically:NO],
                                  @"Cannot save frame audit");
                    }
                    [audit addObject:row];
                }
                if (capture && shot < SCIShotCount && frame == SCIShots[shot])
                    RCSave(color, output, shot++);
            }
            uint64_t footprint = RCFootprint();
            uint64_t allocated = device.currentAllocatedSize;
            if (iteration == 0) { first = footprint; firstGPU = allocated; }
            if (iteration == Warmup - 1) { warm = footprint; warmGPU = allocated; }
            if (frame == SCIRouteFrames) {
                finish = footprint;
                finishGPU = allocated;
                if (residency)
                    printf("{\"lap\":%d,\"footprint\":%llu,\"allocated\":%llu}\n",
                           (iteration - Warmup + 1) / SCIRouteFrames, finish, finishGPU);
            }
            peak = MAX(peak, footprint);
            if (memory) RCMemory(iteration,frame,device,renderer,color,depth,observe,frame ? gpu[frame-1] : 0);
        }
        if (textures || profile) {
            NSString *file=[output stringByAppendingPathComponent:profile ? @"profile.json" : @"texture-frames.json"];
            NSData *data=[NSJSONSerialization dataWithJSONObject:audit options:NSJSONWritingSortedKeys error:&error];
            RCRequire([data writeToFile:file options:NSDataWritingAtomic error:&error],
                      error.localizedDescription ?: @"Cannot write route audit");
            return 0;
        }
        if (residency || memory) return 0;
        RCRequire(!capture || shot == SCIShotCount, @"Not all route views were captured");
        int worst=0;
        for (int i=1;i<SCIRouteFrames;i++) if (wall[i]>wall[worst]) worst=i;
        double worstUpdate=update[worst];
        double turn[SCITurnFrames],sorted[SCIRouteFrames];
        memcpy(turn,wall,sizeof(turn));
        qsort(turn,SCITurnFrames,sizeof(double),RCCompare);
        unsigned late=0;
        for (int i=0;i<SCITurnFrames;i++) late+=turn[i]>1000./60;
        memcpy(sorted, wall, sizeof(wall));
        qsort(sorted, SCIRouteFrames, sizeof(double), RCCompare);
        printf("{\"backend\":\"native\",\"device\":\"%s\","
               "\"first_bytes\":%llu,\"warm_bytes\":%llu,\"finish_bytes\":%llu,\"peak_bytes\":%llu,"
               "\"first_gpu_bytes\":%llu,\"gpu_bytes\":%llu,\"finish_gpu_bytes\":%llu,"
               "\"first_ms\":%.3f,\"cpu_ms\":%.3f,\"submit_ms\":%.3f,\"gpu_ms\":%.3f,"
               "\"probe_gpu_ms\":%.3f,\"update_ms\":%.3f,\"worst_frame\":%d,\"worst_update_ms\":%.3f,"
               "\"turn_ms\":%.3f,\"turn_p95_ms\":%.3f,\"turn_max_ms\":%.3f,\"turn_late\":%u,"
               "\"frame_ms\":%.3f,\"p95_ms\":%.3f,\"max_ms\":%.3f}\n",
               device.name.UTF8String, first, warm, finish, peak, firstGPU, warmGPU, finishGPU,
               firstMS, RCMedian(cpu), RCMedian(submit), RCMedian(gpu),
               RCMedian(probe), RCMedian(update), worst+1, worstUpdate,
               (turn[(SCITurnFrames-1)/2]+turn[SCITurnFrames/2])*.5,
               turn[(int)ceil(SCITurnFrames*.95)-1], turn[SCITurnFrames-1], late, RCMedian(wall),
               sorted[(int)ceil(SCIRouteFrames * .95) - 1], sorted[SCIRouteFrames - 1]);
        return 0;
    }
}

int main(int argc,const char **argv) {
    @autoreleasepool {
        BOOL observe=argc==5 && !strcmp(argv[4],"--observe");
        BOOL memory=(argc==4 || observe) && !strcmp(argv[3],"--memory");
        if (argc==6 && (!strcmp(argv[3],"--cars") || !strcmp(argv[3],"--props")))
            memory=strcmp(argv[5],"pairs") && strcmp(argv[5],"lamps") && strcmp(argv[5],"views");
        if (argc==5 && !strcmp(argv[3],"--walk")) memory=!strcmp(argv[4],"on") || !strcmp(argv[4],"off");
        if (argc==6 && !strcmp(argv[3],"--crowd")) memory=!strcmp(argv[5],"on") || !strcmp(argv[5],"off");
        if (argc==5 && !strcmp(argv[3],"--all-shadows")) memory=!strcmp(argv[4],"memory");
        double launch=RCTimeMS();
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();
        RCRequire(device!=nil,@"Metal unavailable");
        int status;
        @autoreleasepool {
            __attribute__((objc_precise_lifetime)) id<MTLCommandQueue> queue=[device newCommandQueue];
            RCRequire(queue!=nil,@"Cannot create Metal queue");
            if (memory) RCMemory(-3,-1,device,nil,nil,nil,observe,0);
            status=RCRoute(argc,argv,device,queue,launch,memory,observe);
            if (memory) RCMemory(-4,-1,device,nil,nil,nil,observe,0);
        }
        if (memory) RCMemory(-5,-1,device,nil,nil,nil,observe,0);
        return status;
    }
}
