// Disposable native gallery of actual stock car art. Same source meshes,
// tints, lights and camera before/after solely the worn-trim ownership patch.
// This review deliberately requires no cooked city and no fake boxed cars.
#import "Checks.h"
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <mach/mach.h>
#import <malloc/malloc.h>
#import "../../../tools/review/vehicle-wear-intern/Observe.h"

enum { Width=960,Height=540,CarCount=36 };
static void Receipt(const char *point,id<MTLDevice> device,BOOL trace) {
    if(trace){ObserveReceipt(point);return;}
    task_vm_info_data_t vm={0};mach_msg_type_number_t count=TASK_VM_INFO_COUNT;HCheck(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&count)==KERN_SUCCESS);
    malloc_statistics_t stats={0};malloc_zone_statistics(NULL,&stats);
    printf("MEM %s physical=%llu resident=%llu liveHeap=%zu liveBlocks=%u gpuAllocated=%lu\n",point,
           (unsigned long long)vm.phys_footprint,(unsigned long long)vm.resident_size,stats.size_in_use,stats.blocks_in_use,(unsigned long)device.currentAllocatedSize);
}
static NSHashTable *PointerSet(void) {return [[NSHashTable alloc]initWithOptions:NSPointerFunctionsStrongMemory|NSPointerFunctionsObjectPointerPersonality capacity:256];}
static uint64_t Hash(uint64_t h,const void *bytes,NSUInteger size){
    const uint8_t *p=bytes;for(NSUInteger i=0;i<size;i++){h^=p[i];h*=UINT64_C(1099511628211);}return h;
}
static void BindingReceipt(NSArray<HVehicleMounted *> *cars){
    NSHashTable *allG=PointerSet(),*allM=PointerSet(),*trimG=PointerSet(),*trimM=PointerSet();
    NSUInteger refs=0,trimRefs=0,trimTriangles=0;uint64_t digest=UINT64_C(14695981039346656037);
    for(HVehicleMounted *m in cars)for(SCNNode *lod in @[m.near,m.far]){
        for(SCNNode *node in lod.childNodes){
            SCNGeometry *g=node.geometry;if(!g)continue;
            [allG addObject:g];for(SCNMaterial *material in g.materials)[allM addObject:material];
            refs+=g.materials.count;
            if(![g.name isEqual:@"Vehicle:molding"])continue;
            [trimG addObject:g];for(SCNMaterial *material in g.materials)[trimM addObject:material];
            trimRefs+=g.materials.count;
            for(SCNGeometrySource *source in g.geometrySources){
                NSData *d=source.data;HCheck(d.length);digest=Hash(digest,d.bytes,d.length);
            }
            for(SCNGeometryElement *e in g.geometryElements){trimTriangles+=e.primitiveCount;NSData *d=e.data;digest=Hash(digest,d.bytes,d.length);}
            CGColorRef c=(__bridge CGColorRef)g.firstMaterial.diffuse.contents;HCheck(c);
            digest=Hash(digest,CGColorGetComponents(c),CGColorGetNumberOfComponents(c)*sizeof(CGFloat));
        }
    }
    printf("ACTUAL BINDINGS mounts=%lu fullReferences=%lu uniqueGeometry=%lu uniqueMaterial=%lu trimReferences=%lu trimGeometry=%lu trimMaterial=%lu trimTriangles=%lu trimDigest=%016llx\n",
           (unsigned long)cars.count,(unsigned long)refs,(unsigned long)allG.count,(unsigned long)allM.count,
           (unsigned long)trimRefs,(unsigned long)trimG.count,(unsigned long)trimM.count,(unsigned long)trimTriangles,(unsigned long long)digest);
    HCheck(cars.count==CarCount&&trimRefs>=CarCount*2&&trimTriangles>100);
}
static id<MTLTexture> Target(id<MTLDevice> device,MTLPixelFormat format,BOOL shared){
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:Width height:Height mipmapped:NO];
    d.storageMode=shared?MTLStorageModeShared:MTLStorageModePrivate;d.usage=MTLTextureUsageRenderTarget;return [device newTextureWithDescriptor:d];
}
static NSData *Frame(SCNRenderer *renderer,id<MTLCommandQueue> queue,id<MTLTexture> color,id<MTLTexture> depth,BOOL copyPixels,double *elapsed,double *gpu) {
    double start=CACurrentMediaTime();id<MTLCommandBuffer> c=[queue commandBuffer];
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=color;pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,1);pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    pass.depthAttachment.texture=depth;pass.depthAttachment.loadAction=MTLLoadActionClear;pass.depthAttachment.clearDepth=1;pass.depthAttachment.storeAction=MTLStoreActionDontCare;
    [SCNTransaction flush];[renderer renderAtTime:1 viewport:CGRectMake(0,0,Width,Height) commandBuffer:c passDescriptor:pass];[c commit];[c waitUntilCompleted];
    if(c.error)NSLog(@"Vehicle wear art render %@",c.error);HCheck(c.status==MTLCommandBufferStatusCompleted);*elapsed=(CACurrentMediaTime()-start)*1000;*gpu=(c.GPUEndTime-c.GPUStartTime)*1000;
    if(!copyPixels)return nil;
    NSMutableData *out=[NSMutableData dataWithLength:Width*Height*8];
    [color getBytes:out.mutableBytes bytesPerRow:Width*8 fromRegion:MTLRegionMake2D(0,0,Width,Height) mipmapLevel:0];return out;
}
static void Aim(SCNNode *cam,simd_float3 position,simd_float3 target,float scale){
    cam.simdPosition=position;[cam simdLookAt:target];
    cam.camera.orthographicScale=scale;
}
static void Drain(void){[SCNTransaction flush];[[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];}
int main(int argc,char **argv){@autoreleasepool {
    HCheck(argc>=3);BOOL trace=argc>=4&&!strcmp(argv[3],"trace");
    NSString *label=@(argv[1]),*out=@(argv[2]);
    [NSApplication sharedApplication];id<MTLDevice> device=MTLCreateSystemDefaultDevice();HCheck(device);
    if(trace)ObserveDeviceCreations(device);
    printf("RUN %s trace=%d device=%s\n",label.UTF8String,trace,device.name.UTF8String);
    id<MTLCommandQueue> queue=[device newCommandQueue];HCheck(queue);
    id<MTLTexture> color=Target(device,MTLPixelFormatRGBA16Float,YES),depth=Target(device,MTLPixelFormatDepth32Float,NO);HCheck(color&&depth);
    Receipt("empty",device,trace);
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];HCheck(renderer);renderer.autoenablesDefaultLighting=NO;
    @autoreleasepool {
        __attribute__((objc_precise_lifetime)) HVehicleArtLibrary *library=[HVehicleArtLibrary new];NSURL *vehicles=[HDataDirectory() URLByAppendingPathComponent:@"vehicles"];
        NSError *error=nil;NSArray<HCarModel *> *all=[HCarModel lineupIn:vehicles error:&error];HCheck(all.count==11&&!error);
        NSMutableDictionary *byID=[NSMutableDictionary dictionary];
        for(HCarModel *m in all)byID[m.identifier]=m;
        NSArray<HCarModel *> *selected=@[HCarModel.sedan,byID[@"regent"],byID[@"muelle"]];
        HCheck(selected.count==3&&selected[0]!=selected[1]&&selected[1]!=selected[2]&&selected[0]!=selected[2]);
        SCNScene *scene=[SCNScene scene];scene.background.contents=NSColor.blackColor;
        SCNNode *cam=[SCNNode node];cam.camera=[SCNCamera camera];cam.camera.usesOrthographicProjection=YES;cam.camera.zNear=.1;cam.camera.zFar=150;cam.camera.wantsHDR=NO;
        [scene.rootNode addChildNode:cam];
        SCNNode *ambient=[SCNNode node];ambient.light=[SCNLight light];ambient.light.type=SCNLightTypeAmbient;
        ambient.light.color=NSColor.whiteColor;ambient.light.intensity=450;[scene.rootNode addChildNode:ambient];
        SCNNode *sun=[SCNNode node];sun.light=[SCNLight light];sun.light.type=SCNLightTypeDirectional;sun.light.color=NSColor.whiteColor;sun.light.intensity=750;
        sun.simdEulerAngles=(simd_float3){-.8,.6,0};[scene.rootNode addChildNode:sun];
        NSMutableArray<HVehicleMounted *> *cars=[NSMutableArray array];
        const uint32_t paints[]={0x407786,0xA14831,0xD6CAAC};
        for(HCarModel *model in selected)@autoreleasepool {
            HVehicleArt *art=[library required:model];HCheck(art);
            for(NSInteger wear=1;wear<=3;wear++)for(NSInteger finish=0;finish<4;finish++){
                NSUInteger index=cars.count;SCNNode *root=[SCNNode node];root.simdPosition=(simd_float3){(index%6)*3.6f,0,(index/6)*6.8f};
                [scene.rootNode addChildNode:root];
                HVehicleFinish spec={paints[finish%3],(wear+finish)%10,finish==3?0:-1,wear};
                [cars addObject:[art mountOn:root finish:spec]];
            }
        }
        // Every selected model has 12 native finishes in the scene, with no
        // substitutions, new art, hidden duplicate city or renderer delegate.
        @autoreleasepool{BindingReceipt(cars);}
        renderer.scene=scene;renderer.pointOfView=cam;Receipt("mounted",device,trace);
        for(unsigned site=0;site<3;site++){
            BOOL far=site==1;
            for(HVehicleMounted *m in cars){m.near.hidden=far;m.far.hidden=!far;}
            if(site<2)Aim(cam,(simd_float3){28,39,42},(simd_float3){9,.5f,17},22.5f);
            else {simd_float3 p=cars[5].near.parentNode.simdWorldPosition;Aim(cam,p+(simd_float3){4,2.6f,5},p+(simd_float3){0,.75f,0},2.4f);}
            double total=0,totalGPU=0;
            for(unsigned i=0;i<8;i++)@autoreleasepool{
                double ms,gpu;NSData *image=Frame(renderer,queue,color,depth,i==7&&!trace,&ms,&gpu);
                if(!i){printf("TIME site=%d first=%.3f gpu=%.3f\n",site,ms,gpu);if(!site)Receipt("first",device,trace);}
                else{total+=ms;totalGPU+=gpu;}
                if(image)HCheck([image writeToFile:[out stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%d.raw",label,site]] atomically:YES]);
            }
            printf("TIME site=%d steady=%.3f gpu=%.3f\n",site,total/7,totalGPU/7);
            Receipt(site==0?"near-steady":site==1?"far-steady":"close-steady",device,trace);
        }
        renderer.pointOfView=nil;renderer.scene=nil;[SCNTransaction flush];
    }
    Drain();Receipt("scene-released",device,trace);renderer=nil;Drain();Receipt("renderer-released",device,trace);
    return 0;
}}
