#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <SceneKit/SceneKit.h>
#import <mach/mach.h>
#import <malloc/malloc.h>
#include <stdio.h>
#include <stdlib.h>
#define Check(e) do { if (!(e)) {fprintf(stderr,"failed at %d: %s\n",__LINE__,#e); abort();} } while(0)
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
void census(const char *kind,NSString *file,NSUInteger width,NSUInteger height){
    char label[512];snprintf(label,sizeof label,"%s:%s:%lu:%lu",kind,file.lastPathComponent.UTF8String,(unsigned long)width,(unsigned long)height);
    measure(label);
}
static id<MTLTexture> target(MTLPixelFormat format) {
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:width height:height mipmapped:NO];
    d.usage=MTLTextureUsageRenderTarget; d.storageMode=MTLStorageModePrivate;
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
        [blit endEncoding];[commands commit];[commands waitUntilCompleted];
        Check(data && commands.status==MTLCommandBufferStatusCompleted);
        const uint32_t *pixels=data.contents;
        unsigned lit=0,hash=0;
        for(int i=0;i<width*height;i++) {
            uint32_t rgb=pixels[i]&0xffffff;
            lit+=rgb!=0;hash=hash*31+rgb;
        }
        printf("VISIBLE %s %s %d %u %08x\n",run,name,frame,lit,hash);
    }
}
static void draw(const char *name) {
    static double now=0;
    [SCNTransaction flush];
    char phase[128];
    snprintf(phase,sizeof phase,"%s.before",name);measure(phase);
    for(int i=1;i<=12;++i){
        @autoreleasepool {
            id<MTLCommandBuffer> commands=[queue commandBuffer];
            Check(commands);
            if(renderer) [renderer renderAtTime:(now+=1./60) viewport:CGRectMake(0,0,width,height) commandBuffer:commands passDescriptor:pass];
            else {
                id<MTLRenderCommandEncoder> encoder=[commands renderCommandEncoderWithDescriptor:pass];
                Check(encoder);[encoder endEncoding];
            }
            [commands commit];[commands waitUntilCompleted];
            Check(commands.status==MTLCommandBufferStatusCompleted);
        }
        if(i==1||i==12){snprintf(phase,sizeof phase,"%s.%d",name,i);measure(phase);if(getenv("RAMP_VERIFY"))verify(name,i);}
    }
}
static void ground(BOOL road) {
    SCNVector3 verts[]={{-22,0,-6},{22,0,-6},{22,0,6},{-22,0,6}};
    uint16_t indices[]={0,2,1,0,3,2};
    NSUInteger count=road?2:1;
    SCNGeometrySource *xyz=[SCNGeometrySource geometrySourceWithVertices:verts count:road?4:3];
    SCNGeometryElement *e=[SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:indices length:count*6]
        primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:count bytesPerIndex:2];
    SCNGeometry *g=[SCNGeometry geometryWithSources:@[xyz] elements:@[e]];
    SCNMaterial *m=[SCNMaterial material];m.lightingModelName=SCNLightingModelConstant;
    m.doubleSided=YES;m.diffuse.contents=[NSColor grayColor];g.materials=@[m];
    [scene.rootNode addChildNode:[SCNNode nodeWithGeometry:g]];
}
#ifdef REAL_HOUSES
extern SCNNode *RampHouse(NSUInteger index);
static void houses(int from,int to) {
    for(int i=from;i<to;i++){
        SCNNode *house=RampHouse(i);Check(house);
        house.position=SCNVector3Make((i%4-1.5)*11,0,-11-(i/4)*9);
        [scene.rootNode addChildNode:house];
    }
}
#endif
#import "../../plugins/city/render/CityRender.h"
@interface TestRoots : NSObject
@end
@implementation TestRoots
- (NSURL *)directory {return [NSURL fileURLWithPath:@"games/harbor-district/data" isDirectory:YES];}
- (NSArray *)roots {return @[self.directory];}
- (simd_float2)low {return (simd_float2){-1000,-1000};}
@end
NSArray *stock;
void citystep(const char *label) {measure(label);}
static void bundle(void) {
    @autoreleasepool {
        TestRoots *input=[TestRoots new];
        stock=LCCityPalette((id)input,LCCityImage(input.roots,@"street-block/asphalt.jpg",0));
        printf("PALETTE %lu slots\n",(unsigned long)stock.count);
    }
}
static void actors(void) {
    NSArray *names=@[@"player",@"cruz",@"drew",@"hank",@"hoodie",@"local",@"mara",@"rico",@"ruth",@"street",@"vera",@"woman"];
    NSMutableArray *held=[NSMutableArray array];
    for(int i=0;i<12;i++){
        @autoreleasepool {
            NSString *file=[NSString stringWithFormat:@"games/harbor-district/data/people/%@.usdz",names[i]];
            SCNScene *asset=[SCNScene sceneWithURL:[NSURL fileURLWithPath:file] options:nil error:NULL];Check(asset);
            SCNNode *holder=[SCNNode node];
            [holder addChildNode:asset.rootNode];holder.position=SCNVector3Make((i-5.5)*3,0,0);
            [scene.rootNode addChildNode:holder];[held addObject:holder];
        }
        if(i==0||i==11)draw(i==0?"avatar1":"avatar12");
    }
    @autoreleasepool {
        for(int i=12;i<122;i++) {
            SCNNode *holder=[held[i%12] clone];
            holder.position=SCNVector3Make((i%12-5.5)*3,0,-(i/12)*3);
            [scene.rootNode addChildNode:holder];
        }
    }
    draw("avatar122");
    NSMutableArray *motions=[NSMutableArray array];
    NSString *dir=@"games/harbor-district/data/people";
    for(NSString *file in [[NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:NULL] sortedArrayUsingSelector:@selector(compare:)]) {
        if(![file.pathExtension isEqual:@"usdz"]||[names containsObject:file.stringByDeletingPathExtension])continue;
        @autoreleasepool {
            SCNScene *asset=[SCNScene sceneWithURL:[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:file]] options:nil error:NULL];Check(asset);
            [motions addObject:asset];
        }
        if(motions.count==1)measure("first-raw-motion");
    }
    printf("MOTIONS %lu raw scenes\n",(unsigned long)motions.count);
    measure("all-raw-motions");
    [motions removeAllObjects];
    measure("released-raw-motions");
}
int main(int argc,char **argv){
    Check(argc==4);
    setbuf(stdout,NULL);run=argv[1];width=atoi(argv[2]);height=width*3/5;int end=atoi(argv[3]);
    measure("process");
    @autoreleasepool {
        @autoreleasepool {device=MTLCreateSystemDefaultDevice();Check(device);}
        measure("device");
        @autoreleasepool {queue=[device newCommandQueue];Check(queue);}
        measure("queue");
        @autoreleasepool {
            pass=[MTLRenderPassDescriptor renderPassDescriptor];
            pass.colorAttachments[0].texture=target(MTLPixelFormatBGRA8Unorm);
            pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,1);
            pass.colorAttachments[0].loadAction=MTLLoadActionClear;
            pass.colorAttachments[0].storeAction=MTLStoreActionStore;
            pass.depthAttachment.texture=target(MTLPixelFormatDepth32Float);
            pass.depthAttachment.loadAction=MTLLoadActionClear;
            pass.depthAttachment.storeAction=MTLStoreActionDontCare;
            Check(pass.colorAttachments[0].texture&&pass.depthAttachment.texture);
        }
        measure("targets");
        if(end==-1)draw("metal-clear");
        @autoreleasepool {renderer=[SCNRenderer rendererWithDevice:device options:nil];Check(renderer);}
        measure("renderer");
        @autoreleasepool {
            scene=[SCNScene scene];scene.background.contents=NSColor.blackColor;renderer.autoenablesDefaultLighting=YES;SCNNode *eye=[SCNNode node];eye.camera=[SCNCamera camera];
            eye.camera.usesOrthographicProjection=YES;eye.camera.orthographicScale=28;eye.camera.zFar=240;
            eye.position=SCNVector3Make(0,58,27);eye.eulerAngles=SCNVector3Make(-.944,0,0);
            [scene.rootNode addChildNode:eye];renderer.scene=scene;renderer.pointOfView=eye;
        }
        measure("scene-camera");
        if(end<=0)draw("empty");
        if(end==-1||end==1){
            @autoreleasepool {ground(NO);} draw("triangle");
            @autoreleasepool {[scene.rootNode.childNodes.lastObject removeFromParentNode];}
        }
        if(end<0||end>=2){
            @autoreleasepool {ground(YES);}
            if(end<0||end==2)draw("road");
#ifdef REAL_HOUSES
            if(end==-2) {
                bundle();draw("unused-palette");
                if(strcmp(getenv("BIND"),"url")&&strcmp(getenv("BIND"),"cg")){
                    stock=nil;measure("palette-freed");return 0;
                }
                @autoreleasepool {houses(0,1);} draw("actual1");
                @autoreleasepool {houses(1,4);} draw("actual4");
                @autoreleasepool {houses(4,16);} draw("actual16");
            } else if(end==-3){ @autoreleasepool {actors();} }
            int prior=0;
            for(int i=1;i<=16;i*=4){
                if(end!=-1 && end!=2+i)continue;
                @autoreleasepool {houses(prior,i);}prior=i;
                draw(i==1?"house1":i==4?"house4":"house16");
            }
#endif
        }
        stock=nil;renderer.pointOfView=nil;renderer.scene=nil;scene=nil;renderer=nil;queue=nil;pass=nil;
        [SCNTransaction flush];
    }
    measure("released");
    return 0;
}
