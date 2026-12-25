#import "Review.h"
#import "../../../games/harbor-district/cgame/HCharacterVisual.h"
#import <QuartzCore/QuartzCore.h>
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
// Additional diagnostic only: keep the exact live scene/pose/time. Substitute
// byte-copied independent native texture identities for its shared properties.
static NSData *MaskFrame(SCNRenderer *r,id<MTLCommandQueue> q,id<MTLTexture> tex,float time){
 for(int i=0;i<4;i++)Draw(r,q,tex,time);
 NSMutableData *px=[NSMutableData dataWithLength:tex.width*tex.height*4];
 [tex getBytes:px.mutableBytes bytesPerRow:4*tex.width fromRegion:MTLRegionMake2D(0,0,tex.width,tex.height) mipmapLevel:0];return px;
}
static void MaskSwap(SCNRenderer *r,id<MTLCommandQueue> q,id<MTLTexture> tex,float time,SCNNode *root,NSString *name,NSString *folder){
 NSHashTable *seen=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
 NSMutableArray<SCNMaterialProperty*> *props=NSMutableArray.new;NSMutableArray *original=NSMutableArray.new,*clones=NSMutableArray.new;
 [root enumerateChildNodesUsingBlock:^(SCNNode *node,BOOL *stop){
   for(SCNMaterial *m in node.geometry.materials){
    if(![[m.shaderModifiers objectForKey:SCNShaderModifierEntryPointSurface] containsString:@"windowMask"])continue;
    SCNMaterialProperty *p=[m valueForKey:@"windowMask"];if(!p||[seen containsObject:p])continue;
    id<MTLTexture> t=p.contents;if(![t conformsToProtocol:@protocol(MTLTexture)]||t.width!=128||t.height!=128)continue;
    [seen addObject:p];[props addObject:p];[original addObject:t];
   }
 }];
 ReviewRequire(props.count>0,@"view had no live night-mask properties");
 id<MTLCommandBuffer> cb=q.commandBuffer;id<MTLBlitCommandEncoder> blit=cb.blitCommandEncoder;
 for(id<MTLTexture> t in original){
   MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:t.pixelFormat width:t.width height:t.height mipmapped:NO];d.usage=MTLTextureUsageShaderRead;
   id<MTLTexture> copy=[q.device newTextureWithDescriptor:d];ReviewRequire(copy!=nil,@"create test copy");
   [blit copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(128,128,1)
               toTexture:copy destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0,0,0)];
   [clones addObject:copy];
 }
 [blit endEncoding];[cb commit];[cb waitUntilCompleted];ReviewRequire(cb.status==MTLCommandBufferStatusCompleted,@"clone data");
 MTLTextureDescriptor *zd=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:128 height:128 mipmapped:NO];
 zd.usage=MTLTextureUsageShaderRead;id<MTLTexture> zero=[q.device newTextureWithDescriptor:zd];NSMutableData *empty=[NSMutableData dataWithLength:65536];
 [zero replaceRegion:MTLRegionMake2D(0,0,128,128) mipmapLevel:0 withBytes:empty.bytes bytesPerRow:512];
 NSMutableArray *frames=NSMutableArray.new;
 for(int k=0;k<6;k++){
   if(k>=2){
     [SCNTransaction begin];SCNTransaction.disableActions=YES;
     for(NSUInteger i=0;i<props.count;i++)props[i].contents=k==2?clones[i]:k==4?zero:original[i];
     [SCNTransaction commit];[SCNTransaction flush];
   }
   [frames addObject:MaskFrame(r,q,tex,time)];
 }
 for(NSUInteger i=1;i<frames.count;i++){
   NSData *a=frames[0],*b=frames[i];const uint8_t *aa=a.bytes,*bb=b.bytes;NSUInteger count=0,maxDelta=0;
   for(NSUInteger j=0;j<a.length;j++){NSUInteger delta=abs((int)aa[j]-(int)bb[j]);if(delta)count++;maxDelta=MAX(maxDelta,delta);}
   printf("SWAP %s phase=%lu props=%lu diffChannels=%lu max=%lu\n",name.UTF8String,(unsigned long)i,(unsigned long)props.count,(unsigned long)count,(unsigned long)maxDelta);
   NSString *p=[folder stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-swap%lu.rgba",name,(unsigned long)i]];
   ReviewRequire([b writeToFile:p atomically:YES],@"write swap evidence");
 }
 NSString *p=[folder stringByAppendingPathComponent:[name stringByAppendingString:@"-swap0.rgba"]];
 ReviewRequire([frames.firstObject writeToFile:p atomically:YES],@"write swap reference");
}

int main(int argc,char **argv){@autoreleasepool{
    ReviewRequire(argc==4,@"map, camera JSON, out");
    NSData *inputs=[NSData dataWithContentsOfFile:@(argv[2])];
    NSArray *stops=[NSJSONSerialization JSONObjectWithData:inputs options:0 error:nil];ReviewRequire(stops.count>=3,@"actual cameras");
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();ReviewRequire(device!=nil,@"native Metal required");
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
    for(NSUInteger i=0;i<stops.count;i++){
        NSArray *v=stops[i];ReviewRequire(v.count==7,@"six camera values and label");
        NSString *stage=v[0];simd_float3 eye={[v[1] floatValue],[v[2] floatValue],[v[3] floatValue]};
        simd_float3 aim={[v[4] floatValue],[v[5] floatValue],[v[6] floatValue]};
        world.player.position=eye.xz;
        for(int t=0;t<20;t++)[world tick:(HarborInput){0} dt:1.f/60 aspect:(float)W/H];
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

        Measure(stage,device,world,ws);
        if(getenv("HARBOR_MASK_SWAP"))MaskSwap(r,q,target,world.elapsed,scenery.node,stage,@(argv[3])); // no per-view pixels retained while measuring
        @autoreleasepool{
            NSMutableData *px=[NSMutableData dataWithLength:W*H*4];
            [target getBytes:px.mutableBytes bytesPerRow:W*4 fromRegion:MTLRegionMake2D(0,0,W,H) mipmapLevel:0];
            NSString *p=[@(argv[3]) stringByAppendingPathComponent:[stage stringByAppendingPathExtension:@"rgba"]];
            ReviewRequire([px writeToFile:p atomically:YES],@"cannot save native frame");
        }
    }
    return 0;
}}
