#import "Review.h"
#import "../../../games/harbor-district/cgame/HCharacterVisual.h"
#import "../../../sources/render/TextureImages.h"
#import <mach/mach.h>
#import <malloc/malloc.h>

static void Measure(NSString *stage,id<MTLDevice> device,HWorld *world,WorldScene *scene) {
    task_vm_info_data_t vm={0};mach_msg_type_number_t n=TASK_VM_INFO_COUNT;
    ReviewRequire(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)==KERN_SUCCESS,@"footprint");
    malloc_statistics_t h={0};malloc_zone_statistics(NULL,&h);
    __block NSUInteger nodes=0,tris=0;
    SCNNode *root=((LCCityScenery *)scene.renderer).node;
    [root enumerateChildNodesUsingBlock:^(SCNNode *nd,BOOL *stop){nodes++;tris+=ReviewTriangles(nd.geometry);}];
    printf("LEDGER %s phys=%llu malloc=%zu gpu=%llu cars=%lu npcs=%lu nodes=%lu primitives=%lu time=%.4f\n",
       stage.UTF8String,(unsigned long long)vm.phys_footprint,h.size_in_use,(unsigned long long)device.currentAllocatedSize,
       (unsigned long)world.cars.count,(unsigned long)world.npcs.count,(unsigned long)nodes,(unsigned long)tris,world.elapsed);fflush(stdout);
}
static void Draw(SCNRenderer *r,id<MTLCommandQueue> queue,id<MTLTexture> tex,float time){
    MTLRenderPassDescriptor *pass=MTLRenderPassDescriptor.renderPassDescriptor;
    pass.colorAttachments[0].texture=tex;pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    id<MTLCommandBuffer> cb=[queue commandBuffer];
    [r renderAtTime:time viewport:CGRectMake(0,0,tex.width,tex.height) commandBuffer:cb passDescriptor:pass];
    [cb commit];[cb waitUntilCompleted];
    ReviewRequire(cb.status==MTLCommandBufferStatusCompleted,cb.error.localizedDescription?:@"Metal draw failed");
}
int main(int argc,char **argv){@autoreleasepool{
    ReviewRequire(argc==5,@"map, cooked-dir, output-dir, direct|control");
    BOOL direct=!strcmp(argv[4],"direct");
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();ReviewRequire(device!=nil,@"native Metal required");
    SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];id<MTLCommandQueue> q=[device newCommandQueue];
    NSURL *art=LCBuildingTextureDirectory(),*mount=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    RenderCookedColorLibrary *library=direct?[[RenderCookedColorLibrary alloc] initWithDevice:r.device sourceRoot:art cookedRoot:mount]:nil;
    if(direct)ReviewRequire(library!=nil,@"host does not support native ASTC");
    HWorld *world=ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);
    SCNScene *ss=SCNScene.scene;SCNNode *camera=SCNNode.node;[ss.rootNode addChildNode:camera];
    WorldScene *ws=[[WorldScene alloc] initWithParent:ss.rootNode];
    NSError *err=nil;HCharacterVisualLibrary *actors=[[HCharacterVisualLibrary alloc] initWithError:&err];
    ReviewRequire(actors!=nil,err.localizedDescription?:@"public character library absent");
    HRenderer *game=[[HRenderer alloc] initWithWorld:world scene:ss camera:camera parent:ss.rootNode worldScene:ws characters:actors cookedPhotos:library];
    ReviewRequire(game!=nil,@"ordinary Harbor presentation not constructed");r.scene=ss;r.pointOfView=camera;
    LCCityScenery *scenery=(id)ws.renderer;
    NSMutableSet *resources=[NSMutableSet set];
    for(SCNMaterial *m in scenery.palette){id x=m.diffuse.contents;
        if([x conformsToProtocol:@protocol(MTLTexture)] && [((id<MTLTexture>)x).label hasPrefix:@"cooked-color/"]) [resources addObject:x];}
    NSUInteger bytes=0;for(id<MTLTexture> t in resources)bytes+=t.allocatedSize;
    printf("MOUNT %s bindings=%lu allocated=%lu\n",argv[4],(unsigned long)resources.count,(unsigned long)bytes);
    ReviewRequire(direct?resources.count>60:!resources.count,@"wrong profile or fewer than 61 real bound resources");
    const NSUInteger W=800,H=480;
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB width:W height:H mipmapped:NO];
    d.usage=MTLTextureUsageRenderTarget;d.storageMode=MTLStorageModeShared;id<MTLTexture> target=[device newTextureWithDescriptor:d];
    // Two actual SurveyReview road-level camera positions. At each stop the
    // normal population, traffic, demand, clock, materials and lighting run.
    simd_float3 eyes[]={{862,1.8,-426},{-566,2.42,-141.16},{862,1.8,-426}};
    simd_float3 aims[]={{849,1.50,-405},{-585,.91,-143.80},{849,1.50,-405}};
    world.photoMode=YES;
    for(int i=0;i<3;i++){
        NSString *stage=[NSString stringWithFormat:@"view%d",i];
        world.player.position=eyes[i].xz;
        for(int t=0;t<20;t++)[world tick:(HarborInput){0} dt:1.f/60 aspect:(float)W/H];
        SCNNode *c=SCNNode.node;c.simdPosition=eyes[i];[c simdLookAt:aims[i] up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
        simd_float4x4 pose=c.simdTransform;camera.camera.fieldOfView=60;
        for(int j=0;j<600;j++){@autoreleasepool{
            [game publishWorld:world dt:0 viewport:CGSizeMake(W,H) cameraPose:&pose];
            if(scenery.buildingsReady)break;[NSThread sleepForTimeInterval:.02];
        }}
        ReviewRequire(scenery.buildingsReady,@"real city stream did not finish");
        for(int j=0;j<12;j++){@autoreleasepool{Draw(r,q,target,world.elapsed);}}
        Measure(stage,device,world,ws); // no per-view pixels retained while measuring
        @autoreleasepool{
            NSMutableData *px=[NSMutableData dataWithLength:W*H*4];
            [target getBytes:px.mutableBytes bytesPerRow:W*4 fromRegion:MTLRegionMake2D(0,0,W,H) mipmapLevel:0];
            NSString *p=[@(argv[3]) stringByAppendingPathComponent:[stage stringByAppendingPathExtension:@"rgba"]];
            ReviewRequire([px writeToFile:p atomically:YES],@"cannot save native frame");
        }
    }
    return 0;
}}
