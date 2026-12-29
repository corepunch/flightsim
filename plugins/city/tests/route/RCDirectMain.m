#import "Route.h"
#import <CommonCrypto/CommonDigest.h>
#import <mach/mach.h>
#import <mach/mach_time.h>
#import <malloc/malloc.h>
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

int main(int argc, const char **argv) {
    @autoreleasepool {
        BOOL capture = argc == 4 && !strcmp(argv[3], "--capture");
        BOOL residency = argc == 4 && !strcmp(argv[3], "--residency");
        BOOL inventory = argc == 4 && !strcmp(argv[3], "--inventory");
        BOOL textures = argc == 4 && !strcmp(argv[3], "--textures");
        RCRequire(argc == 3 || capture || residency || inventory || textures,
                  @"usage: RCDirect MAP OUTPUT [--capture | --residency | --inventory | --textures]");
        double launch = RCTimeMS();
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        RCRequire(device != nil, @"Metal unavailable");
        id<MTLCommandQueue> queue = [device newCommandQueue];
        RCRequire(queue != nil, @"Cannot create Metal queue");
        NSString *output = @(argv[2]);
        NSError *error = nil;
        RCRequire([NSFileManager.defaultManager createDirectoryAtPath:output
            withIntermediateDirectories:YES attributes:nil error:&error],
            error.localizedDescription ?: @"Cannot create output directory");
        if (inventory) RCInventory(-2, (RCPStats){0}, device);
        NSString *pack = @"build/CityRoute/Pack";
        RCDirect *renderer = [[RCDirect alloc] initWithDevice:device queue:queue directory:pack map:@(argv[1])];
        RCRequire(renderer != nil, @"Cannot open native city pack");

        MTLTextureDescriptor *descriptor = [MTLTextureDescriptor
            texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB
            width:SCWidth height:SCHeight mipmapped:NO];
        descriptor.storageMode = MTLStorageModeShared;
        descriptor.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        id<MTLTexture> color = [device newTextureWithDescriptor:descriptor];
        RCRequire(color != nil, @"Cannot allocate color target");
        descriptor.pixelFormat = MTLPixelFormatDepth32Float;
        descriptor.storageMode = MTLStorageModePrivate;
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

        enum { Warmup = 12 };
        int laps = residency ? 3 : 1;
        double firstMS = 0, cpu[SCIRouteFrames], submit[SCIRouteFrames];
        double gpu[SCIRouteFrames], wall[SCIRouteFrames];
        uint64_t first = 0, warm = 0, finish = 0, peak = 0;
        uint64_t firstGPU = 0, warmGPU = 0, finishGPU = 0;
        int shot = 0;
        NSMutableArray *audit=textures ? [NSMutableArray array] : nil;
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
                    gpu[frame - 1] = (command.GPUEndTime - command.GPUStartTime) * 1000;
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

                if (textures && (iteration==0 || frame)) {
                    NSMutableDictionary *row=[[renderer textureAudit] mutableCopy];
                    row[@"frame"]=@(frame);
                    row[@"sha256"]=RCFrameDigest(color,readback);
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
        }
        if (textures) {
            NSString *file=[output stringByAppendingPathComponent:@"texture-frames.json"];
            NSData *data=[NSJSONSerialization dataWithJSONObject:audit options:NSJSONWritingSortedKeys error:&error];
            RCRequire([data writeToFile:file options:NSDataWritingAtomic error:&error],
                      error.localizedDescription ?: @"Cannot write texture audit");
            return 0;
        }
        if (residency) return 0;
        RCRequire(!capture || shot == SCIShotCount, @"Not all route views were captured");
        double sorted[SCIRouteFrames];
        memcpy(sorted, wall, sizeof(wall));
        qsort(sorted, SCIRouteFrames, sizeof(double), RCCompare);
        printf("{\"backend\":\"native\",\"device\":\"%s\","
               "\"first_bytes\":%llu,\"warm_bytes\":%llu,\"finish_bytes\":%llu,\"peak_bytes\":%llu,"
               "\"first_gpu_bytes\":%llu,\"gpu_bytes\":%llu,\"finish_gpu_bytes\":%llu,"
               "\"first_ms\":%.3f,\"cpu_ms\":%.3f,\"submit_ms\":%.3f,\"gpu_ms\":%.3f,"
               "\"frame_ms\":%.3f,\"p95_ms\":%.3f,\"max_ms\":%.3f}\n",
               device.name.UTF8String, first, warm, finish, peak, firstGPU, warmGPU, finishGPU,
               firstMS, RCMedian(cpu), RCMedian(submit), RCMedian(gpu), RCMedian(wall),
               sorted[(int)ceil(SCIRouteFrames * .95) - 1], sorted[SCIRouteFrames - 1]);
        return 0;
    }
}
