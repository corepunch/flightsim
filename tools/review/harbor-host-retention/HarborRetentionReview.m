#import "Review.h"
#import "../../../games/harbor-district/cgame/HCharacterVisual.h"
#import <QuartzCore/QuartzCore.h>
#import <mach/mach.h>
#import <malloc/malloc.h>

static void Measure(NSString *stage,id<MTLDevice> device,HWorld *world,WorldScene *scene) {
    __block NSUInteger nodes=0,tris=0;
    void (^enumerate)(void)=^{
      SCNNode *root=((LCCityScenery *)scene.renderer).node;
      [root enumerateChildNodesUsingBlock:^(SCNNode *nd,BOOL *stop){nodes++;tris+=ReviewTriangles(nd.geometry);}];
    };
    if(getenv("HARBOR_LEGACY_CENSUS_POOL")) enumerate(); else @autoreleasepool{ enumerate(); }
        task_vm_info_data_t vm={0};mach_msg_type_number_t n=TASK_VM_INFO_COUNT;
    ReviewRequire(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)==KERN_SUCCESS,@"footprint");
    malloc_statistics_t h={0};malloc_zone_statistics(NULL,&h);
    printf("LEDGER %s phys=%llu malloc=%zu gpu=%llu cars=%lu npcs=%lu nodes=%lu primitives=%lu time=%.4f\n",
       stage.UTF8String,(unsigned long long)vm.phys_footprint,h.size_in_use,(unsigned long long)device.currentAllocatedSize,
       (unsigned long)world.cars.count,(unsigned long)world.npcs.count,(unsigned long)nodes,(unsigned long)tris,world.elapsed);fflush(stdout);
}
static void HPump(void){
 if(getenv("HARBOR_HARNESS_FLUSH"))[SCNTransaction flush];
 if(getenv("HARBOR_HARNESS_RUNLOOP"))[NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.003]];
}
static void Draw(SCNRenderer *r,id<MTLCommandQueue> queue,id<MTLTexture> tex,float time){
    HPump();
    MTLRenderPassDescriptor *pass=MTLRenderPassDescriptor.renderPassDescriptor;
    pass.colorAttachments[0].texture=tex;pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    id<MTLCommandBuffer> cb=[queue commandBuffer];
    [r renderAtTime:time viewport:CGRectMake(0,0,tex.width,tex.height) commandBuffer:cb passDescriptor:pass];
    [cb commit];[cb waitUntilCompleted];
    ReviewRequire(cb.status==MTLCommandBufferStatusCompleted,cb.error.localizedDescription?:@"Metal draw failed");
}
#include "HarborResourceLedger.inc"
int main(int argc,char **argv){@autoreleasepool{
    ReviewRequire(argc==4,@"map, camera JSON, out");
    NSData *inputs=[NSData dataWithContentsOfFile:@(argv[2])];
    NSArray *stops=[NSJSONSerialization JSONObjectWithData:inputs options:0 error:nil];ReviewRequire(stops.count>=3,@"actual cameras");
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();ReviewRequire(device!=nil,@"native Metal required");
    if(getenv("HARBOR_HARNESS_RUNLOOP"))[NSApplication sharedApplication];
    HStart(device);
    @autoreleasepool{
    SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];id<MTLCommandQueue> q=[device newCommandQueue];
    HWorld *world=ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);
    SCNScene *ss=SCNScene.scene;SCNNode *camera=SCNNode.node;[ss.rootNode addChildNode:camera];
    WorldScene *ws=[[WorldScene alloc] initWithParent:ss.rootNode];
    NSError *err=nil;HCharacterVisualLibrary *actors=[[HCharacterVisualLibrary alloc] initWithError:&err];
    ReviewRequire(actors!=nil,err.localizedDescription?:@"public character library absent");
    HRenderer *game=[[HRenderer alloc] initWithWorld:world scene:ss camera:camera parent:ss.rootNode worldScene:ws characters:actors];
    ReviewRequire(game!=nil,@"ordinary Harbor presentation not constructed");r.scene=ss;r.pointOfView=camera;
    LCCityScenery *scenery=(id)ws.renderer;
    const NSUInteger W=800,H=480;
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB width:W height:H mipmapped:NO];
    d.usage=MTLTextureUsageRenderTarget;d.storageMode=MTLStorageModeShared;id<MTLTexture> target=[device newTextureWithDescriptor:d];
    // Two actual SurveyReview road-level camera positions. At each stop the
    // normal population, traffic, demand, clock, materials and lighting run.
    world.photoMode=YES;
    void (^oneStop)(NSUInteger)=^(NSUInteger i){
        atomic_store(&HStage,(unsigned)(i+1));
        NSArray *v=stops[i];ReviewRequire(v.count==7,@"six camera values and label");
        NSString *stage=v[0];simd_float3 eye={[v[1] floatValue],[v[2] floatValue],[v[3] floatValue]};
        simd_float3 aim={[v[4] floatValue],[v[5] floatValue],[v[6] floatValue]};
        world.player.position=eye.xz;
        for(int t=0;t<20;t++){
            if(getenv("HARBOR_LEGACY_TICK_POOL")){[world tick:(HarborInput){0} dt:1.f/60 aspect:(float)W/H];}
            else @autoreleasepool{[world tick:(HarborInput){0} dt:1.f/60 aspect:(float)W/H];}
        }
        SCNNode *c=SCNNode.node;c.simdPosition=eye;[c simdLookAt:aim up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
        simd_float4x4 pose=c.simdTransform;camera.camera.fieldOfView=60;
        double firstPublish=0,maxPublish=0,firstDraw=0;
        for(int j=0;j<600;j++){@autoreleasepool{
            double startT=CACurrentMediaTime();
            [game publishWorld:world dt:0 viewport:CGSizeMake(W,H) cameraPose:&pose];
            double ms=(CACurrentMediaTime()-startT)*1000.;maxPublish=MAX(ms,maxPublish);
            if(j==0){firstPublish=ms;double t=CACurrentMediaTime();Draw(r,q,target,world.elapsed);firstDraw=(CACurrentMediaTime()-t)*1000.;}
            if(scenery.buildingsReady)break;[NSThread sleepForTimeInterval:.02];
        }}
        ReviewRequire(scenery.buildingsReady,@"real city stream did not finish");
        double hot=0;for(int j=0;j<12;j++){@autoreleasepool{double d0=CACurrentMediaTime();Draw(r,q,target,world.elapsed);hot+=CACurrentMediaTime()-d0;}}
        printf("LATENCY %s firstPublishMs=%.1f maxPublishMs=%.1f firstDrawMs=%.1f steadyDrawMeanMs=%.2f\n",stage.UTF8String,firstPublish,maxPublish,firstDraw,hot*1000./12.);

        Measure(stage,device,world,ws);HSnapshot(@(argv[3]),stage,device,ss); // no per-view pixels retained while measuring
        @autoreleasepool{
            NSMutableData *px=[NSMutableData dataWithLength:W*H*4];
            [target getBytes:px.mutableBytes bytesPerRow:W*4 fromRegion:MTLRegionMake2D(0,0,W,H) mipmapLevel:0];
            NSString *p=[@(argv[3]) stringByAppendingPathComponent:[stage stringByAppendingPathExtension:@"rgba"]];
            ReviewRequire([px writeToFile:p atomically:YES],@"cannot save native frame");
        }
    };
    for(NSUInteger i=0;i<stops.count;i++){
        if(getenv("HARBOR_LEGACY_CENSUS_POOL")) oneStop(i);
        else @autoreleasepool{ oneStop(i); }
    }
    atomic_store(&HStage,(unsigned)stops.count+1);
    // No additional simulation ticks. Give outstanding Metal releases a genuine
    // 3 s + 120 completed frames before diagnosing sustained ownership.
    double start=CACurrentMediaTime();
    for(unsigned f=0;f<120||CACurrentMediaTime()-start<3;f++){@autoreleasepool{Draw(r,q,target,world.elapsed);}}
    Measure(@"settled",device,world,ws);HSnapshot(@(argv[3]),@"settled",device,ss);
    r.pointOfView=nil;r.scene=nil;HPump();
    }  // drain final temporary objects, application and scene references
    atomic_store(&HStage,(unsigned)stops.count+2);
    for(int f=0;f<30;f++){@autoreleasepool{HPump();[NSThread sleepForTimeInterval:.02];}}
    Measure(@"closed",device,nil,nil);HSnapshot(@(argv[3]),@"closed",device,nil);
    return 0;
}}
