// QA only. Use the same physical, heap and Metal counters as FirstFrameMemory.
#import "../../plugins/mesh/MeshPickableAttributes.h"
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

int main(int argc,char **argv) {
    Check(argc==4);
    run=argv[1];width=1280;height=768;
    int count=atoi(argv[2]);
    BOOL shared=!strcmp(argv[3],"shared"), pooled=!strcmp(argv[3],"pool");
    @autoreleasepool {
        @autoreleasepool {
            device=MTLCreateSystemDefaultDevice();
            queue=[device newCommandQueue];
            setupTargets();
            renderer=[SCNRenderer rendererWithDevice:device options:nil];
            scene=renderer.scene=[SCNScene scene];
            scene.background.contents=NSColor.blackColor;
            SCNNode *eye=[SCNNode node];
            eye.camera=SCNCamera.camera;
            eye.camera.usesOrthographicProjection=YES;
            eye.camera.orthographicScale=28;
            eye.position=SCNVector3Make(0,0,50);
            [scene.rootNode addChildNode:eye];
            renderer.pointOfView=eye;
            SCNMaterial *paint=SCNMaterial.material;
            paint.lightingModelName=SCNLightingModelConstant;
            paint.diffuse.contents=NSColor.whiteColor;
            NSMutableArray<SCNNode *> *nodes=[NSMutableArray array];
            for(int i=0;i<count;i++) {
                SCNGeometry *g=(shared&&i)?nodes[0].geometry:box(paint);
                SCNNode *node=[SCNNode nodeWithGeometry:g];
                node.position=SCNVector3Make((i%20-9.5f)*2,(i/20-9.5f)*2,0);
                [nodes addObject:node];
            }
            if(pooled)Check(MeshPoolStaticIndices(nodes,device));
            for(SCNNode *node in nodes)[scene.rootNode addChildNode:node];
        }
        draw("boxes");
        verify("boxes",12);
        renderer.scene=nil;renderer=nil;scene=nil;
        pass=nil;queue=nil;[SCNTransaction flush];
    }
    measure("released");
    return 0;
}
