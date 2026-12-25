// Isolated native fixed-world single-owner witness. No production switch.
#import "../../../games/driftline/cgame/Driftline.h"
#import "Shared.h"
#import "World.h"
#import "TextureImages.h"
#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import "WorldLighting.h"
#import <malloc/malloc.h>
#import <mach/mach_vm.h>
#import <CommonCrypto/CommonDigest.h>
#import <QuartzCore/QuartzCore.h>
#import "Observe.h"
#include <float.h>
#include <math.h>
#include <mach/mach.h>

#define CHECK(x) do {if(!(x)){fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);exit(1);}}while(0)
enum { Width=800, Height=450 };
@interface FixedTestWorld : DWorld @end
@implementation FixedTestWorld
- (NSURL *)saveURL {static NSURL *url;static dispatch_once_t once;dispatch_once(&once,^{url=[[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];});return url;}
@end

static id<MTLTexture> Target(id<MTLDevice> device,MTLPixelFormat format,BOOL shared) {
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:Width height:Height mipmapped:NO];
    d.storageMode=shared?MTLStorageModeShared:MTLStorageModePrivate;d.usage=MTLTextureUsageRenderTarget;
    return [device newTextureWithDescriptor:d];
}
static MTLRenderPassDescriptor *RenderPass(id<MTLTexture> color,id<MTLTexture> depth) {
    MTLRenderPassDescriptor *p=[MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture=color;p.colorAttachments[0].loadAction=MTLLoadActionClear;
    p.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,1);p.colorAttachments[0].storeAction=MTLStoreActionStore;
    p.depthAttachment.texture=depth;p.depthAttachment.loadAction=MTLLoadActionClear;
    p.depthAttachment.clearDepth=1;p.depthAttachment.storeAction=MTLStoreActionDontCare;
    return p;
}
static NSData *Read(id<MTLTexture> t) {
    NSMutableData *data=[NSMutableData dataWithLength:Width*Height*8];
    [t getBytes:data.mutableBytes bytesPerRow:Width*8 fromRegion:MTLRegionMake2D(0,0,Width,Height) mipmapLevel:0];
    return data;
}
static uint8_t sRGB(float x) {x=fmaxf(0,fminf(1,x));return (uint8_t)roundf(255*(x<=.0031308f?12.92f*x:1.055f*powf(x,1/2.4f)-.055f));}
static void Save(NSData *data,NSString *path) {
    NSBitmapImageRep *image=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:Width pixelsHigh:Height bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:Width*4 bitsPerPixel:32];
    const __fp16 *in=data.bytes;uint8_t *out=image.bitmapData;
    for(int i=0;i<Width*Height;++i){for(int c=0;c<3;c++)out[i*4+c]=sRGB((float)in[i*4+c]);out[i*4+3]=255;}
    CHECK([[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES]);
}
static simd_float4 LinearColor(NSColor *color) {
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
    CGColorRef native=CGColorCreateCopyByMatchingToColorSpace(space,kCGRenderingIntentDefault,color.CGColor,NULL);
    CGColorSpaceRelease(space);CHECK(native && CGColorGetNumberOfComponents(native)==4);
    const CGFloat *c=CGColorGetComponents(native);simd_float4 out={c[0],c[1],c[2],c[3]};CGColorRelease(native);return out;
}
typedef struct {simd_float4 tint,values,emissionAdd;simd_uint4 samplerModes;} FixedSurfaceValues;
_Static_assert(sizeof(FixedSurfaceValues)==64,"Fixed surface ABI");
typedef struct {simd_float4 position,color,fogRange;} FixedFrameValues;
_Static_assert(sizeof(FixedFrameValues)==48,"Fixed frame ABI");
// Test-time translation of exactly the shipping semantic inputs. The
// production adapter should receive these typed values when the actual game
// configures a binding, not infer them from shader text. String equality is
// only an explicit safety oracle here: any new unsupported operation falls
// back instead of accidentally disappearing from a native frame.
static BOOL Raster(id value) {
    return [value isKindOfClass:NSURL.class] || RenderTextureRasterRepresentation(value)==RenderTextureRasterCGImage ||
         RenderTextureRasterRepresentation(value)==RenderTextureRasterPlatformImage;
}
static void ExactMaterialValues(SCNMaterial *m,FixedSurfaceValues *draw,BOOL *supported) {
    draw->tint=(simd_float4){1,1,1,1};draw->values=(simd_float4){-1,0,1,0};
    *supported=NO;
    uint32_t mask=0;
    if(![m.lightingModelName isEqual:SCNLightingModelConstant])mask|=1u<<0;
    if(m.program)mask|=1u<<1;
    if(!m.readsFromDepthBuffer||!m.writesToDepthBuffer||m.transparency!=1)mask|=1u<<2;
    if(m.diffuse.mappingChannel!=0||m.multiply.mappingChannel!=1||!m.multiply.contents)mask|=1u<<3;
    if(!SCNMatrix4IsIdentity(m.diffuse.contentsTransform)||!SCNMatrix4IsIdentity(m.multiply.contentsTransform))mask|=1u<<4;
    // A constant emission color has no mapped texels; Apple's material
    // property contract says a contentsTransform does not affect a color.
    // Only validate emission UV/transform when emission is an actual raster.
    if(Raster(m.emission.contents)&&(!SCNMatrix4IsIdentity(m.emission.contentsTransform)||m.emission.mappingChannel!=0))mask|=1u<<5;
    if(m.diffuse.intensity!=1||m.multiply.intensity!=1)mask|=1u<<6;
    if(m.blendMode!=SCNBlendModeAlpha)mask|=1u<<7;
    if(RenderTextureRasterRepresentation(m.multiply.contents)!=RenderTextureRasterCGImage)mask|=1u<<8;
    if(!(Raster(m.diffuse.contents)||[m.diffuse.contents isKindOfClass:NSColor.class]))mask|=1u<<9;
    if(mask){printf("REJECT material %s flags=0x%x lighting=%s depth=%d/%d transparency=%f mapping=%ld/%ld diffuseKind=%ld lightKind=%ld blend=%ld\n",
                  (m.name?:@"unnamed").UTF8String,mask,m.lightingModelName.UTF8String,m.readsFromDepthBuffer,m.writesToDepthBuffer,m.transparency,
                  (long)m.diffuse.mappingChannel,(long)m.multiply.mappingChannel,(long)RenderTextureRasterRepresentation(m.diffuse.contents),
                  (long)RenderTextureRasterRepresentation(m.multiply.contents),(long)m.blendMode);return;}
    if([m.diffuse.contents isKindOfClass:NSColor.class])draw->tint=LinearColor(m.diffuse.contents);
    if(Raster(m.emission.contents))draw->values.y=m.emission.intensity;
    else if([m.emission.contents isKindOfClass:NSColor.class])draw->emissionAdd=LinearColor(m.emission.contents)*m.emission.intensity;
    else if(m.emission.contents){printf("REJECT emission value %s kind=%ld\n",(m.name?:@"unnamed").UTF8String,(long)RenderTextureRasterRepresentation(m.emission.contents));return;}
    NSString *expected=nil;
    NSMutableString *surface=nil;
    if (Raster(m.emission.contents)||[m.name isEqual:@"PropScanStatus"])surface=[@"_surface.diffuse.rgb *= _surface.multiply.rgb;\n_surface.multiply.rgb = 1.0;\n" mutableCopy];
    NSString *tint=[m.name isEqual:@"PropVent"]?@"float3(.56,.60,.63)":([m.name isEqual:@"PropHazard"]?@"float3(.94,.74,.22)":nil);
    if(tint){if(!surface)surface=[NSMutableString string];[surface appendFormat:@"_surface.diffuse.rgb *= %@;\n",tint];
        simd_float3 t=[m.name isEqual:@"PropVent"]?(simd_float3){.56,.60,.63}:(simd_float3){.94,.74,.22};
        draw->tint=(simd_float4){draw->tint.x*t.x,draw->tint.y*t.y,draw->tint.z*t.z,draw->tint.w};}
    if(surface)expected=[@"#pragma body\n" stringByAppendingString:surface];
    if(expected ? (m.shaderModifiers.count!=1 || ![m.shaderModifiers[SCNShaderModifierEntryPointSurface] isEqual:expected]) : m.shaderModifiers.count){printf("REJECT modifier operation %s count=%lu\n",(m.name?:@"unnamed").UTF8String,(unsigned long)m.shaderModifiers.count);return;}
    *supported=YES;
}
// Fixed review bridge uses original native SceneKit geometry and original
// material owners. No MTLBuffer upload, geometry copy or second renderer.
// The test translates already-existing material states only once; the future
// production caller would supply FixedSurfaceValues during binding creation.
static id<MTLTexture> SolidTexture(id<MTLDevice> device,uint8_t v){
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:1 height:1 mipmapped:NO];
    d.usage=MTLTextureUsageShaderRead;d.storageMode=MTLStorageModeShared;
    id<MTLTexture> texture=[device newTextureWithDescriptor:d];CHECK(texture);
    uint8_t pixel[]={v,v,v,255};[texture replaceRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0 withBytes:pixel bytesPerRow:4];return texture;
}
static BOOL PhotoMode(SCNMaterialProperty *p,uint32_t *mode) {
    *mode=0;
    if(!Raster(p.contents))return YES;
    if(p.wrapS!=SCNWrapModeRepeat&&p.wrapS!=SCNWrapModeClamp)return NO;
    if(p.wrapT!=SCNWrapModeRepeat&&p.wrapT!=SCNWrapModeClamp)return NO;
    if(p.minificationFilter!=SCNFilterModeLinear||p.magnificationFilter!=SCNFilterModeLinear)return NO;
    *mode=(p.wrapS==SCNWrapModeRepeat?1u:0)|(p.wrapT==SCNWrapModeRepeat?2u:0);
    // The documented anisotropy setting only affects mipmapped textures.
    if(p.mipFilter==SCNFilterModeNone)return YES;
    // The actual BSP copy reports FLT_MAX for every mipmapped photo
    // (native highest supported level, not the pre-copy requested 4).
    // Apple's documented Metal maximum is 16. The previous direct frame
    // witness also sampled these actual bindings with this exact cap.
    if(p.mipFilter==SCNFilterModeLinear&&p.maxAnisotropy==FLT_MAX){*mode|=4;return YES;}
    return NO;
}
static BOOL GeometryEligible(SCNGeometry *g) {
    return g.materials.count==1 && g.geometryElementCount==1 && !g.shaderModifiers.count && !g.program &&
        [g geometryElementAtIndex:0].primitiveType==SCNGeometryPrimitiveTypeTriangles &&
        [g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].count==1 &&
        [g geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].count==1 &&
        [g geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].count==1 &&
        [g geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].count>=2;
}
@interface FixedSceneProgram : NSObject<SCNProgramDelegate>
@property(nonatomic,readonly) SCNProgram *program;
@property FixedFrameValues frame;
- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library;
- (BOOL)bind:(SCNMaterial *)material;
@end
@implementation FixedSceneProgram {
    SCNMaterialProperty *_white,*_black;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device library:(id<MTLLibrary>)library {
    if(!(self=[super init]))return nil;
    _white=[SCNMaterialProperty materialPropertyWithContents:SolidTexture(device,255)];
    _black=[SCNMaterialProperty materialPropertyWithContents:SolidTexture(device,0)];
    _program=[SCNProgram new];_program.library=library;_program.vertexFunctionName=@"fixedSceneVertex";_program.fragmentFunctionName=@"fixedScenePixel";
    _program.opaque=YES;_program.delegate=self;
    __weak FixedSceneProgram *weakSelf=self;
    [_program handleBindingOfBufferNamed:@"worldFrame" frequency:SCNBufferFrequencyPerFrame usingBlock:^(id<SCNBufferStream> buffer,SCNNode *n,id<SCNShadable> s,SCNRenderer *r){
        FixedFrameValues values=weakSelf.frame;
        SCNScene *scene=r.scene;values.fogRange=(simd_float4){scene.fogStartDistance,scene.fogEndDistance,scene.fogDensityExponent,0};
        [buffer writeBytes:&values length:sizeof values];
    }];
    return self;
}
- (void)program:(SCNProgram *)program handleError:(NSError *)error {NSLog(@"Fixed scene program failed: %@",error);abort();}
- (BOOL)bind:(SCNMaterial *)m {
    FixedSurfaceValues values={0};BOOL supported=NO;ExactMaterialValues(m,&values,&supported);
    uint32_t baseMode,emitMode;
    if(!supported||[m.name isEqual:@"PropScanStatus"])return NO;
    if(!PhotoMode(m.diffuse,&baseMode)||!PhotoMode(m.emission,&emitMode)){
        printf("REJECT sampler %s diffuse wrap=%ld/%ld filter=%ld/%ld/%ld aniso=%g emission wrap=%ld/%ld filter=%ld/%ld/%ld aniso=%g\n",
            (m.name?:@"unnamed").UTF8String,(long)m.diffuse.wrapS,(long)m.diffuse.wrapT,(long)m.diffuse.minificationFilter,(long)m.diffuse.magnificationFilter,(long)m.diffuse.mipFilter,m.diffuse.maxAnisotropy,
            (long)m.emission.wrapS,(long)m.emission.wrapT,(long)m.emission.minificationFilter,(long)m.emission.magnificationFilter,(long)m.emission.mipFilter,m.emission.maxAnisotropy);return NO;
    }
    SCNMaterialProperty *lm=m.multiply;
    if(lm.wrapS!=SCNWrapModeClamp||lm.wrapT!=SCNWrapModeClamp||lm.minificationFilter!=SCNFilterModeLinear||
       lm.magnificationFilter!=SCNFilterModeLinear||lm.mipFilter!=SCNFilterModeNone){
        printf("REJECT light sampler %s wrap=%ld/%ld filter=%ld/%ld/%ld aniso=%g\n",(m.name?:@"unnamed").UTF8String,(long)lm.wrapS,(long)lm.wrapT,(long)lm.minificationFilter,(long)lm.magnificationFilter,(long)lm.mipFilter,lm.maxAnisotropy);return NO;
    }
    values.samplerModes=(simd_uint4){baseMode,emitMode,0,0};
    // Keep the existing property identity and contents. SceneKit owns all
    // resident texture/index/vertex resources exactly as before. No GPU
    // upload or image loader is invoked here, and no copy of m is retained.
    // Set the documented program before binding its custom symbols.
    m.shaderModifiers=nil;m.program=_program;
    [m setValue:Raster(m.diffuse.contents)?m.diffuse:_white forKey:@"worldBase"];
    [m setValue:lm forKey:@"worldLight"];
    [m setValue:Raster(m.emission.contents)?m.emission:_black forKey:@"worldEmission"];
    [m setValue:[NSData dataWithBytes:&values length:sizeof values] forKey:@"worldMaterial"];
    return YES;
}
@end
static BOOL Visible(SCNNode *n) {for(;n;n=n.parentNode)if(n.hidden || n.opacity<1)return NO;return YES;}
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


static void RouteToSite(DWorld *w,DRenderer *r,NSInteger site) {
    // These are actual Driftline walkable camera sites. Use the same initial
    // player/camera simulation in all three disposable fresh processes.
    simd_float3 origin=site==0?(simd_float3){-15,0,53.42f}:(simd_float3){-15.5f,0,53.4f};
    simd_float3 target=site==0?(simd_float3){-22.74f,1.49f,51.62f}:(simd_float3){-10,1.49f,47.8f};
    w.player.position=origin;simd_float3 d=target-origin;
    w.lookYaw=atan2f(d.x,d.z);w.lookPitch=-.03f;
    for(int tick=0;tick<120;++tick){[w step:1.f/60 input:(DInput){0}];[r sync:1.f/60 viewport:CGSizeMake(Width,Height)];}
    [SCNTransaction flush];
}
static void Stage(const char *point,id<MTLDevice> device,BOOL trace) {
    if(trace)ObserveReceipt(point);else MemoryReceipt(point,device);
}
static int Review(NSString *out,NSString *shader,NSString *label) {
    BOOL trace=[label hasPrefix:@"trace-"];
    BOOL candidate=[label isEqual:@"fixed"]||[label isEqual:@"trace-fixed"];
    [NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();CHECK(device);if(trace)ObserveDeviceCreations(device);id<MTLCommandQueue> queue=[device newCommandQueue];CHECK(queue);
    DWorld *w=[[FixedTestWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];CHECK(w);
    SCNScene *game=[SCNScene scene];SCNNode *gameCamera=[SCNNode node];gameCamera.camera=[SCNCamera camera];[game.rootNode addChildNode:gameCamera];
    WorldScene *sw=[[WorldScene alloc]initWithParent:game.rootNode];
    DRenderer *dr;
    @autoreleasepool {dr=[[DRenderer alloc]initWithWorld:w scene:game camera:gameCamera parent:game.rootNode worldScene:sw device:device];
        [dr sync:0 viewport:CGSizeMake(Width,Height)];CHECK(sw.renderer&&!dr.stationLoadError);
        RouteToSite(w,dr,0);
    }
    SCNRenderer *native=[SCNRenderer rendererWithDevice:device options:nil];native.scene=game;native.pointOfView=gameCamera;native.autoenablesDefaultLighting=NO;
    id<MTLTexture> tex=Target(device,MTLPixelFormatRGBA16Float,YES),depth=Target(device,MTLPixelFormatDepth32Float,NO);
    printf("RUN %s device=%s immutable-library=%s\n",label.UTF8String,device.name.UTF8String,shader.pathExtension.UTF8String);
    Stage("loaded",device,trace);
    __attribute__((objc_precise_lifetime)) FixedSceneProgram *bridge=nil;
    if(candidate)@autoreleasepool {
        CHECK([shader.pathExtension isEqual:@"metallib"]);
        NSError *error=nil;id<MTLLibrary> library=[device newLibraryWithURL:[NSURL fileURLWithPath:shader] error:&error];if(!library)NSLog(@"%@",error);
        CHECK(library&&library.functionNames.count==2);
        bridge=[[FixedSceneProgram alloc]initWithDevice:device library:library];CHECK(bridge.program);
        NSMutableSet *staticM=[NSMutableSet set],*excluded=[NSMutableSet set],*bound=[NSMutableSet set],*omitted=[NSMutableSet set];
        // Real BSP bindings, not an arbitrary traversal of the dynamic scene.
        WorldEnumerateStaticMaterials(sw.renderer,^(NSString *name,SCNMaterial *m){[staticM addObject:m];});
        __block NSUInteger badGeometry=0;NSMutableSet *geometryReceipts=[NSMutableSet set];
        [sw.renderer.node enumerateChildNodesUsingBlock:^(SCNNode *n,BOOL *stop){
            SCNGeometry *g=n.geometry;if(!g||GeometryEligible(g))return;
            ++badGeometry;[excluded addObjectsFromArray:g.materials];
            NSString *receipt=[NSString stringWithFormat:@"materials=%lu elements=%ld shaderMods=%lu program=%d primitive=%ld position=%lu normal=%lu color=%lu uv=%lu",
                (unsigned long)g.materials.count,(long)g.geometryElementCount,(unsigned long)g.shaderModifiers.count,g.program!=nil,(long)(g.geometryElementCount?[g geometryElementAtIndex:0].primitiveType:-1),
                (unsigned long)[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].count,(unsigned long)[g geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].count,
                (unsigned long)[g geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].count,(unsigned long)[g geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].count];
            [geometryReceipts addObject:receipt];
        }];
        printf("GEOMETRY rejection nodes=%lu materials=%lu variants=%s\n",(unsigned long)badGeometry,(unsigned long)excluded.count,[[[geometryReceipts allObjects] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@"; "].UTF8String);
        if([sw.renderer conformsToProtocol:@protocol(WorldBakedDirectLightingV1)]) {
            // The provider may restore the baked native material after a
            // direct fixture shadow. Leave entire real producer binding
            // alone; this experiment must not alter that lighting contract.
            for(SCNNode *n in [(id<WorldBakedDirectLightingV1>)sw.renderer directReceivers]){
                [excluded addObjectsFromArray:n.geometry.materials];
                for(SCNMaterial *m in staticM)if([n.name isEqual:m.name]) [excluded addObject:m];
            }
        }
        printf("ACTUAL direct fixture excluded binding count=%lu\n",(unsigned long)excluded.count);
        for(SCNMaterial *m in staticM) {
            if([excluded containsObject:m]||![bridge bind:m]){
                [omitted addObject:m.name?:@"unnamed"];
                continue;
            }
            [bound addObject:m];
        }
        __block NSUInteger all=0,allTri=0,accepted=0,acceptedTri=0,visible=0,visibleTri=0,visAccepted=0,visAcceptedTri=0;
        [sw.renderer.node enumerateChildNodesUsingBlock:^(SCNNode *n,BOOL *stop){
            if(!n.geometry||![staticM containsObject:n.geometry.firstMaterial])return;
            all++;NSUInteger tri=0;for(SCNGeometryElement *e in n.geometry.geometryElements)tri+=e.primitiveCount;
            allTri+=tri;BOOL isBound=n.geometry.firstMaterial.program==bridge.program;
            accepted+=isBound;acceptedTri+=isBound?tri:0;
            if(Visible(n)){visible++;visibleTri+=tri;visAccepted+=isBound;visAcceptedTri+=isBound?tri:0;}
        }];
        printf("SINGLE-OWNER actual native material bindings=%lu/%lu one explicit SCNProgram functions=%lu all batches=%lu/%lu triangles=%lu/%lu visible batches=%lu/%lu visible triangles=%lu/%lu omitted: %s\n",
            (unsigned long)bound.count,(unsigned long)staticM.count,(unsigned long)library.functionNames.count,
            (unsigned long)accepted,(unsigned long)all,(unsigned long)acceptedTri,(unsigned long)allTri,
            (unsigned long)visAccepted,(unsigned long)visible,(unsigned long)visAcceptedTri,(unsigned long)visibleTri,
            [[[omitted allObjects] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@", "].UTF8String);
        CHECK(bound.count>10&&all>0&&visAcceptedTri>visibleTri*.85);
        [SCNTransaction flush];
    }
    Stage("prepared",device,trace);
    for(NSInteger site=0;site<2;site++) {
        if(site) @autoreleasepool {RouteToSite(w,dr,site);}
        double timing=0,gpu=0;
        for(int i=0;i<8;i++)@autoreleasepool {
            double start=CACurrentMediaTime();id<MTLCommandBuffer> c=[queue commandBuffer];[SCNTransaction flush];
            [native renderAtTime:2+site viewport:CGRectMake(0,0,Width,Height) commandBuffer:c passDescriptor:RenderPass(tex,depth)];
            [c commit];[c waitUntilCompleted];if(c.error)NSLog(@"composite %@",c.error);CHECK(c.status==MTLCommandBufferStatusCompleted);
            double elapsed=CACurrentMediaTime()-start;
            if(i==0){printf("TIME site=%ld firstWallMs=%.3f gpuMs=%.3f\n",(long)site,elapsed*1000,(c.GPUEndTime-c.GPUStartTime)*1000);if(!site)Stage("first",device,trace);}
            else{timing+=elapsed;gpu+=(c.GPUEndTime-c.GPUStartTime);}
        }
        printf("TIME site=%ld steadyWallMs=%.3f steadyGpuMs=%.3f\n",(long)site,timing*1000/7,gpu*1000/7);
        Stage(site?"steady2":"steady",device,trace);
        if(!trace) @autoreleasepool {
            NSData *image=Read(tex);NSString *stem=[NSString stringWithFormat:@"%@-%ld",label,(long)site];
            Save(image,[out stringByAppendingPathComponent:[stem stringByAppendingString:@".png"]]);
            CHECK([image writeToFile:[out stringByAppendingPathComponent:[stem stringByAppendingString:@".raw"]] atomically:YES]);
        }
    }
    if(!trace)SourceReceipt();else ObserveReceipt("end-of-render");
    return 0;
}
int main(int argc,char **argv){@autoreleasepool {CHECK(argc==4);return Review(@(argv[1]),@(argv[2]),@(argv[3]));}}
