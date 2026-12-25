// This native witness uses the real production Driftline world loader,
// textures, Q3 batches and camera site, then independently draws the exact
// supported ordinary surfaces with one fixed Metal program. It is not a
// replacement for gameplay or a claim that omitted materials were migrated.
#import "WorldFixed.h"
#if FIXED_SIGNAL
#import "../../../games/signal-breach/cgame/BreachDepot.h"
#else
#import "../../../games/driftline/cgame/Driftline.h"
#endif
#import "Shared.h"
#import "World.h"
#import "TextureImages.h"
#import <Cocoa/Cocoa.h>
#import <MetalKit/MetalKit.h>
#include <math.h>
#include <mach/mach.h>

#define CHECK(x) do {if(!(x)){fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);exit(1);}}while(0)
enum { Width=800, Height=450 };
#if !FIXED_SIGNAL
@interface FixedTestWorld : DWorld @end
@implementation FixedTestWorld
- (NSURL *)saveURL {static NSURL *url;static dispatch_once_t once;dispatch_once(&once,^{url=[[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];});return url;}
@end
#endif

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
static simd_float4x4 Perspective(float fov,float aspect,float n,float f) {
    float y=1/tanf(fov*.5f),x=y/aspect,z=f/(n-f);
    return (simd_float4x4){.columns={{x,0,0,0},{0,y,0,0},{0,0,z,-1},{0,0,n*z,0}}};
}
static simd_float4 LinearColor(NSColor *color) {
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
    CGColorRef native=CGColorCreateCopyByMatchingToColorSpace(space,kCGRenderingIntentDefault,color.CGColor,NULL);
    CGColorSpaceRelease(space);CHECK(native && CGColorGetNumberOfComponents(native)==4);
    const CGFloat *c=CGColorGetComponents(native);simd_float4 out={c[0],c[1],c[2],c[3]};CGColorRelease(native);return out;
}
// Test-time translation of exactly the shipping semantic inputs. The
// production adapter should receive these typed values when the actual game
// configures a binding, not infer them from shader text. String equality is
// only an explicit safety oracle here: any new unsupported operation falls
// back instead of accidentally disappearing from a native frame.
static NSDictionary *SignalPlan;
static BOOL Raster(id value) {
    return [value isKindOfClass:NSURL.class] || RenderTextureRasterRepresentation(value)==RenderTextureRasterCGImage ||
         RenderTextureRasterRepresentation(value)==RenderTextureRasterPlatformImage;
}
static void ExactMaterialValues(SCNMaterial *m,WorldFixedDraw *draw,BOOL *supported) {
    draw->tint=(simd_float4){1,1,1,1};draw->values=(simd_float4){-1,0,1,0};
    *supported=NO;
    if (![m.lightingModelName isEqual:SCNLightingModelConstant] || m.program ||
        !m.readsFromDepthBuffer || !m.writesToDepthBuffer || m.transparency!=1 ||
        m.diffuse.mappingChannel!=0 || m.multiply.mappingChannel!=1 || !m.multiply.contents ||
        !SCNMatrix4IsIdentity(m.diffuse.contentsTransform) || !SCNMatrix4IsIdentity(m.multiply.contentsTransform) ||
        !SCNMatrix4IsIdentity(m.emission.contentsTransform) || m.emission.mappingChannel!=0 ||
        m.diffuse.intensity!=1 || m.multiply.intensity!=1 || m.blendMode!=SCNBlendModeAlpha ||
        RenderTextureRasterRepresentation(m.multiply.contents)!=RenderTextureRasterCGImage ||
        !(Raster(m.diffuse.contents)||[m.diffuse.contents isKindOfClass:NSColor.class]))return;
    if([m.diffuse.contents isKindOfClass:NSColor.class])draw->tint=LinearColor(m.diffuse.contents);
    if(Raster(m.emission.contents))draw->values.y=m.emission.intensity;
    else if([m.emission.contents isKindOfClass:NSColor.class])draw->emissionAdd=LinearColor(m.emission.contents)*m.emission.intensity;
    else if(m.emission.contents)return;
    NSString *expected=nil;
#if FIXED_SIGNAL
    NSString *role=SignalPlan[@"shaders"][m.name];if(!role)return;
    BOOL grille=[role isEqual:@"industrial/service-panels"];
    expected=BreachBakedSurfaceShader(grille,1.f);
    if(grille)draw->values.x=.5f;
    NSArray *paint=SignalPlan[@"propPaint"][m.name];
    if(paint.count==2){
        simd_float3 tint=BreachLightRGB([paint[0] unsignedIntValue]);
        expected=[expected stringByAppendingFormat:@"\n_surface.diffuse.rgb *= float3(%.6f,%.6f,%.6f);",tint.x,tint.y,tint.z];
        draw->tint=(simd_float4){draw->tint.x*tint.x,draw->tint.y*tint.y,draw->tint.z*tint.z,draw->tint.w};
        if([paint[1] boolValue]){
            expected=[expected stringByAppendingFormat:@"\n_surface.emission.rgb += float3(%.6f,%.6f,%.6f);",tint.x*.8,tint.y*.8,tint.z*.8];
            draw->emissionAdd+=(simd_float4){tint.x*.8f,tint.y*.8f,tint.z*.8f,0};
        }
    }
#else
    NSMutableString *surface=nil;
    if (Raster(m.emission.contents)||[m.name isEqual:@"PropScanStatus"])surface=[@"_surface.diffuse.rgb *= _surface.multiply.rgb;\n_surface.multiply.rgb = 1.0;\n" mutableCopy];
    NSString *tint=[m.name isEqual:@"PropVent"]?@"float3(.56,.60,.63)":([m.name isEqual:@"PropHazard"]?@"float3(.94,.74,.22)":nil);
    if(tint){if(!surface)surface=[NSMutableString string];[surface appendFormat:@"_surface.diffuse.rgb *= %@;\n",tint];
        simd_float3 t=[m.name isEqual:@"PropVent"]?(simd_float3){.56,.60,.63}:(simd_float3){.94,.74,.22};
        draw->tint=(simd_float4){draw->tint.x*t.x,draw->tint.y*t.y,draw->tint.z*t.z,draw->tint.w};}
    if(surface)expected=[@"#pragma body\n" stringByAppendingString:surface];
#endif
    if(expected ? (m.shaderModifiers.count!=1 || ![m.shaderModifiers[SCNShaderModifierEntryPointSurface] isEqual:expected]) : m.shaderModifiers.count)return;
    *supported=YES;
}
static BOOL Visible(SCNNode *n) {for(;n;n=n.parentNode)if(n.hidden || n.opacity<1)return NO;return YES;}
static BOOL Layout(SCNGeometrySource *s,SCNGeometrySource *base,NSInteger comps) {
    return s && s.floatComponents && s.bytesPerComponent==sizeof(float) && s.componentsPerVector==comps &&
        s.dataStride==base.dataStride && s.dataOffset%sizeof(float)==0 && s.dataOffset+(size_t)comps*sizeof(float)<=s.dataStride &&
        s.vectorCount==base.vectorCount && (s.data==base.data||[s.data isEqualToData:base.data]);
}
static MTLSamplerAddressMode Address(SCNWrapMode mode) {return mode==SCNWrapModeRepeat?MTLSamplerAddressModeRepeat:MTLSamplerAddressModeClampToEdge;}
static id<MTLSamplerState> Sampler(id<MTLDevice> device,NSMutableDictionary *cache,SCNMaterialProperty *p) {
    NSArray *key=@[@(p.wrapS),@(p.wrapT),@(p.minificationFilter),@(p.magnificationFilter),@(p.mipFilter),@(p.maxAnisotropy)];
    id<MTLSamplerState> s=cache[key];if(s)return s;
    MTLSamplerDescriptor *d=[MTLSamplerDescriptor new];d.sAddressMode=Address(p.wrapS);d.tAddressMode=Address(p.wrapT);
    d.minFilter=p.minificationFilter==SCNFilterModeNearest?MTLSamplerMinMagFilterNearest:MTLSamplerMinMagFilterLinear;
    d.magFilter=p.magnificationFilter==SCNFilterModeNearest?MTLSamplerMinMagFilterNearest:MTLSamplerMinMagFilterLinear;
    d.mipFilter=p.mipFilter==SCNFilterModeNone?MTLSamplerMipFilterNotMipmapped:
      (p.mipFilter==SCNFilterModeNearest?MTLSamplerMipFilterNearest:MTLSamplerMipFilterLinear);
    d.maxAnisotropy=MAX(1,MIN(16,(NSUInteger)p.maxAnisotropy));
    s=[device newSamplerStateWithDescriptor:d];CHECK(s);cache[key]=s;return s;
}
static id<MTLTexture> Texture(MTKTextureLoader *loader,NSMutableDictionary *cache,SCNMaterialProperty *p,BOOL linear) {
    id image=p.contents;if(!Raster(image))return nil;
    id keyImage=[image isKindOfClass:NSURL.class]?image:[NSValue valueWithNonretainedObject:image];
    NSArray *key=@[keyImage,@(linear),@(p.mipFilter!=SCNFilterModeNone)];
    id<MTLTexture> tex=cache[key];if(tex)return tex;
    if(linear){
        CGImageRef cg=(__bridge CGImageRef)image;CFDataRef bytes=CGDataProviderCopyData(CGImageGetDataProvider(cg));
        CHECK(bytes&&CFDataGetLength(bytes)>=4);const UInt8 *pixel=CFDataGetBytePtr(bytes);CHECK(pixel[0]==255&&pixel[1]==255&&pixel[2]==255);CFRelease(bytes);
    }
    NSDictionary *options=@{MTKTextureLoaderOptionSRGB:@(!linear),MTKTextureLoaderOptionGenerateMipmaps:@(p.mipFilter!=SCNFilterModeNone),MTKTextureLoaderOptionOrigin:MTKTextureLoaderOriginTopLeft};
    NSError *error=nil;
    if([image isKindOfClass:NSURL.class])tex=[loader newTextureWithContentsOfURL:image options:options error:&error];
    else {
        CGImageRef cg=RenderTextureRasterRepresentation(image)==RenderTextureRasterCGImage?(__bridge CGImageRef)image:[(NSImage*)image CGImageForProposedRect:NULL context:nil hints:nil];CHECK(cg);
        tex=[loader newTextureWithCGImage:cg options:options error:&error];
    }
    if(!tex)NSLog(@"Fixed world texture: %@",error);CHECK(tex);cache[key]=tex;return tex;
}
@interface FixedMesh : NSObject
@property WorldFixedDraw draw;
@property(nonatomic,strong) id<MTLBuffer> vertices,indices;
@property(nonatomic,strong) id<MTLTexture> base,light,emission;
@property(nonatomic,strong) id<MTLSamplerState> baseSampler,lightSampler,emitSampler;
@property MTLIndexType type;
@property NSUInteger count,neutralVertices,litVertices;
@property BOOL doubleSided;
@end
@implementation FixedMesh @end

static FixedMesh *Mount(SCNNode *node,id<MTLDevice> device,MTKTextureLoader *loader,NSMutableDictionary *textures,NSMutableDictionary *samplers) {
    SCNGeometry *g=node.geometry;SCNMaterial *m=g.firstMaterial;
    WorldFixedDraw options={0};BOOL supported=NO;ExactMaterialValues(m,&options,&supported);
    if(g.materials.count!=1||g.geometryElementCount!=1||g.shaderModifiers.count||!supported)return nil;
    SCNGeometryElement *e=[g geometryElementAtIndex:0];
    if(e.primitiveType!=SCNGeometryPrimitiveTypeTriangles || (e.bytesPerIndex!=2 && e.bytesPerIndex!=4))return nil;
    SCNGeometrySource *v=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    NSArray *uv=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord];
    SCNGeometrySource *color=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
    SCNGeometrySource *normal=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
    if(!Layout(v,v,3)||uv.count<2||!Layout(uv[0],v,2)||!Layout(uv[1],v,2)||(color&&!Layout(color,v,4))||(normal&&!Layout(normal,v,3)))return nil;
    CHECK(v.data.length==(NSUInteger)v.vectorCount*v.dataStride && e.data.length>=e.primitiveCount*3*e.bytesPerIndex);
    FixedMesh *mesh=[FixedMesh new];
    mesh.vertices=[device newBufferWithBytes:v.data.bytes length:v.data.length options:MTLResourceStorageModeShared];
    mesh.indices=[device newBufferWithBytes:e.data.bytes length:e.data.length options:MTLResourceStorageModeShared];
    CHECK(mesh.vertices&&mesh.indices);
    mesh.type=e.bytesPerIndex==2?MTLIndexTypeUInt16:MTLIndexTypeUInt32;mesh.count=e.primitiveCount*3;
    if(Raster(m.diffuse.contents))mesh.base=Texture(loader,textures,m.diffuse,NO);
    mesh.light=Texture(loader,textures,m.multiply,YES);
    if(Raster(m.emission.contents))mesh.emission=Texture(loader,textures,m.emission,NO);
    mesh.baseSampler=Sampler(device,samplers,m.diffuse);mesh.lightSampler=Sampler(device,samplers,m.multiply);mesh.emitSampler=Sampler(device,samplers,m.emission);
    mesh.doubleSided=m.doubleSided;
    options.model=node.simdWorldTransform;
    options.layout=(simd_uint4){(uint32_t)(v.dataStride/4),(uint32_t)(v.dataOffset/4),(uint32_t)([uv[0] dataOffset]/4),(uint32_t)([uv[1] dataOffset]/4)};
    options.channels=(simd_uint4){color?(uint32_t)(color.dataOffset/4):UINT32_MAX,normal?(uint32_t)(normal.dataOffset/4):UINT32_MAX,0,0};
    mesh.draw=options;
    // Q3 lightmapped faces have unit vertex RGB; real vertex-lit props use
    // the neutral first atlas texel and baked non-unit vertex colors. Inspect
    // actual source vertices so both paths must be covered by the same PSO.
    if(color){
        simd_float2 neutral={.5f/mesh.light.width,.5f/mesh.light.height};
        const float *data=v.data.bytes;uint32_t stride=options.layout.x;
        for(NSUInteger i=0;i<v.vectorCount;i++){
            const float *row=data+i*stride;simd_float2 lm={row[options.layout.w],row[options.layout.w+1]};
            if(simd_distance(lm,neutral)<1.e-6f){const float *c=row+options.channels.x;
                if(fabsf(c[0]-1)+fabsf(c[1]-1)+fabsf(c[2]-1)>1.e-4f)mesh.neutralVertices++;
            }else {const float *c=row+options.channels.x;CHECK(fabsf(c[0]-1)+fabsf(c[1]-1)+fabsf(c[2]-1)<1.e-3f);mesh.litVertices++;}
        }
    }
    return mesh;
}
static void Draw(WorldFixedPass *pass,id<MTLRenderCommandEncoder> encoder,FixedMesh *mesh) {
    [pass draw:mesh.draw encoder:encoder vertices:mesh.vertices indices:mesh.indices indexType:mesh.type indexCount:mesh.count
        base:mesh.base light:mesh.light emission:mesh.emission baseSampler:mesh.baseSampler lightSampler:mesh.lightSampler
        emissionSampler:mesh.emitSampler?:mesh.baseSampler doubleSided:mesh.doubleSided];
}
static NSData *NativeFrame(id<MTLDevice> device,id<MTLCommandQueue> queue,SCNRenderer *r) {
    id<MTLTexture> tex=Target(device,MTLPixelFormatRGBA16Float,YES),depth=Target(device,MTLPixelFormatDepth32Float,NO);
    id<MTLCommandBuffer> c=[queue commandBuffer];[SCNTransaction flush];
    [r renderAtTime:1 viewport:CGRectMake(0,0,Width,Height) commandBuffer:c passDescriptor:RenderPass(tex,depth)];
    [c commit];[c waitUntilCompleted];CHECK(c.status==MTLCommandBufferStatusCompleted);return Read(tex);
}
static NSData *FixedFrame(id<MTLDevice> device,id<MTLCommandQueue> queue,WorldFixedPass *pass,WorldFixedFrame frame,NSArray<FixedMesh*> *rows) {
    id<MTLTexture> tex=Target(device,MTLPixelFormatRGBA16Float,YES),depth=Target(device,MTLPixelFormatDepth32Float,NO);
    id<MTLCommandBuffer> c=[queue commandBuffer];id<MTLRenderCommandEncoder> enc=[c renderCommandEncoderWithDescriptor:RenderPass(tex,depth)];
    [pass begin:enc frame:frame];for(FixedMesh *mesh in rows)Draw(pass,enc,mesh);[enc endEncoding];
    [c commit];[c waitUntilCompleted];if(c.error)NSLog(@"Fixed frame %@",c.error);CHECK(c.status==MTLCommandBufferStatusCompleted);return Read(tex);
}
static void Compare(NSData *a,NSData *b) {
    const __fp16 *p=a.bytes,*q=b.bytes;NSUInteger unionCount=0,common=0,near=0;double absSum=0,base=0,candidate=0;
    for(int i=0;i<Width*Height;++i){
        float am=0,bm=0;for(int c=0;c<3;c++){float x=p[4*i+c],y=q[4*i+c];CHECK(isfinite(x)&&isfinite(y));am+=x;bm+=y;}
        if(am>.0001f||bm>.0001f)unionCount++;
        if(am>.0001f&&bm>.0001f){common++;float err=0;for(int c=0;c<3;c++)err+=fabsf((float)p[4*i+c]-(float)q[4*i+c]);absSum+=err/3;near+=err/3<.025;}
        base+=am;candidate+=bm;
    }
    printf("A/B coverage union=%lu common=%lu overlap=%.6f commonMAE=%.6f near2.5%%=%.6f linearEnergyRatio=%.6f\n",(unsigned long)unionCount,(unsigned long)common,common/(double)MAX(unionCount,1),absSum/MAX(common,1),near/(double)MAX(common,1),candidate/fmax(base,1e-10));
    CHECK(common>Width*Height/5 && common/(double)unionCount>.98 && absSum/common<.005 && candidate/base>.94 && candidate/base<1.06);
}
static void Scalar(id<MTLDevice> device,id<MTLCommandQueue> queue,WorldFixedPass *pass) {
    // Vertex data, optional textures, tint, cutoff and fog exercise exactly
    // the same program/pipeline used for the real world, with independent
    // analytical linear-HDR reference samples at screen centre.
    float vertices[][9]={{-1,-1,.5,0,0,.8,.5,.4,.75},{1,-1,.5,1,0,.8,.5,.4,.75},{-1,1,.5,0,1,.8,.5,.4,.75},{1,1,.5,1,1,.8,.5,.4,.75}};
    uint16_t indices[]={0,1,2,2,1,3};FixedMesh *mesh=[FixedMesh new];
    mesh.vertices=[device newBufferWithBytes:vertices length:sizeof vertices options:MTLResourceStorageModeShared];
    mesh.indices=[device newBufferWithBytes:indices length:sizeof indices options:MTLResourceStorageModeShared];
    mesh.type=MTLIndexTypeUInt16;mesh.count=6;mesh.doubleSided=YES;
    mesh.baseSampler=mesh.lightSampler=mesh.emitSampler=[device newSamplerStateWithDescriptor:[MTLSamplerDescriptor new]];
    mesh.draw=(WorldFixedDraw){.model=matrix_identity_float4x4,.layout={9,0,3,UINT32_MAX},.channels={5,UINT32_MAX,0,0},.tint={.5,.4,.25,.8},.values={-1,0,1,0}};
    WorldFixedFrame frame={.viewProjection=matrix_identity_float4x4,.view=matrix_identity_float4x4};
    const simd_float3 expected[]={ { .4,.2,.1 },{0,0,0},{.2,.3,.35},{.5,.4,.25} };
    for(int i=0;i<4;i++){
        WorldFixedDraw d=mesh.draw;d.values.x=i==1?.7f:-1.f;d.channels.x=i==3?UINT32_MAX:5;mesh.draw=d;
        frame.fogRange=i==2?(simd_float4){-1,0,1,1}:(simd_float4){0};frame.fogColor=(simd_float4){0,.4,.6,1};
        NSData *p=FixedFrame(device,queue,pass,frame,@[mesh]);const __fp16 *pixels=p.bytes;NSUInteger k=4*((Height/2)*Width+Width/2);
        simd_float3 actual={pixels[k],pixels[k+1],pixels[k+2]};
        printf("fixed scalar %d rgb %.4f %.4f %.4f\n",i,actual.x,actual.y,actual.z);CHECK(simd_distance(actual,expected[i])<.003);
    }
    CHECK(pass.pipelineCount==1);
}
#if !FIXED_SIGNAL
#import "FixedWorldComposite.h"
#endif
#if FIXED_SIGNAL
#import "FixedWorldSignal.h"
#endif
int main(int argc,char **argv){@autoreleasepool {
#if FIXED_SIGNAL
    CHECK(argc==3);return SignalReview(@(argv[1]),@(argv[2]));
#else
    if(argc==4)return Composite(@(argv[1]),@(argv[2]),!strcmp(argv[3],"--composite-direct"));
    CHECK(argc==3);NSString *out=@(argv[1]),*shader=@(argv[2]);
    [NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();CHECK(device);id<MTLCommandQueue> queue=[device newCommandQueue];CHECK(queue);
    NSError *error=nil;id<MTLLibrary> library=nil;
    if([shader.pathExtension isEqual:@"metallib"])library=[device newLibraryWithURL:[NSURL fileURLWithPath:shader] error:&error];
    else {
        // macOS hosted toolchains that lack the offline Metal component still
        // qualify exact static source compiled explicitly once, not generated
        // material shader strings. The receipt records the distinction.
        NSString *code=[NSString stringWithContentsOfFile:shader encoding:NSUTF8StringEncoding error:&error];CHECK(code);
        library=[device newLibraryWithSource:code options:nil error:&error];
    }
    if(!library)NSLog(@"Fixed shader %@",error);CHECK(library&&library.functionNames.count==2);
    WorldFixedPass *pass=[[WorldFixedPass alloc] initWithDevice:device library:library colorFormat:MTLPixelFormatRGBA16Float depthFormat:MTLPixelFormatDepth32Float blending:NO error:&error];
    if(!pass)NSLog(@"Fixed pipeline %@",error);CHECK(pass&&pass.pipelineCount==1);
    printf("device=%s immutable-library=%s functions=%lu actual-pipelines=%lu\n",device.name.UTF8String,shader.pathExtension.UTF8String,(unsigned long)library.functionNames.count,(unsigned long)pass.pipelineCount);
    Scalar(device,queue,pass);
    DWorld *w=[[FixedTestWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];CHECK(w);
    SCNScene *game=[SCNScene scene];SCNNode *gameCamera=[SCNNode node];gameCamera.camera=[SCNCamera camera];[game.rootNode addChildNode:gameCamera];
    WorldScene *sw=[[WorldScene alloc]initWithParent:game.rootNode];
    DRenderer *dr=[[DRenderer alloc]initWithWorld:w scene:game camera:gameCamera parent:game.rootNode worldScene:sw device:device];
    [dr sync:0 viewport:CGSizeMake(Width,Height)];CHECK(sw.renderer&&!dr.stationLoadError);
    SCNScene *reference=[SCNScene scene];reference.background.contents=NSColor.blackColor;
    SCNNode *camera=[SCNNode node];camera.camera=[SCNCamera camera];camera.camera.wantsHDR=NO;
    camera.simdPosition=(simd_float3){-15,1.56f,53.42f};[camera lookAt:SCNVector3Make(-22.74f,1.49f,51.62f)];
    simd_float4x4 project=Perspective(65.f*M_PI/180,Width/(float)Height,.06,160);
    camera.camera.projectionTransform=SCNMatrix4FromMat4(project);[reference.rootNode addChildNode:camera];
    [sw updateForCamera:camera viewport:CGSizeMake(Width,Height) time:1];
    NSMutableArray *rows=[NSMutableArray array];NSMutableDictionary *textures=[NSMutableDictionary dictionary],*samplers=[NSMutableDictionary dictionary];
    MTKTextureLoader *loader=[[MTKTextureLoader alloc]initWithDevice:device];
    NSMutableSet *materials=[NSMutableSet set],*strings=[NSMutableSet set],*omitted=[NSMutableSet set];
    __block NSUInteger encountered=0,triangles=0,allTriangles=0,logicalBuffers=0,vertexPaint=0,neutral=0,lit=0;
    NSUInteger before=device.currentAllocatedSize;
    [sw.renderer.node enumerateChildNodesUsingBlock:^(SCNNode *n,BOOL *stop){
        if(!n.geometry||!Visible(n))return;encountered++;
        for(SCNGeometryElement *element in n.geometry.geometryElements)allTriangles+=element.primitiveCount;
        for(SCNMaterial *m in n.geometry.materials){[materials addObject:m];for(NSString *s in m.shaderModifiers.allValues)[strings addObject:s];}
        FixedMesh *mesh=Mount(n,device,loader,textures,samplers);
        if(!mesh){[omitted addObject:n.geometry.firstMaterial.name?:n.name?:@"unnamed"];return;}
        triangles+=mesh.count/3;logicalBuffers+=mesh.vertices.length+mesh.indices.length;
        if(mesh.draw.channels.x!=UINT32_MAX)vertexPaint++;neutral+=mesh.neutralVertices;lit+=mesh.litVertices;
        [rows addObject:mesh];SCNNode *copy=[SCNNode nodeWithGeometry:n.geometry];copy.simdTransform=n.simdWorldTransform;[reference.rootNode addChildNode:copy];
    }];
    printf("actual Driftline static visible batches=%lu supported=%lu triangles=%lu/%lu vertex-color=%lu bound materials=%lu original unique modifier strings=%lu textures=%lu samplers=%lu buffer bytes=%lu allocated before=%lu after=%lu\n",
        (unsigned long)encountered,(unsigned long)rows.count,(unsigned long)triangles,(unsigned long)allTriangles,(unsigned long)vertexPaint,(unsigned long)materials.count,(unsigned long)strings.count,(unsigned long)textures.count,(unsigned long)samplers.count,(unsigned long)logicalBuffers,(unsigned long)before,(unsigned long)device.currentAllocatedSize);
    printf("omitted semantics: %s\n",[[[omitted allObjects] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@", "].UTF8String);
    printf("actual lightmapped vertices=%lu neutral-texel baked-color vertices=%lu\n",(unsigned long)lit,(unsigned long)neutral);
    CHECK(rows.count>10&&triangles>1000&&vertexPaint>0&&textures.count>=4&&lit>0&&neutral>0);
    SCNRenderer *native=[SCNRenderer rendererWithDevice:device options:nil];native.scene=reference;native.pointOfView=camera;native.autoenablesDefaultLighting=NO;
    simd_float4x4 view=simd_inverse(camera.simdWorldTransform);WorldFixedFrame frame={.viewProjection=simd_mul(project,view),.view=view};
    NSData *a=NativeFrame(device,queue,native),*b=FixedFrame(device,queue,pass,frame,rows);
    Save(a,[out stringByAppendingPathComponent:@"native-scene-kit.png"]);Save(b,[out stringByAppendingPathComponent:@"fixed-world.png"]);
    [a writeToFile:[out stringByAppendingPathComponent:@"native.raw"] atomically:YES];[b writeToFile:[out stringByAppendingPathComponent:@"fixed.raw"] atomically:YES];
    Compare(a,b);CHECK(pass.pipelineCount==1);
    printf("PASS fixed-function world: one explicit opaque/cutout pipeline reused across %lu real static batches and four material-data states. No generated source or per-material pipeline.\n",(unsigned long)rows.count);
    return 0;
#endif
}}
