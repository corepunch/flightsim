// Native independent process experiment. Does not change the app's host or
// world provider. A shared node renderer delegate lets the actual SceneKit
// depth/alpha/actor scene compose with fixed ordinary world draws; shadow
// callbacks and target state are deliberately tested, not assumed.
#import "WorldLighting.h"
#import <malloc/malloc.h>
#import <mach/mach_vm.h>
#import <CommonCrypto/CommonDigest.h>
#import <QuartzCore/QuartzCore.h>

@interface FixedNodeDelegate : NSObject <SCNNodeRendererDelegate>
@property(nonatomic,strong) WorldFixedPass *pass;
@property(nonatomic,strong) NSMapTable<SCNNode *,FixedMesh *> *meshes;
@property NSUInteger calls;
@end
@implementation FixedNodeDelegate
- (void)renderNode:(SCNNode *)node renderer:(id<SCNSceneRenderer>)renderer arguments:(NSDictionary<NSString *,id> *)arguments {
    FixedMesh *mesh=[_meshes objectForKey:node];CHECK(mesh);
    id<MTLRenderCommandEncoder> encoder=renderer.currentRenderCommandEncoder;CHECK(encoder);
    NSValue *mvp=arguments[SCNModelViewProjectionTransform],*mv=arguments[SCNModelViewTransform];CHECK(mvp&&mv);
    WorldFixedFrame frame={.viewProjection=SCNMatrix4ToMat4([mvp SCNMatrix4Value]),.view=SCNMatrix4ToMat4([mv SCNMatrix4Value])};
    WorldFixedDraw d=mesh.draw;d.model=matrix_identity_float4x4;
    [_pass begin:encoder frame:frame];
    [_pass draw:d encoder:encoder vertices:mesh.vertices indices:mesh.indices indexType:mesh.type indexCount:mesh.count
        base:mesh.base light:mesh.light emission:mesh.emission baseSampler:mesh.baseSampler lightSampler:mesh.lightSampler emissionSampler:mesh.emitSampler?:mesh.baseSampler doubleSided:mesh.doubleSided];
    _calls++;
}
@end

static void MemoryReceipt(const char *point,id<MTLDevice> device) {
    task_vm_info_data_t vm={0};mach_msg_type_number_t count=TASK_VM_INFO_COUNT;CHECK(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&count)==KERN_SUCCESS);
    malloc_statistics_t stats={0};malloc_zone_statistics(NULL,&stats);
    printf("MEM %s physical=%llu resident=%llu liveHeap=%zu liveBlocks=%u gpuAllocated=%lu\n",point,
        (unsigned long long)vm.phys_footprint,(unsigned long long)vm.resident_size,stats.size_in_use,stats.blocks_in_use,(unsigned long)device.currentAllocatedSize);
}
// After all timings/memory samples, conservatively inventory retained NUL-
// terminated generated Metal text. Only live allocations with a complete
// source marker are counted, not presumed Metal functions/program objects.
// The fixed scratch buffers and hashes allocate nothing inside the enumerator.
static uint8_t ScanBytes[2*1024*1024];
static uint8_t ScanHashes[8192][CC_SHA256_DIGEST_LENGTH];
static NSUInteger ScanCount,ScanUnique,ScanText,ScanContaining;
static const uint8_t *Find(const uint8_t *p,size_t n,const char *pattern) {
    size_t m=strlen(pattern);if(n<m)return NULL;
    for(size_t i=0;i<=n-m;i++)if(p[i]==(uint8_t)pattern[0]&&!memcmp(p+i,pattern,m))return p+i;
    return NULL;
}
static kern_return_t ScanReader(task_t task,vm_address_t address,vm_size_t size,void **result){(void)task;(void)size;*result=(void *)address;return KERN_SUCCESS;}
static void ScanRanges(task_t task,void *ctx,unsigned type,vm_range_t *ranges,unsigned count) {
    (void)ctx;(void)type;
    for(unsigned i=0;i<count;++i){vm_range_t r=ranges[i];if(r.size<32768||r.size>sizeof(ScanBytes))continue;
        mach_vm_size_t length=0;size_t initial=MIN(r.size,8192);
        if(mach_vm_read_overwrite(task,r.address,initial,(mach_vm_address_t)ScanBytes,&length)!=KERN_SUCCESS||length!=initial)continue;
        const uint8_t *marker=Find(ScanBytes,initial,"#include <metal_stdlib>");if(!marker)continue;
        size_t offset=marker-ScanBytes;
        if(mach_vm_read_overwrite(task,r.address,r.size,(mach_vm_address_t)ScanBytes,&length)!=KERN_SUCCESS||length!=r.size)continue;
        const uint8_t *end=memchr(ScanBytes+offset,0,length-offset);if(!end)continue;
        size_t len=end-(ScanBytes+offset);if(len<8192||!Find(ScanBytes+offset,len,"scn_frame")||!Find(ScanBytes+offset,len,"fragment"))continue;
        uint8_t digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256(ScanBytes+offset,(CC_LONG)len,digest);
        ScanCount++;ScanText+=len;ScanContaining+=r.size;
        BOOL seen=NO;for(NSUInteger q=0;q<ScanUnique;q++)if(!memcmp(digest,ScanHashes[q],sizeof digest)){seen=YES;break;}
        if(!seen && ScanUnique<sizeof(ScanHashes)/sizeof(*ScanHashes)){memcpy(ScanHashes[ScanUnique++],digest,sizeof digest);}
    }
}
static void SourceReceipt(void) {
    vm_address_t *zones=NULL;unsigned count=0;
    kern_return_t err=malloc_get_all_zones(mach_task_self(),ScanReader,&zones,&count);
    if(err==KERN_SUCCESS)for(unsigned i=0;i<count;i++){
        malloc_zone_t *zone=(malloc_zone_t *)zones[i];
        if(zone&&zone->introspect&&zone->introspect->enumerator)
            zone->introspect->enumerator(mach_task_self(),NULL,MALLOC_PTR_IN_USE_RANGE_TYPE,zones[i],ScanReader,ScanRanges);
    }
    printf("SCN retained source inventory status=%d zones=%u strings=%lu distinctSHA256=%lu textBytes=%lu containingMallocBytes=%lu (conservative marker within first8192; blocks32KiB..2MiB)\n",err,count,(unsigned long)ScanCount,(unsigned long)ScanUnique,(unsigned long)ScanText,(unsigned long)ScanContaining);
}

static int Composite(NSString *out,NSString *shader,BOOL direct) {
    [NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();CHECK(device);id<MTLCommandQueue> queue=[device newCommandQueue];CHECK(queue);
    DWorld *w=[[FixedTestWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];CHECK(w);
    SCNScene *game=[SCNScene scene];SCNNode *gameCamera=[SCNNode node];gameCamera.camera=[SCNCamera camera];[game.rootNode addChildNode:gameCamera];
    WorldScene *sw=[[WorldScene alloc]initWithParent:game.rootNode];
    DRenderer *dr;
    @autoreleasepool {dr=[[DRenderer alloc]initWithWorld:w scene:game camera:gameCamera parent:game.rootNode worldScene:sw device:device];
        [dr sync:0 viewport:CGSizeMake(Width,Height)];CHECK(sw.renderer&&!dr.stationLoadError);
        w.player.position=(simd_float3){-15,0,53.42f};simd_float3 d=(simd_float3){-22.74f,1.49f,51.62f}-w.player.position;
        w.lookYaw=atan2f(d.x,d.z);w.lookPitch=-.03f;
        for(int tick=0;tick<120;++tick){[w step:1.f/60 input:(DInput){0}];[dr sync:1.f/60 viewport:CGSizeMake(Width,Height)];}
        [SCNTransaction flush];
    }
    SCNRenderer *native=[SCNRenderer rendererWithDevice:device options:nil];native.scene=game;native.pointOfView=gameCamera;native.autoenablesDefaultLighting=NO;
    id<MTLTexture> tex=Target(device,MTLPixelFormatRGBA16Float,YES),depth=Target(device,MTLPixelFormatDepth32Float,NO);
    MemoryReceipt("loaded",device);
    FixedNodeDelegate *delegate=nil;
    if(direct) @autoreleasepool {
        NSError *error=nil;id<MTLLibrary> library=[device newLibraryWithURL:[NSURL fileURLWithPath:shader] error:&error];if(!library)NSLog(@"%@",error);CHECK(library);
        delegate=[FixedNodeDelegate new];delegate.pass=[[WorldFixedPass alloc] initWithDevice:device library:library colorFormat:MTLPixelFormatRGBA16Float depthFormat:MTLPixelFormatDepth32Float blending:NO error:&error];CHECK(delegate.pass);
        delegate.meshes=[NSMapTable weakToStrongObjectsMapTable];
        NSMutableDictionary *textures=[NSMutableDictionary dictionary],*samplers=[NSMutableDictionary dictionary];MTKTextureLoader *loader=[[MTKTextureLoader alloc]initWithDevice:device];
        NSUInteger all=sw.renderer.node.childNodes.count;__block NSUInteger tris=0;
        NSSet *directReceivers=[sw.renderer conformsToProtocol:@protocol(WorldBakedDirectLightingV1)] ? [NSSet setWithArray:[(id<WorldBakedDirectLightingV1>)sw.renderer directReceivers]] : nil;
        // Every ordinary BSP batch remains in the real hierarchy with its
        // actual PVS, bounding box, transform and original shadow state.
        [sw.renderer.node enumerateChildNodesUsingBlock:^(SCNNode *n,BOOL *stop){
            if(!n.geometry||[directReceivers containsObject:n])return;
            FixedMesh *mesh=Mount(n,device,loader,textures,samplers);if(!mesh)return;
            [delegate.meshes setObject:mesh forKey:n];n.rendererDelegate=delegate;tris+=mesh.count/3;
        }];
        [SCNTransaction flush];CHECK(delegate.meshes.count>10);
        printf("COMPOSITE static world batches=%lu attached=%lu triangles=%lu textures=%lu pipeline=%lu\n",(unsigned long)all,(unsigned long)delegate.meshes.count,(unsigned long)tris,(unsigned long)textures.count,(unsigned long)delegate.pass.pipelineCount);
    }
    MemoryReceipt("prepared",device);
    double timing=0,gpu=0;
    for(int i=0;i<8;i++)@autoreleasepool {
        double start=CACurrentMediaTime();id<MTLCommandBuffer> c=[queue commandBuffer];[SCNTransaction flush];
        [native renderAtTime:2 viewport:CGRectMake(0,0,Width,Height) commandBuffer:c passDescriptor:RenderPass(tex,depth)];
        [c commit];[c waitUntilCompleted];if(c.error)NSLog(@"composite %@",c.error);CHECK(c.status==MTLCommandBufferStatusCompleted);
        double elapsed=CACurrentMediaTime()-start,g=CACurrentMediaTime();(void)g;
        if(i==0){printf("TIME firstWallMs=%.3f gpuMs=%.3f callbacks=%lu\n",elapsed*1000,(c.GPUEndTime-c.GPUStartTime)*1000,(unsigned long)delegate.calls);MemoryReceipt("first",device);}
        else{timing+=elapsed;gpu+=(c.GPUEndTime-c.GPUStartTime);}
    }
    printf("TIME steadyWallMs=%.3f steadyGpuMs=%.3f callbacks=%lu\n",timing*1000/7,gpu*1000/7,(unsigned long)delegate.calls);
    MemoryReceipt("steady",device);if(direct)CHECK(delegate.calls>0&&delegate.pass.pipelineCount==1);
    NSData *image=Read(tex);Save(image,[out stringByAppendingPathComponent:direct?@"composite-fixed.png":@"composite-native.png"]);
    [image writeToFile:[out stringByAppendingPathComponent:direct?@"composite-fixed.raw":@"composite-native.raw"] atomically:YES];
    SourceReceipt();
    return 0;
}
