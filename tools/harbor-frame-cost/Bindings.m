#import "plugins/mesh/Mesh.h"
// QA only. Use the same physical, heap and Metal counters as FirstFrameMemory.

#import <AppKit/AppKit.h>
#include <string.h>
#import <Metal/Metal.h>
#import <SceneKit/SceneKit.h>
#import <mach/mach.h>
#import <malloc/malloc.h>
#include <stdio.h>
#include <stdlib.h>
#define Check(e) do { \
    if (!(e)) { \
        fprintf(stderr, "failed at %d: %s\n", __LINE__, #e); \
        abort(); \
    } \
} while (0)
// QA only. Public Metal device calls in this process. No content or addresses emitted.
#import <objc/runtime.h>
#import <Metal/Metal.h>
static NSUInteger sources, requests;
static NSMutableSet<NSNumber *> *texts;
static NSHashTable *bufs,*texs;
static void Observed(NSString *source) {
    @synchronized(texts){
        if(!source){requests++;return;}
        sources++;
        uint64_t k=14695981039346656037ull;
        for(const unsigned char *p=(const unsigned char *)source.UTF8String;*p;p++)k=(k^*p)*1099511628211ull;
        [texts addObject:@(k)];
    }
}
static void Track(id resource,NSHashTable *set) {
    if(resource) @synchronized(texts){[set addObject:resource];}
}
#define MH(name,...) typedef id (*name##Fn)(id,SEL,__VA_ARGS__) NS_RETURNS_RETAINED; static name##Fn orig##name; static id NS_RETURNS_RETAINED mk##name(id obj,SEL cmd,__VA_ARGS__)
MH(Library, NSString *s,id o,NSError *__autoreleasing *e){Observed(s);return origLibrary(obj,cmd,s,o,e);}
MH(Pipeline, id d,NSError *__autoreleasing *e){Observed(nil);return origPipeline(obj,cmd,d,e);}
MH(PipelineEx,id d,NSUInteger o,id __autoreleasing *r,NSError *__autoreleasing *e){Observed(nil);return origPipelineEx(obj,cmd,d,o,r,e);}
MH(Buffer,NSUInteger n,NSUInteger o){id b=origBuffer(obj,cmd,n,o);Track(b,bufs);return b;}
MH(Bytes,const void *p,NSUInteger n,NSUInteger o){id b=origBytes(obj,cmd,p,n,o);Track(b,bufs);return b;}
MH(NoCopy,void *p,NSUInteger n,NSUInteger o,id releaseBlock){id b=origNoCopy(obj,cmd,p,n,o,releaseBlock);Track(b,bufs);return b;}
MH(Texture,id d){id t=origTexture(obj,cmd,d);Track(t,texs);return t;}
static void (*origAsyncLib)(id,SEL,NSString *,id,id);
static void mkAsyncLib(id obj,SEL cmd,NSString *s,id o,id h){Observed(s);origAsyncLib(obj,cmd,s,o,h);}
static void (*origAsyncPipe)(id,SEL,id,id);
static void mkAsyncPipe(id obj,SEL cmd,id d,id h){Observed(nil);origAsyncPipe(obj,cmd,d,h);}
static void (*origAsyncEx)(id,SEL,id,NSUInteger,id);
static void mkAsyncEx(id obj,SEL cmd,id d,NSUInteger o,id h){Observed(nil);origAsyncEx(obj,cmd,d,o,h);}
#undef MH
static void InstallCounts(id<MTLDevice> dev) {
    if(texts)return;
    texts=[NSMutableSet new];
    bufs=[NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory|NSPointerFunctionsObjectPointerPersonality];
    texs=[NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory|NSPointerFunctionsObjectPointerPersonality];
    Class cls=object_getClass(dev);
    int seen=0;
#define INSTALL(name,method) do { Method m=class_getInstanceMethod(cls,@selector(method)); if(m){orig##name=(__typeof__(orig##name))method_setImplementation(m,(IMP)mk##name);seen++;} } while(0)
    INSTALL(Library,newLibraryWithSource:options:error:);
    INSTALL(AsyncLib,newLibraryWithSource:options:completionHandler:);
    INSTALL(Pipeline,newRenderPipelineStateWithDescriptor:error:);
    INSTALL(PipelineEx,newRenderPipelineStateWithDescriptor:options:reflection:error:);
    INSTALL(AsyncPipe,newRenderPipelineStateWithDescriptor:completionHandler:);
    INSTALL(AsyncEx,newRenderPipelineStateWithDescriptor:options:completionHandler:);
    INSTALL(Buffer,newBufferWithLength:options:);
    INSTALL(Bytes,newBufferWithBytes:length:options:);
    INSTALL(NoCopy,newBufferWithBytesNoCopy:length:options:deallocator:);
    INSTALL(Texture,newTextureWithDescriptor:);
#undef INSTALL
    printf("METHODS %d\n",seen);
}
static void Counts(const char *tag) { if(!texts)return; @autoreleasepool {
    @synchronized(texts) {
        uint64_t b=0,t=0,logical=0,small=0,tiny=0,smallCount=0,texBig=0;
        NSUInteger nb=0,nt=0;
        for(id<MTLBuffer> buf in bufs.allObjects){
            nb++;b+=buf.allocatedSize;logical+=buf.length;
            if(buf.length<=4096){small+=buf.allocatedSize;smallCount++;tiny+=buf.length;}
        }
        for(id<MTLTexture> tex in texs.allObjects){nt++;t+=tex.allocatedSize;if(tex.width>=512||tex.height>=512)texBig+=tex.allocatedSize;}
        printf("COUNTS %s %lu %lu %lu %lu %llu %llu %llu %llu %llu %lu %llu %llu\n",tag,(unsigned long)sources,(unsigned long)texts.count,(unsigned long)requests,(unsigned long)nb,b,logical,smallCount,small,tiny,(unsigned long)nt,t,texBig);
        fflush(stdout);
    }
}}

static id<MTLDevice> device;
static id<MTLCommandQueue> queue;
static MTLRenderPassDescriptor *pass;
static SCNRenderer *renderer;
static SCNScene *scene;
static int width, height;
static const char *run;
static void measure(const char *label) {
    task_vm_info_data_t vm={0};
    mach_msg_type_number_t n=TASK_VM_INFO_COUNT;
    Check(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)==KERN_SUCCESS);
    malloc_statistics_t stats={0};
    malloc_zone_statistics(NULL,&stats);
    printf("RAMP %s %dx%d %s %llu %zu %u %zu %llu %llu\n",run,width,height,label,
           (unsigned long long)vm.phys_footprint,(size_t)stats.size_in_use,stats.blocks_in_use,
           (size_t)stats.size_allocated,(unsigned long long)device.currentAllocatedSize,(unsigned long long)vm.resident_size);
}
static id<MTLTexture> target(MTLPixelFormat format) {
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:width height:height mipmapped:NO];
    d.usage = MTLTextureUsageRenderTarget;
    d.storageMode = MTLStorageModePrivate;
    return [device newTextureWithDescriptor:d];
}
static void verify(const char *name,int frame) {
    @autoreleasepool {
        NSUInteger stride=width*4;
        id<MTLBuffer> data=[device newBufferWithLength:stride*height options:MTLResourceStorageModeShared];
        id<MTLCommandBuffer> commands=[queue commandBuffer];
        id<MTLBlitCommandEncoder> blit=[commands blitCommandEncoder];
        [blit copyFromTexture:pass.colorAttachments[0].texture sourceSlice:0 sourceLevel:0
            sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(width,height,1)
            toBuffer:data destinationOffset:0 destinationBytesPerRow:stride destinationBytesPerImage:stride*height];
        [blit endEncoding];
        [commands commit];
        [commands waitUntilCompleted];
        Check(data && commands.status==MTLCommandBufferStatusCompleted);
        const uint32_t *pixels=data.contents;
        unsigned lit=0,hash=0;
        for(int i=0;i<width*height;i++) {
            uint32_t rgb=pixels[i]&0xffffff;
            lit += rgb != 0;
            hash = hash * 31 + rgb;
        }
        printf("VISIBLE %s %s %d %u %08x\n",run,name,frame,lit,hash);
    }
}
static void draw(const char *name) {
    static double now=0;
    [SCNTransaction flush];
    char phase[128];
    snprintf(phase, sizeof phase, "%s.before", name);
    measure(phase);
    for(int i=1;i<=12;++i){
        @autoreleasepool {
            id<MTLCommandBuffer> commands=[queue commandBuffer];
            Check(commands);
            if(renderer) [renderer renderAtTime:(now+=1./60) viewport:CGRectMake(0,0,width,height) commandBuffer:commands passDescriptor:pass];
            else {
                id<MTLRenderCommandEncoder> encoder=[commands renderCommandEncoderWithDescriptor:pass];
                Check(encoder);
                [encoder endEncoding];
            }
            [commands commit];
            [commands waitUntilCompleted];
            Check(commands.status==MTLCommandBufferStatusCompleted);
        }
        if (i == 1 || i == 12) {
            snprintf(phase, sizeof phase, "%s.%d", name, i);
            measure(phase);
            if (getenv("RAMP_VERIFY")) verify(name, i);
        }
    }
}
static void setupTargets(void) {
    pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = target(MTLPixelFormatBGRA8Unorm);
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    pass.depthAttachment.texture = target(MTLPixelFormatDepth32Float);
    pass.depthAttachment.loadAction = MTLLoadActionClear;
    pass.depthAttachment.storeAction = MTLStoreActionDontCare;
    Check(pass.colorAttachments[0].texture && pass.depthAttachment.texture);
}


// Six quads with a distinct normal and 0..1 UVs on each. Translate with SCNNode.
typedef struct { float xyz[3], n[3], uv[2]; } V;
_Static_assert(sizeof(V)==32,"Box vertex layout");
static SCNGeometry *box(SCNMaterial *material) {
    V v[24]={0};
    uint16_t t[36];
    for (int f=0; f<6; ++f) {
        int axis=f/2, u=(axis+1)%3, w=(axis+2)%3;
        float sign=(f%2)?-1:1;
        for (int j=0;j<4;++j) {
            V *q=&v[f*4+j];
            q->uv[0]=j==1||j==2;
            q->uv[1]=j>=2;
            q->xyz[axis]=sign*.5f;
            q->xyz[u]=(q->uv[0]-.5f)*sign;
            q->xyz[w]=q->uv[1]-.5f;
            q->n[axis]=sign;
        }
        const int tri[]={0,1,2,0,2,3};
        for(int j=0;j<6;++j)t[f*6+j]=f*4+tri[j];
    }
    if(!strcmp(run,"planar")||!strcmp(run,"interleave")||!strcmp(run,"split")||!strcmp(run,"splitcopy")||!strcmp(run,"splitsources")){
        SCNVector3 xyz[24],normals[24];
        CGPoint uv[24];
        for(int i=0;i<24;i++){
            xyz[i]=SCNVector3Make(v[i].xyz[0],v[i].xyz[1],v[i].xyz[2]);
            normals[i]=SCNVector3Make(v[i].n[0],v[i].n[1],v[i].n[2]);
            uv[i]=CGPointMake(v[i].uv[0],v[i].uv[1]);
        }
        NSData *bytes=[NSData dataWithBytes:t length:sizeof(t)];
        SCNGeometryElement *e=[SCNGeometryElement geometryElementWithData:bytes primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:12 bytesPerIndex:2];
        SCNGeometry *g=[SCNGeometry geometryWithSources:@[[SCNGeometrySource geometrySourceWithVertices:xyz count:24],
            [SCNGeometrySource geometrySourceWithNormals:normals count:24],
            [SCNGeometrySource geometrySourceWithTextureCoordinates:uv count:24]] elements:@[e]];
        static BOOL checked;
        NSArray<SCNGeometrySource *> *set=g.geometrySources;
        if(!checked)for(SCNGeometrySource *s in set)printf("LAYOUT %s %ld %ld %ld\n",s.semantic.UTF8String,(long)s.bytesPerComponent,(long)s.dataStride,(long)s.dataOffset);
        if(!strcmp(run,"interleave")){
            NSArray *packed=MeshInterleaveFloatSources(set);Check(packed!=set);
            g=[SCNGeometry geometryWithSources:packed elements:@[e]];
        }
        checked=YES;
        g.materials=@[material];return g;
    }
    NSData *src=[NSData dataWithBytes:v length:sizeof(v)];
    SCNGeometrySource *(^source)(SCNGeometrySourceSemantic,NSInteger,NSInteger)=
    ^(SCNGeometrySourceSemantic semantic,NSInteger components,NSInteger off) {
        return [SCNGeometrySource geometrySourceWithData:src semantic:semantic vectorCount:24
            floatComponents:YES componentsPerVector:components bytesPerComponent:4 dataOffset:off dataStride:sizeof(V)];
    };
    SCNGeometryElement *e=[SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:t length:sizeof(t)]
        primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:12 bytesPerIndex:2];
    SCNGeometry *g=[SCNGeometry geometryWithSources:@[source(SCNGeometrySourceSemanticVertex,3,0),
        source(SCNGeometrySourceSemanticNormal,3,12),source(SCNGeometrySourceSemanticTexcoord,2,24)] elements:@[e]];
    g.materials=@[material];
    return g;
}

static id<MTLTexture> tex(int i) {
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:32 height:32 mipmapped:NO];
    d.usage=MTLTextureUsageShaderRead;d.storageMode=MTLStorageModeShared;
    id<MTLTexture> t=[device newTextureWithDescriptor:d];
    uint32_t pixels[1024];
    for(int j=0;j<1024;j++)pixels[j]=0xffcc8040u+(i*3);
    [t replaceRegion:MTLRegionMake2D(0,0,32,32) mipmapLevel:0 withBytes:pixels bytesPerRow:128];
    return t;
}
static SCNMaterial *surface(int i,id<MTLTexture> t){
    SCNMaterial *m=SCNMaterial.material;
    m.lightingModelName=SCNLightingModelConstant;
    m.diffuse.contents=t;
    if(!strcmp(run,"uniform")||!strcmp(run,"literal")||!strcmp(run,"samecode")){
        if(!strcmp(run,"literal")){
            m.shaderModifiers=@{SCNShaderModifierEntryPointSurface:[NSString stringWithFormat:@"#pragma body\n_surface.diffuse.rgb *= %d.0 / 128.0;\n",i+64]};
        }else{
            m.shaderModifiers=@{SCNShaderModifierEntryPointSurface:@"#pragma arguments\nfloat tintAmount;\n#pragma body\n_surface.diffuse.rgb *= tintAmount;\n"};
            [m setValue:@((!strcmp(run,"uniform")?i+64:64)/128.f) forKey:@"tintAmount"];
        }
    }
    if(!strcmp(run,"emission") && i)m.emission.contents=t;
    return m;
}
int main(int argc,char **argv){@autoreleasepool{
    Check(argc==2);run=argv[1];width=512;height=512;
    device=MTLCreateSystemDefaultDevice();Check(device);
    InstallCounts(device);
    queue=[device newCommandQueue];setupTargets();
    renderer=[SCNRenderer rendererWithDevice:device options:nil];
    scene=renderer.scene=[SCNScene scene];scene.background.contents=NSColor.blackColor;
    SCNNode *eye=[SCNNode node];eye.camera=SCNCamera.camera;
    eye.camera.usesOrthographicProjection=YES;eye.camera.orthographicScale=9;
    eye.position=SCNVector3Make(0,0,50);
    [scene.rootNode addChildNode:eye];renderer.pointOfView=eye;
    id<MTLTexture> first=tex(0);
    SCNMaterial *one=surface(0,first);
    printf("CASE %s\n",run);
    SCNGeometry *prototype=nil;
    for(int i=0;i<64;i++) @autoreleasepool {
        id<MTLTexture> t=(!i||!strcmp(run,"shared")||!strcmp(run,"same"))?first:tex(i);
        SCNMaterial *paint=(!i||!strcmp(run,"shared"))?one:surface(i,t);
        SCNGeometry *g;
        if(!i){g=prototype=box(paint);}
        else if(strstr(run,"copy")){g=[prototype copy];}
        else if(strstr(run,"sources")){g=[SCNGeometry geometryWithSources:prototype.geometrySources elements:prototype.geometryElements];}
        else if(!strcmp(run,"indices")){g=[SCNGeometry geometryWithSources:box(paint).geometrySources elements:prototype.geometryElements];}
        else if(!strcmp(run,"vertices")){g=[SCNGeometry geometryWithSources:prototype.geometrySources elements:box(paint).geometryElements];}
        else g=box(paint);
        g.materials=@[paint];SCNNode *node=[SCNNode nodeWithGeometry:g];
        node.position=SCNVector3Make((i%8-3.5f)*2,(i/8-3.5f)*2,0);
        [scene.rootNode addChildNode:node];
        if(!i){ draw("one");Counts("one");verify("one",12); }
    }
    draw("many");Counts("many");verify("many",12);
    Check(sources>0||requests>0);
    return 0;
}}
