#import <Cocoa/Cocoa.h>
#import <SceneKit/SceneKit.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <ImageIO/ImageIO.h>
#import <sys/stat.h>
#import <mach/mach.h>
#import <malloc/malloc.h>
#include <stddef.h>
#include <string.h>
#import "LCBuilding.h"
#import "Observe.h"
#import "TreeLighting.inc"
// Compile the original current production image decode and tiling functions.
#import "CityTexture.inc"
#ifdef SHADER_HEAP_CENSUS
uint64_t ShaderHeapCensus(const char *phase);
void ShaderHeapCensusSelfTest(void);
#endif

#define CHECK(x) do { if (!(x)) {fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x); exit(1);} } while(0)
enum {Width=512,Height=512,Cols=5,Rows=6};
typedef struct {float point[3],normal[3],uv[2],color[4];} Vertex;
_Static_assert(sizeof(Vertex)==48,"vertex ABI");
static void Receipt(const char *point,id<MTLDevice> device,BOOL trace) {
#ifdef SHADER_HEAP_CENSUS
    ShaderHeapCensus(point);return;
#endif
    if(trace){ObserveReceipt(point);return;}
    task_vm_info_data_t vm={0};mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    CHECK(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&count)==KERN_SUCCESS);
    malloc_statistics_t stats={0};malloc_zone_statistics(NULL,&stats);
    printf("MEM %s physical=%llu resident=%llu liveHeap=%zu liveBlocks=%u gpuAllocated=%lu\n",point,
      (unsigned long long)vm.phys_footprint,(unsigned long long)vm.resident_size,stats.size_in_use,stats.blocks_in_use,(unsigned long)device.currentAllocatedSize);
}
static id<MTLTexture> Target(id<MTLDevice> device,MTLPixelFormat format,BOOL shared) {
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:Width height:Height mipmapped:NO];
    d.storageMode=shared?MTLStorageModeShared:MTLStorageModePrivate;d.usage=MTLTextureUsageRenderTarget;return [device newTextureWithDescriptor:d];
}
static NSData *Frame(SCNRenderer *renderer,id<MTLCommandQueue> queue,id<MTLTexture> color,id<MTLTexture> depth,BOOL copyPixels,double *elapsed) {
    double start=CACurrentMediaTime();id<MTLCommandBuffer> cb=[queue commandBuffer];
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=color;pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,1);pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    pass.depthAttachment.texture=depth;pass.depthAttachment.loadAction=MTLLoadActionClear;pass.depthAttachment.clearDepth=1;pass.depthAttachment.storeAction=MTLStoreActionDontCare;
    [SCNTransaction flush];[renderer renderAtTime:1 viewport:CGRectMake(0,0,Width,Height) commandBuffer:cb passDescriptor:pass];[cb commit];[cb waitUntilCompleted];
    if(cb.error) NSLog(@"render %@",cb.error);CHECK(cb.status==MTLCommandBufferStatusCompleted);*elapsed=(CACurrentMediaTime()-start)*1000;
    if(!copyPixels) return nil;
    NSMutableData *out=[NSMutableData dataWithLength:Width*Height*8];
    [color getBytes:out.mutableBytes bytesPerRow:Width*8 fromRegion:MTLRegionMake2D(0,0,Width,Height) mipmapLevel:0];return out;
}
static SCNMaterial *CitySheet(NSString *path) {
    SCNMaterial *m=[SCNMaterial material];
    m.lightingModelName=SCNLightingModelLambert;m.locksAmbientWithDiffuse=YES;
    m.diffuse.contents=CFBridgingRelease(LCCityImageAtURL([NSURL fileURLWithPath:path],256));CHECK(m.diffuse.contents);
    CGImageRef raster=(__bridge CGImageRef)m.diffuse.contents;
    printf("ASSET %s %zux%zu\n",path.lastPathComponent.UTF8String,CGImageGetWidth(raster),CGImageGetHeight(raster));
    LCSurfaceTile(m,(simd_float2){1,1});m.diffuse.mipFilter=SCNFilterModeLinear;m.diffuse.maxAnisotropy=8;
    return m;
}
static SCNGeometry *Quad(unsigned col) {
    // Independent face and visibility gradients; both ambient-only and direct
    // light must exercise all three grain recipes, not just a default white tile.
    const float paints[Cols][3]={{.9,.35,.15},{.25,.84,.42},{.55,.65,.95},{.8,.8,.8},{.3,.24,.15}};
    const float sky[Cols]={.1f,.3f,.6f,.85f,1.f};
    const float w=.17f,h=.14f,uv=.4f+col*.25f;
    Vertex vertices[]={{{-w,-h,0},{0,0,1},{uv,0},{0}},{{w,-h,0},{0,0,1},{uv+2.6f,0},{0}},{{w,h,0},{0,0,1},{uv+2.6f,1.8f},{0}},{{-w,h,0},{0,0,1},{uv,1.8f},{0}}};
    for (unsigned i=0;i<4;i++){memcpy(vertices[i].color,paints[col],sizeof paints[col]);vertices[i].color[3]=i<2?sky[col]:1.f;}
    uint16_t ids[]={0,1,2,0,2,3};NSData *data=[NSData dataWithBytes:vertices length:sizeof vertices];
#define CH(s,n,m) [SCNGeometrySource geometrySourceWithData:data semantic:s vectorCount:4 floatComponents:YES componentsPerVector:n bytesPerComponent:4 dataOffset:offsetof(Vertex,m) dataStride:sizeof(Vertex)]
    NSArray *sources=@[CH(SCNGeometrySourceSemanticVertex,3,point),CH(SCNGeometrySourceSemanticNormal,3,normal),CH(SCNGeometrySourceSemanticTexcoord,2,uv),CH(SCNGeometrySourceSemanticColor,4,color)];
#undef CH
    SCNGeometryElement *e=[SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:ids length:sizeof ids] primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:2 bytesPerIndex:2];
    return [SCNGeometry geometryWithSources:sources elements:@[e]];
}
static NSArray<SCNMaterial *> *CanopyCopies(NSArray<SCNMaterial *> *base,id<MTLDevice> device) {
    // Exactly the production LCBuildingLightPalette copy-and-extension path;
    // fixture volume varies rather than replicating the full 2-km city survey.
    MTLTextureDescriptor *d=[MTLTextureDescriptor new];d.textureType=MTLTextureType3D;d.pixelFormat=MTLPixelFormatR8Unorm;d.width=d.height=8;d.depth=16;d.storageMode=MTLStorageModeShared;d.usage=MTLTextureUsageShaderRead;
    id<MTLTexture> tex=[device newTextureWithDescriptor:d];CHECK(tex);uint8_t v[8*8*16];
    for(unsigned z=0;z<16;z++)for(unsigned y=0;y<8;y++)for(unsigned x=0;x<8;x++)v[z*64+y*8+x]=20+x*27;
    [tex replaceRegion:MTLRegionMake3D(0,0,0,8,8,16) mipmapLevel:0 slice:0 withBytes:v bytesPerRow:8 bytesPerImage:64];
    SCNMaterialProperty *volume=[SCNMaterialProperty materialPropertyWithContents:tex];
    NSValue *bounds=[NSValue valueWithSCNVector4:SCNVector4Make(-1,-1,2,2)];
    NSMutableArray *out=[NSMutableArray array];
    for(SCNMaterial *source in base){SCNMaterial *m=[source copy];
        NSMutableDictionary *mods=[m.shaderModifiers mutableCopy];
        mods[SCNShaderModifierEntryPointSurface]=LCShaderExtension(mods[SCNShaderModifierEntryPointSurface],@"#pragma arguments",@"texture3d<float> treeShade;\nfloat4 treeShadeBounds;",TreeLighting);
        m.shaderModifiers=mods;[m setValue:volume forKey:@"treeShade"];[m setValue:bounds forKey:@"treeShadeBounds"];
        [out addObject:m];
    }
    return out;
}
static void CheckMaterials(NSArray<SCNMaterial *> *palette,BOOL uniform) {
    CHECK(palette.count==6);float expect[3][2]={{.94f,.65f},{.12f,1.58f},{.42f,6.f}};
    NSMutableSet *texts=[NSMutableSet set];
    for(unsigned i=0;i<6;i++){
        SCNMaterial *m=palette[i];NSString *s=m.shaderModifiers[SCNShaderModifierEntryPointSurface];CHECK(s);
        [texts addObject:s];CHECK([m.lightingModelName isEqual:SCNLightingModelLambert]);
        CHECK(!m.locksAmbientWithDiffuse&&m.diffuse.contents&&m.multiply.contents);
        CHECK([s containsString:@"_surface.diffuse.rgb *= in.lcPaint"]&&[s containsString:@"in.lcSkyVisibility"]);
        if(uniform){ // Actual copied values are mandatory, not a default KVC fallback.
            NSNumber *b=[m valueForKey:@"lcGrainBase"],*c=[m valueForKey:@"lcGrainContrast"];
            CHECK(b&&c);CHECK(b.floatValue==expect[i%3][0]&&c.floatValue==expect[i%3][1]);
        }
        CHECK((i>=3)==[s containsString:@"crown = treeShade.sample"]);
    }
    CHECK(texts.count==(uniform?2:6));
    printf("APP_MODIFIERS 6 identities %lu distinct assembled surface texts, source and copied canopy variants\n",(unsigned long)texts.count);
}
static SCNNode *Light(SCNScene *s,SCNLightType type,CGFloat intensity) {
    SCNNode *n=[SCNNode node];n.light=[SCNLight light];n.light.type=type;n.light.intensity=intensity;n.light.color=NSColor.whiteColor;
    [s.rootNode addChildNode:n];return n;
}
static void Drain(void){[SCNTransaction flush];[[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];}
int main(int argc,char **argv){@autoreleasepool{
    CHECK(argc==4||argc==5);BOOL trace=argc==5&&!strcmp(argv[4],"trace");
    [NSApplication sharedApplication];id<MTLDevice> device=MTLCreateSystemDefaultDevice();CHECK(device);
    if(!strcmp(argv[1],"selftest")){ObserveSelfTest(device);return 0;}
#ifdef SHADER_HEAP_CENSUS
    if(!strcmp(argv[1],"census-selftest")){ShaderHeapCensusSelfTest();return 0;}
    CHECK(argc==5&&!strcmp(argv[4],"census"));
    BOOL census=YES;
#else
    BOOL census=NO;
#endif
    NSString *label=@(argv[1]),*assets=@(argv[2]),*output=@(argv[3]);BOOL uniform=[label hasPrefix:@"uniform"];
    printf("RUN %s trace=%d device=%s\n",label.UTF8String,trace,device.name.UTF8String);if(trace)ObserveDeviceCreations(device);
    id<MTLCommandQueue> queue=[device newCommandQueue];CHECK(queue);
    id<MTLTexture> color=Target(device,MTLPixelFormatRGBA16Float,YES),depth=Target(device,MTLPixelFormatDepth32Float,NO);CHECK(color&&depth);
    Receipt("empty",device,trace);
    SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];CHECK(r);r.autoenablesDefaultLighting=NO;
    @autoreleasepool{
        SCNScene *scene=[SCNScene scene];scene.background.contents=NSColor.blackColor;
        SCNNode *cam=[SCNNode node];cam.camera=[SCNCamera camera];cam.camera.usesOrthographicProjection=YES;cam.camera.orthographicScale=1.1;cam.camera.zNear=.1;cam.camera.zFar=10;cam.camera.wantsHDR=NO;
        cam.position=SCNVector3Make(0,0,4);[scene.rootNode addChildNode:cam];
        SCNNode *ambient=Light(scene,SCNLightTypeAmbient,500),*directional=Light(scene,SCNLightTypeDirectional,600);directional.eulerAngles=SCNVector3Make(-.25,.28,0);
        SCNMaterial *steel=CitySheet([assets stringByAppendingPathComponent:@"metal_plate_02.jpg"]),*ribbed=CitySheet([assets stringByAppendingPathComponent:@"canopy_metal.jpg"]);
        NSArray *direct=[LCPalette marqueeFinishesWithSteel:steel ribbed:ribbed];
        NSArray *palette=[direct arrayByAddingObjectsFromArray:CanopyCopies(direct,device)];CheckMaterials(palette,uniform);
        for(unsigned row=0;row<Rows;row++)for(unsigned col=0;col<Cols;col++){
            SCNGeometry *g=Quad(col);g.firstMaterial=palette[row];SCNNode *n=[SCNNode nodeWithGeometry:g];
            // Top three rows ordinary; lower three actual copied canopy recipe.
            n.position=SCNVector3Make(((float)col-2.f)*.4f,(2.5f-(float)row)*.333f,0);[scene.rootNode addChildNode:n];
        }
        r.scene=scene;r.pointOfView=cam;Receipt("scene",device,trace);
        for(unsigned light=0;light<3;light++){
            [SCNTransaction begin];[SCNTransaction setAnimationDuration:0];
            ambient.light.intensity=light==0?500:light==1?160:450;directional.light.intensity=light==0?600:light==1?0:250;
            [SCNTransaction commit];
            for(unsigned frame=0;frame<4;frame++)@autoreleasepool{
                double elapsed;NSData *image=Frame(r,queue,color,depth,frame==3&&!trace&&!census,&elapsed);
                if(frame==0){printf("TIME light=%u firstMs=%.4f\n",light,elapsed);Receipt(light==0?"first-day":light==1?"first-night":"first-dusk",device,trace);}
                if(image){
                    NSString *path=[output stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%u.raw",label,light]];
                    CHECK([image writeToFile:path atomically:YES]);
                }
            }
        }
        Receipt("steady",device,trace);r.pointOfView=nil;r.scene=nil;
    }
    Drain();Receipt("scene-released",device,trace);r=nil;Drain();Receipt("renderer-released",device,trace);return 0;
}}
