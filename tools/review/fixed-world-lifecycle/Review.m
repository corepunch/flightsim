#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <SceneKit/SceneKit.h>
#import <QuartzCore/QuartzCore.h>
#import <simd/simd.h>
#import <mach/mach.h>
#import <malloc/malloc.h>
#import "Observe.h"
#include <stddef.h>
#include <string.h>

#define CHECK(x) do {if(!(x)){fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);exit(1);}}while(0)
enum {Edge=320,Columns=8,Tiles=Columns*Columns};
typedef NS_ENUM(unsigned,Path){PathStock,PathLegacy,PathFixed,PathSharedVertex,PathSharedGeometry};
typedef struct {float point[3],uv[2],color[4];} Vertex;
_Static_assert(sizeof(Vertex)==36,"vertex ABI");

@interface ProgramError : NSObject<SCNProgramDelegate> @end
@implementation ProgramError
- (void)program:(SCNProgram *)program handleError:(NSError *)error { NSLog(@"PathFixed native probe: %@",error);abort();}
@end

static void Receipt(const char *point,id<MTLDevice> device,BOOL trace) {
    if(trace){ObserveReceipt(point);return;}
    task_vm_info_data_t vm={0};mach_msg_type_number_t count=TASK_VM_INFO_COUNT;CHECK(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&count)==KERN_SUCCESS);
    malloc_statistics_t stats={0};malloc_zone_statistics(NULL,&stats);
    printf("MEM %s physical=%llu resident=%llu liveHeap=%zu liveBlocks=%u gpuAllocated=%lu\n",point,
           (unsigned long long)vm.phys_footprint,(unsigned long long)vm.resident_size,stats.size_in_use,stats.blocks_in_use,(unsigned long)device.currentAllocatedSize);
}
static CGImageRef SourceImage(void) CF_RETURNS_RETAINED {
    static const uint8_t bytes[]={224,165,83,255,60,146,224,255,60,146,224,255,224,165,83,255};
    CFDataRef data=CFDataCreate(kCFAllocatorDefault,bytes,sizeof bytes);
    CGDataProviderRef provider=CGDataProviderCreateWithCFData(data);CFRelease(data);
    CGColorSpaceRef color=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image=CGImageCreate(2,2,8,32,8,color,kCGBitmapByteOrder32Big|kCGImageAlphaNoneSkipLast,provider,NULL,NO,kCGRenderingIntentDefault);
    CGColorSpaceRelease(color);CGDataProviderRelease(provider);return image;
}
static void Sample(SCNMaterialProperty *p) {
    p.wrapS=p.wrapT=SCNWrapModeClamp;p.minificationFilter=p.magnificationFilter=SCNFilterModeNearest;
    p.mipFilter=SCNFilterModeNone;p.maxAnisotropy=1;
}
static SCNMaterial *Base(id image) {
    SCNMaterial *m=[SCNMaterial material];m.lightingModelName=SCNLightingModelConstant;
    m.diffuse.contents=image;Sample(m.diffuse);m.doubleSided=YES;return m;
}
static simd_float4 Tint(unsigned i){
    // Exact binary fractional values; source modifier, vertex paint and
    // typed material data all receive identical linear factors.
    return (simd_float4){.25f+(i%8)*.09375f,.25f+(i/8)*.09375f,.75f,1};
}
static SCNGeometry *Quad(simd_float4 color) {
    float h=.115f;
    Vertex rows[]={{{-h,-h,0},{0,0},{0}},{{h,-h,0},{1,0},{0}},{{h,h,0},{1,1},{0}},{{-h,h,0},{0,1},{0}}};
    for(unsigned i=0;i<4;i++)memcpy(rows[i].color,&color,sizeof color);
    uint16_t ids[]={0,1,2,0,2,3};
    NSData *v=[NSData dataWithBytes:rows length:sizeof rows],*indices=[NSData dataWithBytes:ids length:sizeof ids];
#define CH(s,n,m) [SCNGeometrySource geometrySourceWithData:v semantic:s vectorCount:4 floatComponents:YES componentsPerVector:n bytesPerComponent:4 dataOffset:offsetof(Vertex,m) dataStride:sizeof(Vertex)]
    NSArray *sources=@[CH(SCNGeometrySourceSemanticVertex,3,point),CH(SCNGeometrySourceSemanticTexcoord,2,uv),CH(SCNGeometrySourceSemanticColor,4,color)];
#undef CH
    SCNGeometryElement *e=[SCNGeometryElement geometryElementWithData:indices primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:2 bytesPerIndex:2];
    return [SCNGeometry geometryWithSources:sources elements:@[e]];
}
static id<MTLTexture> Target(id<MTLDevice> device,MTLPixelFormat format,BOOL shared){
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:Edge height:Edge mipmapped:NO];
    d.storageMode=shared?MTLStorageModeShared:MTLStorageModePrivate;d.usage=MTLTextureUsageRenderTarget;return [device newTextureWithDescriptor:d];
}
static NSData *Frame(SCNRenderer *renderer,id<MTLCommandQueue> queue,id<MTLTexture> tex,id<MTLTexture> depth,BOOL copyPixels,double *wall,double *gpu) {
    double start=CACurrentMediaTime();id<MTLCommandBuffer> c=[queue commandBuffer];
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=tex;pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,1);pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    pass.depthAttachment.texture=depth;pass.depthAttachment.loadAction=MTLLoadActionClear;pass.depthAttachment.clearDepth=1;pass.depthAttachment.storeAction=MTLStoreActionDontCare;
    [SCNTransaction flush];[renderer renderAtTime:1 viewport:CGRectMake(0,0,Edge,Edge) commandBuffer:c passDescriptor:pass];[c commit];[c waitUntilCompleted];
    if(c.error)NSLog(@"render %@",c.error);CHECK(c.status==MTLCommandBufferStatusCompleted);*wall=(CACurrentMediaTime()-start)*1000;*gpu=(c.GPUEndTime-c.GPUStartTime)*1000;
    if(!copyPixels)return nil;
    NSMutableData *out=[NSMutableData dataWithLength:Edge*Edge*8];
    [tex getBytes:out.mutableBytes bytesPerRow:Edge*8 fromRegion:MTLRegionMake2D(0,0,Edge,Edge) mipmapLevel:0];return out;
}
static void Drain(void){
    [SCNTransaction flush];
    // Complete actual renderer/transaction/runloop retirement, not a forced
    // cache flush. All command buffers have already completed.
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
}
int main(int argc,char **argv){@autoreleasepool{
    CHECK(argc==4||argc==5);BOOL trace=argc==5&&!strcmp(argv[4],"trace");
    [NSApplication sharedApplication];id<MTLDevice> device=MTLCreateSystemDefaultDevice();CHECK(device);
    if(!strcmp(argv[1],"selftest")){ObserveSelfTest(device);return 0;}
    NSString *label=@(argv[1]),*shader=@(argv[2]),*out=@(argv[3]);
    CHECK(([@[@"stock",@"legacy",@"fixed",@"shared-vertex",@"shared-geometry"] containsObject:label]));
    Path path=[label isEqual:@"stock"]?PathStock:[label isEqual:@"legacy"]?PathLegacy:
        [label isEqual:@"shared-vertex"]?PathSharedVertex:[label isEqual:@"shared-geometry"]?PathSharedGeometry:PathFixed;
    printf("RUN %s trace=%d device=%s\n",label.UTF8String,trace,device.name.UTF8String);
    if(trace)ObserveDeviceCreations(device);
    id<MTLCommandQueue> queue=[device newCommandQueue];CHECK(queue);
    id<MTLTexture> tex=Target(device,MTLPixelFormatRGBA16Float,YES),depth=Target(device,MTLPixelFormatDepth32Float,NO);CHECK(tex&&depth);
    Receipt("empty",device,trace);
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];CHECK(renderer);renderer.autoenablesDefaultLighting=NO;
    @autoreleasepool{
        SCNScene *scene=[SCNScene scene];scene.background.contents=NSColor.blackColor;
        SCNNode *cam=[SCNNode node];cam.camera=[SCNCamera camera];cam.camera.usesOrthographicProjection=YES;cam.camera.orthographicScale=1.1;cam.camera.zNear=.1;cam.camera.zFar=10;cam.camera.wantsHDR=NO;
        cam.position=SCNVector3Make(0,0,4);[scene.rootNode addChildNode:cam];
        id image=CFBridgingRelease(SourceImage());CHECK(image);
        SCNProgram *program=nil;__attribute__((objc_precise_lifetime)) ProgramError *delegate=nil;
        if(path==PathFixed||path==PathSharedVertex||path==PathSharedGeometry){
            CHECK([shader.pathExtension isEqual:@"metallib"]);
            NSError *err=nil;id<MTLLibrary> lib=[device newLibraryWithURL:[NSURL fileURLWithPath:shader] error:&err];if(!lib)NSLog(@"%@",err);CHECK(lib&&lib.functionNames.count==2);
            program=[SCNProgram new];program.library=lib;program.vertexFunctionName=@"fixedProbeVertex";program.fragmentFunctionName=@"fixedProbeFragment";
            program.opaque=YES;delegate=[ProgramError new];program.delegate=delegate;
        }
        // This factor test holds one native material identity for all 64
        // tiles, unlike the already verified 64-material fixed comparison.
        // Test an ordinary baked vertex value and the documented geometry-
        // owned typed buffer/texture binding with the exact same program.
        SCNMaterial *stock=(path==PathStock||path==PathSharedVertex||path==PathSharedGeometry)?Base(image):nil;
        if(path==PathSharedVertex){
            stock.program=program;
            [stock setValue:stock.diffuse forKey:@"probeTexture"];
            simd_float4 white={1,1,1,1};
            [stock setValue:[NSData dataWithBytes:&white length:sizeof white] forKey:@"probeMaterial"];
        }
        for(unsigned i=0;i<Tiles;i++)@autoreleasepool{
            simd_float4 tint=Tint(i);
            SCNGeometry *g=Quad((path==PathStock||path==PathSharedVertex)?tint:(simd_float4){1,1,1,1});
            SCNMaterial *m=stock?:Base(image);
            if(path==PathLegacy){
                // Diagnostic emulation of existing avoidable per-value
                // source assembly, not proposed application code.
                m.shaderModifiers=@{SCNShaderModifierEntryPointSurface:[NSString stringWithFormat:
                    @"#pragma body\n_surface.diffuse.rgb *= float3(%.6f,%.6f,%.6f);",tint.x,tint.y,tint.z]};
            }else if(path==PathFixed){
                m.program=program;
                [m setValue:m.diffuse forKey:@"probeTexture"];
                [m setValue:[NSData dataWithBytes:&tint length:sizeof tint] forKey:@"probeMaterial"];
            }else if(path==PathSharedGeometry){
                g.program=program;
                [g setValue:stock.diffuse forKey:@"probeTexture"];
                [g setValue:[NSData dataWithBytes:&tint length:sizeof tint] forKey:@"probeMaterial"];
            }
            g.firstMaterial=m;SCNNode *node=[SCNNode nodeWithGeometry:g];
            node.position=SCNVector3Make(((float)(i%Columns)-3.5f)*.25f,((float)(i/Columns)-3.5f)*.25f,0);[scene.rootNode addChildNode:node];
        }
        renderer.scene=scene;renderer.pointOfView=cam;Receipt("scene",device,trace);
        double totalWall=0,totalGPU=0;
        for(unsigned i=0;i<8;i++)@autoreleasepool{
            double wall,gpu;NSData *image=Frame(renderer,queue,tex,depth,i==7&&!trace,&wall,&gpu);
            if(!i){if(!trace)printf("TIME first wallMs=%.3f gpuMs=%.3f\n",wall,gpu);Receipt("first",device,trace);}
            else{totalWall+=wall;totalGPU+=gpu;}
            if(image)CHECK([image writeToFile:[out stringByAppendingPathComponent:[label stringByAppendingString:@".raw"]] atomically:YES]);
        }
        if(!trace)printf("TIME steady wallMs=%.3f gpuMs=%.3f\n",totalWall/7,totalGPU/7);
        Receipt("steady",device,trace);
        renderer.pointOfView=nil;renderer.scene=nil;
        [SCNTransaction flush];
    }
    Drain();Receipt("scene-released",device,trace);
    renderer=nil;Drain();Receipt("renderer-released",device,trace);
    return 0;
}}
