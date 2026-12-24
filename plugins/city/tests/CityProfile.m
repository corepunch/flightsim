// Bounded timing of the production renderer on an offscreen Metal target.
#import "Review.h"
#import <mach/mach.h>
#import "../../../games/harbor-district/tests/HPhysicsTrace.h"
#include <inttypes.h>

enum { Warmup = 30, MaximumFrames = 600 };
typedef struct { simd_float3 eye, target; } Shot;
typedef struct { const char *name; int count; BOOL elevated; Shot points[3]; } Route;
static const Route routes[] = {
    {"central",2,NO,{{{-120,2,65},{-120,5,0}},{{-120,2,15},{-120,5,-45}}}},
    {"union",2,NO,{{{-100,2.4,2},{-40,6,0}},{{-30,2.4,2},{30,6,0}}}},
    {"district-overhead",3,YES,{{{390,165,25},{200,0,10}},{{120,180,-150},{-60,5,-270}},{{-210,190,-350},{-370,5,-430}}}},
    {"hillside",2,NO,{{{-75,30,-835},{-63,30,-810}},{{-100,29,-817},{-70,28,-785}}}},
    {"mill-court",2,NO,{{{-792,2,179},{-771,1.6,168}},{{-792,2,204},{-771,1.6,192}}}},
    {"ocean-downtown",2,NO,{{{502,2,115},{524,9,154}},{{520,2.1,116},{552,9,153}}}},
    {"seaside",2,NO,{{{877,2.1,-45},{890,1.6,-31}},{{884,2.1,-31},{900,1.8,-19}}}},
    {"south-port",3,NO,{{{890,2.1,682},{902,5,721}},{{898,2.1,695},{905,5,725}},{{905,2.1,708},{918,4,729}}}}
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
        NSURL *directory=nil;
        NSString *selection=@"all";
        for (int i=1; i<argc; i+=2) {
            char extra;
            if (i+1 == argc) return 2;
            if (!strcmp(argv[i],"--frames")) {
                if (sscanf(argv[i+1],"%d%c",&frames,&extra) != 1 || frames<30 || frames>MaximumFrames) return 2;
            } else if (!strcmp(argv[i],"--resolution")) {
                if (sscanf(argv[i+1],"%dx%d%c",&width,&height,&extra) != 2 ||
                    width<320 || width>2560 || height<240 || height>1600) return 2;
            } else if (!strcmp(argv[i],"--map")) {
                directory=[NSURL fileURLWithPath:@(argv[i+1]) isDirectory:YES];
            } else if (!strcmp(argv[i],"--routes")) {
                selection=@(argv[i+1]);
                if (![@[@"all",@"core",@"regional"] containsObject:selection]) return 2;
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
        HWorld *world = ReviewWorld(directory);
        HRenderer *view = ReviewRenderer(world,NULL);
        SCNRenderer *renderer = [SCNRenderer rendererWithDevice:device options:nil];
        renderer.playing = YES;
        renderer.scene = view.scene;
        renderer.pointOfView = view.camera;
        SCNNode *pose = [SCNNode node];
        CGRect viewport = CGRectMake(0,0,width,height);
        double time = 0, simulation[MaximumFrames], update[MaximumFrames], draw[MaximumFrames];
        BOOL regionalMap=world.city.high.x-world.city.low.x>1000;
        if ([selection isEqual:@"regional"] && !regionalMap) return 2;
        printf("device=%s map_width_m=%.0f resolution=%dx%d warmup=%d frames=%d\n",device.name.UTF8String,
               world.city.high.x-world.city.low.x,width,height,Warmup,frames);
        for (int r=0; r<sizeof(routes)/sizeof(*routes); r++) {
            const Route *route = &routes[r];
            BOOL regional=fmaxf(fabsf(route->points[0].eye.x),fabsf(route->points[0].eye.z))>500;
            if ((regional && (!regionalMap || [selection isEqual:@"core"])) ||
                (!regional && [selection isEqual:@"regional"])) continue;
            double start = ResidentMiB(), peak = start;
            HVehicleTrace trace[Warmup+MaximumFrames]={0};
            NSUInteger counts[Warmup+MaximumFrames]={0};
            double ts[Warmup+MaximumFrames][3]={0};
            uint64_t fingerprints[Warmup+MaximumFrames]={0};
            NSMutableData *poseWitness=[NSMutableData data];
            NSMutableDictionary<NSString *,NSNumber *> *idForName=[NSMutableDictionary dictionary];
            const char *witnessPath=getenv("HARBOR_POSE_WITNESS");
            for (int f=-Warmup; f<frames; f++) @autoreleasepool {
                float progress = (float)MAX(0,f)/(frames-1)*(route->count-1);
                int s = MIN(route->count-2,(int)progress);
                Shot a = route->points[s], b = route->points[s+1];
                pose.simdPosition = a.eye+(b.eye-a.eye)*(progress-s);
                [pose simdLookAt:a.target+(b.target-a.target)*(progress-s) up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
                world.player.position = pose.simdPosition.xz;
                world.photoMode = route->elevated;
                simd_float4x4 transform = pose.simdTransform;
                // Stream and advance the actual population at the camera location.
                HMeasuredStep=&trace[f+Warmup];
                double begin = CACurrentMediaTime();
                [world tick:(HarborInput){0} dt:1.f/60 aspect:(float)width/height];
                double before = CACurrentMediaTime();
                HMeasuredStep=NULL;
                [view publishWorld:world dt:1.f/60 viewport:viewport.size cameraPose:&transform];
                double after = CACurrentMediaTime();
                id<MTLCommandBuffer> command = [queue commandBuffer];
                [renderer renderAtTime:time viewport:viewport commandBuffer:command passDescriptor:pass];
                [command commit];
                [command waitUntilCompleted];
                NSCAssert(command.status == MTLCommandBufferStatusCompleted,@"Render failed: %@",command.error);
                ts[f+Warmup][0]=(before-begin)*1000;
                ts[f+Warmup][1]=(after-before)*1000;
                ts[f+Warmup][2]=(CACurrentMediaTime()-after)*1000;
                if (f >= 0) {
                    simulation[f] = (before-begin)*1000;
                    update[f] = (after-before)*1000;
                    draw[f] = (CACurrentMediaTime()-after)*1000;
                }
                // Outside all timers: actual stable IDs, mm positions, yaw and speed.
                uint64_t signature=14695981039346656037ull;
                for(HCar *car in world.cars){
                    const char *name=car.identifier.UTF8String;
                    for(const unsigned char *p=(const unsigned char *)name;*p;++p) signature=(signature^*p)*1099511628211ull;
                    if(witnessPath){
                        NSNumber *num=idForName[car.identifier];if(!num){num=@(idForName.count);idForName[car.identifier]=num;}
                        struct { int32_t frame,id; float x,z,yaw,speed; uint32_t damage; } rec={f,num.intValue,car.position.x,car.position.y,car.yaw,car.speed,car.damage};
                        [poseWitness appendBytes:&rec length:sizeof(rec)];
                    }
                    int32_t state[]={lroundf(car.position.x*1000),lroundf(car.position.y*1000),lroundf(car.yaw*10000),lroundf(car.speed*1000)};
                    for(unsigned j=0;j<sizeof(state);j++) signature=(signature^((const uint8_t *)state)[j])*1099511628211ull;
                }
                counts[f+Warmup]=world.cars.count; fingerprints[f+Warmup]=signature;
                peak = fmax(peak,ResidentMiB());
                time += 1.0/60;
            }
            CheckFrame(texture,route->name);
            if(witnessPath) {
                NSString *base=[NSString stringWithFormat:@"%s-%s",witnessPath,route->name];
                NSCAssert([poseWitness writeToFile:[base stringByAppendingString:@".bin"] atomically:YES],@"Cannot save positions");
                [idForName writeToFile:[base stringByAppendingString:@".plist"] atomically:YES];
            }
            for(int f=-Warmup;f<frames;f++){
                int i=f+Warmup;printf("CHASSIS %s,%d,%lu,%016" PRIx64,route->name,f,(unsigned long)counts[i],fingerprints[i]);
                for(int k=0;k<PCount;k++)printf(",%u,%.5f",trace[i].n[k],trace[i].ms[k]);
                printf(",%.5f,%.5f,%.5f",ts[i][0],ts[i][1],ts[i][2]);
                printf("\n");
            }
            qsort(simulation,frames,sizeof(double),Compare);
            qsort(update,frames,sizeof(double),Compare);
            qsort(draw,frames,sizeof(double),Compare);
            int p50 = ceil(frames*.50)-1, p95 = ceil(frames*.95)-1;
            printf("route=%s update_ms p50=%.3f p95=%.3f render_ms p50=%.3f p95=%.3f resident_MiB start=%.1f peak=%.1f end=%.1f sim_ms p50=%.3f p95=%.3f\n",
                   route->name,update[p50],update[p95],draw[p50],draw[p95],start,peak,ResidentMiB(),simulation[p50],simulation[p95]);
            fflush(stdout);
        }
    }
}
