// Bounded timing of the production renderer on an offscreen Metal target.
#import "Review.h"
#import <mach/mach.h>

enum { Warmup = 30, MaximumFrames = 600 };
typedef struct { simd_float3 eye, target; } Shot;
typedef struct { const char *name; int count; BOOL elevated; Shot points[3]; } Route;
static const Route routes[] = {
    {"central",2,NO,{{{-120,2,65},{-120,5,0}},{{-120,2,15},{-120,5,-45}}}},
    {"union",2,NO,{{{-100,2.4,2},{-40,6,0}},{{-30,2.4,2},{30,6,0}}}},
    {"district-overhead",3,YES,{{{390,165,25},{200,0,10}},{{120,180,-150},{-60,5,-270}},{{-210,190,-350},{-370,5,-430}}}}
};

static double ResidentMiB(void) {
    mach_task_basic_info_data_t info;
    mach_msg_type_number_t count = MACH_TASK_BASIC_INFO_COUNT;
    if (task_info(mach_task_self(),MACH_TASK_BASIC_INFO,(task_info_t)&info,&count) != KERN_SUCCESS) return 0;
    return info.resident_size/1048576.0;
}

static int Compare(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x>y)-(x<y);
}

static void CheckFrame(id<MTLTexture> texture, const char *route) {
    uint32_t pixels[2560];
    MTLRegion row = MTLRegionMake2D(0,texture.height/2,texture.width,1);
    [texture getBytes:pixels bytesPerRow:texture.width*4 fromRegion:row mipmapLevel:0];
    for (NSUInteger i=1; i<texture.width; i++) if ((pixels[i]^pixels[0]) & 0x00ffffff) return;
    NSCAssert(NO,@"Offscreen target remained blank on %s",route);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        int frames = 180, width = 1280, height = 720;
        for (int i=1; i<argc; i+=2) {
            char extra;
            if (i+1 == argc) return 2;
            if (!strcmp(argv[i],"--frames")) {
                if (sscanf(argv[i+1],"%d%c",&frames,&extra) != 1 || frames<30 || frames>MaximumFrames) return 2;
            } else if (!strcmp(argv[i],"--resolution")) {
                if (sscanf(argv[i+1],"%dx%d%c",&width,&height,&extra) != 2 ||
                    width<320 || width>2560 || height<240 || height>1600) return 2;
            } else return 2;
        }
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        id<MTLCommandQueue> queue = [device newCommandQueue];
        MTLTextureDescriptor *target = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
            width:width height:height mipmapped:NO];
        target.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        id<MTLTexture> texture = [device newTextureWithDescriptor:target];
        NSCAssert(queue && texture,@"Offscreen Metal target unavailable");
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture = texture;
        pass.colorAttachments[0].loadAction = MTLLoadActionClear;
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        HWorld *world = ReviewWorld(nil);
        HRenderer *view = ReviewRenderer(world,NULL);
        SCNRenderer *renderer = [SCNRenderer rendererWithDevice:device options:nil];
        renderer.playing = YES;
        renderer.scene = view.scene;
        renderer.pointOfView = view.camera;
        SCNNode *pose = [SCNNode node];
        CGRect viewport = CGRectMake(0,0,width,height);
        double time = 0, update[MaximumFrames], draw[MaximumFrames];
        for (int r=0; r<sizeof(routes)/sizeof(*routes); r++) {
            const Route *route = &routes[r];
            double start = ResidentMiB(), peak = start;
            for (int f=-Warmup; f<frames; f++) @autoreleasepool {
                float progress = (float)MAX(0,f)/(frames-1)*(route->count-1);
                int s = MIN(route->count-2,(int)progress);
                Shot a = route->points[s], b = route->points[s+1];
                pose.simdPosition = a.eye+(b.eye-a.eye)*(progress-s);
                [pose simdLookAt:a.target+(b.target-a.target)*(progress-s) up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
                world.player.position = pose.simdPosition.xz;
                world.photoMode = route->elevated;
                simd_float4x4 transform = pose.simdTransform;
                double before = CACurrentMediaTime();
                [view updateWorld:world dt:1.f/60 viewport:viewport.size cameraPose:&transform];
                double after = CACurrentMediaTime();
                id<MTLCommandBuffer> command = [queue commandBuffer];
                [renderer renderAtTime:time viewport:viewport commandBuffer:command passDescriptor:pass];
                [command commit];
                [command waitUntilCompleted];
                NSCAssert(command.status == MTLCommandBufferStatusCompleted,@"Render failed: %@",command.error);
                if (f >= 0) {
                    update[f] = (after-before)*1000;
                    draw[f] = (CACurrentMediaTime()-after)*1000;
                }
                peak = fmax(peak,ResidentMiB());
                time += 1.0/60;
            }
            CheckFrame(texture,route->name);
            qsort(update,frames,sizeof(double),Compare);
            qsort(draw,frames,sizeof(double),Compare);
            int p50 = ceil(frames*.50)-1, p95 = ceil(frames*.95)-1;
            printf("route=%s update_ms p50=%.3f p95=%.3f render_ms p50=%.3f p95=%.3f resident_MiB start=%.1f peak=%.1f end=%.1f\n",
                   route->name,update[p50],update[p95],draw[p50],draw[p95],start,peak,ResidentMiB());
        }
    }
}
