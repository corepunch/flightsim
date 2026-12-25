// Isolated two-stage integration probe, NOT an alternate shipping or startup path.
#import "../render/CityRender.h"
#import "../src/City.h"
#import "Common.h"
#import "../../buildings/src/LCBuilding.h"
#import "../../buildings/scene-kit/LCScene.h"
#import "../../mesh/Mesh.h"
#include "../../mesh/format/StaticSections.h"
#import <CommonCrypto/CommonDigest.h>
#include <fcntl.h>
#include <libproc.h>
#include <malloc/malloc.h>
#include <mach/task_info.h>
#include <mach/mach_vm.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>

#define CHECK(x) do { if(!(x)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x);exit(1);} } while(0)
static void SetWord(NSMutableData *d,NSUInteger off,uint32_t v) {
    CHECK(off<=d.length && d.length-off>=4); v=CFSwapInt32HostToLittle(v);
    [d replaceBytesInRange:NSMakeRange(off,4) withBytes:&v];
}
// Renderer-visible reference, independent of the archive writer and loader.
static void CheckLiveSection(MSSpan bytes,LCMesh *mesh,NSArray *palette) {
    MSSection s;CHECK(MSNextSection(&bytes,&s) && !bytes.n);
    SCNGeometry *g=LCSceneMeshNode(mesh,palette).geometry;
    NSArray *sem=@[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal,SCNGeometrySourceSemanticTexcoord,SCNGeometrySourceSemanticColor];
    for(NSUInteger i=0;i<sem.count;i++) {
        SCNGeometrySource *src=[g geometrySourcesForSemantic:sem[i]].firstObject;
        MSSpan data=i==3?s.colors:s.attributes;
        CHECK(src && src.vectorCount==s.vertices && src.data.length==data.n && !memcmp(src.data.bytes,data.p,data.n));
    }
    MSSpan groups=s.elements;CHECK(g.geometryElementCount==s.groups);
    for(uint32_t j=0;j<s.groups;j++) {
        MSGroup mg;CHECK(MSNextGroup(&groups,s.width,&mg));
        SCNGeometryElement *e=g.geometryElements[j];
        CHECK(e.primitiveType==SCNGeometryPrimitiveTypeTriangles && e.primitiveCount==mg.count/3 && e.bytesPerIndex==s.width &&
              e.data.length==mg.indices.n && !memcmp(e.data.bytes,mg.indices.p,mg.indices.n) && g.materials[j]==palette[mg.slot]);
    }
    CHECK(!groups.n);
}
static NSData *Cook(NSDictionary *survey,float gauge,NSData *identity,NSArray *livePalette) {
    NSMutableArray *paths=[NSMutableArray array];
    for(NSDictionary *t in survey[@"tracks"]) [paths addObject:[[LCRailTrack alloc]initWithPoints:t[@"points"] halfGauge:gauge]];
    LCRailSteelwork *steel=LCRailBuildStatic(survey,paths,^(NSString *name,LCMesh *mesh){(void)name;(void)mesh;});
    NSMutableData *d=[NSMutableData dataWithLength:MSHeaderBytes];__block uint32_t sections=0;
    [d replaceBytesInRange:NSMakeRange(0,4) withBytes:"FSS1"];SetWord(d,4,0x01020304);
    [d replaceBytesInRange:NSMakeRange(16,32) withBytes:identity.bytes];SetWord(d,52,1);
    [steel visitSections:^(int64_t key,LCMesh *mesh){
        // Flip sign bit to map the producer's signed grid key into canonical unsigned sort order.
        uint64_t k=(uint64_t)key^(UINT64_C(1)<<63);
        NSUInteger nv=mesh.vertices.length/MSVertexStride, start=d.length;
        CHECK(nv>0 && nv<=UINT32_MAX && mesh.vertices.length==nv*MSVertexStride && mesh.colors.length==nv*MSColorStride &&
              mesh.groups.count>0 && mesh.groups.count<=UINT32_MAX && nv<=NSUIntegerMax/MSColorStride);
        [d increaseLengthBy:MSSectionBytes];SetWord(d,start,(uint32_t)k);SetWord(d,start+4,(uint32_t)(k>>32));
        SetWord(d,start+12,(uint32_t)nv);SetWord(d,start+16,(uint32_t)mesh.groups.count);
        [d appendData:mesh.vertices];[d appendData:mesh.colors];
        for(LCMeshGroup *g in mesh.groups) {
            NSUInteger at=d.length,num=g.indices.length/4;CHECK(g.slot>=0&&g.slot<=LCRailTread&&g.indices.length==num*4&&num<=UINT32_MAX);
            [d increaseLengthBy:8];SetWord(d,at,(uint32_t)g.slot);SetWord(d,at+4,(uint32_t)num);
            if(nv<=65536) {
                at=d.length; [d increaseLengthBy:num*2]; uint16_t *dst=(uint16_t *)((uint8_t*)d.mutableBytes+at);
                const uint32_t *src=g.indices.bytes;
                for(NSUInteger i=0;i<num;i++){CHECK(src[i]<nv);dst[i]=CFSwapInt16HostToLittle((uint16_t)src[i]);}
            } else [d appendData:g.indices];
            [d increaseLengthBy:(4-(d.length&3))&3];
        }
        CHECK(d.length<=UINT32_MAX);SetWord(d,start+8,(uint32_t)(d.length-start));sections++;
        if(livePalette) CheckLiveSection((MSSpan){(const uint8_t *)d.bytes+start,d.length-start},mesh,livePalette);
    }];
    SetWord(d,8,(uint32_t)d.length);SetWord(d,12,sections);
    SetWord(d,48,(uint32_t)crc32(0,(const uint8_t *)d.bytes+MSHeaderBytes,(uInt)(d.length-MSHeaderBytes)));
    MSFile f;CHECK(MSValidate(d.bytes,d.length,identity.bytes,LCRailTread+1,&f));
    return d;
}
static NSData *Map(NSURL *url) {
    int fd=open(url.fileSystemRepresentation,O_RDONLY);struct stat st;
    CHECK(fd>=0&&fstat(fd,&st)==0&&S_ISREG(st.st_mode)&&st.st_size>=MSHeaderBytes&&st.st_size<=UINT32_MAX);
    size_t n=(size_t)st.st_size;void *p=mmap(NULL,n,PROT_READ,MAP_PRIVATE,fd,0);close(fd);CHECK(p!=MAP_FAILED);
    return [[NSData alloc] initWithBytesNoCopy:p length:n deallocator:^(void *base, NSUInteger len){CHECK(munmap(base,len)==0);}];
}
static NSData *Slice(NSData *owner,MSSpan span) {
    // Foundation calls the block on release; it retains the mapping for precisely the slice lifetime.
    return [[NSData alloc] initWithBytesNoCopy:(void *)span.p length:span.n deallocator:^(void *p,NSUInteger n){
        (void)p;(void)n; (void)owner.length;
    }];
}
static SCNNode *Mount(NSData *mapping,const MSFile *file,NSArray<SCNMaterial *> *palette) {
    MSSpan cursor=file->body; SCNNode *root=[SCNNode node]; root.name=@"Elevated steelwork";
    for(uint32_t i=0;i<file->sections;++i) @autoreleasepool {
        MSSection s;CHECK(MSNextSection(&cursor,&s));
        NSData *v=Slice(mapping,s.attributes),*c=Slice(mapping,s.colors);
        NSArray *sources=[LCSceneMeshSources(v) arrayByAddingObject:MeshFloatSource(c,SCNGeometrySourceSemanticColor,4,0,16)];
        NSMutableArray *elements=[NSMutableArray array],*materials=[NSMutableArray array];MSSpan groups=s.elements;
        for(uint32_t j=0;j<s.groups;++j) {
            MSGroup g;CHECK(MSNextGroup(&groups,s.width,&g));
            [elements addObject:MeshTriangles(Slice(mapping,g.indices),s.width)];[materials addObject:palette[g.slot]];
        }
        SCNGeometry *geometry=[SCNGeometry geometryWithSources:sources elements:elements];geometry.materials=materials;
        [root addChildNode:[SCNNode nodeWithGeometry:geometry]];
    }
    return root;
}
static void CheckVM(const void *p,NSURL *url) {
    mach_vm_address_t a=(mach_vm_address_t)(uintptr_t)p;mach_vm_size_t size=0;
    vm_region_basic_info_data_64_t info={0};mach_msg_type_number_t count=VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t object=MACH_PORT_NULL;
    kern_return_t kr=mach_vm_region(mach_task_self(),&a,&size,VM_REGION_BASIC_INFO_64,(vm_region_info_t)&info,&count,&object);
    if(object!=MACH_PORT_NULL)mach_port_deallocate(mach_task_self(),object);
    CHECK(kr==KERN_SUCCESS && a<=(uintptr_t)p && (uintptr_t)p-a<size && (info.protection&VM_PROT_READ) && !(info.protection&VM_PROT_WRITE));
    char path[PROC_PIDPATHINFO_MAXSIZE]={0};struct stat expected,actual;
    CHECK(proc_regionfilename(getpid(),(uint64_t)(uintptr_t)p,path,sizeof(path))>0);
    CHECK(stat(path,&actual)==0 && stat(url.fileSystemRepresentation,&expected)==0 && actual.st_dev==expected.st_dev && actual.st_ino==expected.st_ino);
}
static void CheckBacking(SCNNode *root,NSUInteger mappingLength,const MSFile *f,NSArray *palette) {
    // Compare published SceneKit storage address (not just equivalent bytes).
    // If the framework copied any span the candidate fails here.
    CHECK(root.childNodes.count==f->sections);MSSpan cursor=f->body;uint64_t n=0,v=0,t=0;
    for(uint32_t i=0;i<f->sections;++i) @autoreleasepool {
        MSSection s;CHECK(MSNextSection(&cursor,&s));SCNGeometry *geo=root.childNodes[i].geometry;
        NSArray *sem=@[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal,SCNGeometrySourceSemanticTexcoord,SCNGeometrySourceSemanticColor];
        for(NSUInteger a=0;a<4;a++) {
            NSArray *src=[geo geometrySourcesForSemantic:sem[a]];CHECK(src.count==1);
            SCNGeometrySource *gs=src.firstObject;MSSpan data=a==3?s.colors:s.attributes;
            CHECK(gs.data.bytes==data.p && gs.data.length==data.n && gs.vectorCount==s.vertices &&
                  gs.floatComponents && gs.bytesPerComponent==4 && gs.componentsPerVector==(a==3?4:a==2?2:3) &&
                  gs.dataStride==(a==3?16:32) && gs.dataOffset==(a==3?0:12*a));
        }
        n+=s.colors.n+s.attributes.n;v+=s.vertices;CHECK(geo.geometryElementCount==s.groups);
        MSSpan groups=s.elements;
        for(uint32_t j=0;j<s.groups;j++) {
            MSGroup g;CHECK(MSNextGroup(&groups,s.width,&g));SCNGeometryElement *e=geo.geometryElements[j];
            CHECK(e.data.bytes==g.indices.p && e.data.length==g.indices.n && e.primitiveType==SCNGeometryPrimitiveTypeTriangles &&
                  e.bytesPerIndex==s.width && e.primitiveCount==g.count/3 && geo.materials[j]==palette[g.slot]);
            n+=g.indices.n;t+=e.primitiveCount;
        }
    }
    printf("SceneKit source/element data aliases file: %llu of %lu bytes; sections %u, vertices %llu, triangles %llu\n",
           (unsigned long long)n,(unsigned long)mappingLength,f->sections,(unsigned long long)v,(unsigned long long)t);
}
// Disposable QA harness: isolate the static geometry owner, not the whole game.
static void Meter(const char *mode,const char *phase,id<MTLDevice> device) {
    task_vm_info_data_t vm={0};mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    CHECK(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&count)==KERN_SUCCESS);
    malloc_statistics_t ms={0};malloc_zone_statistics(NULL,&ms);
    printf("RAIL-METER %s %s physical=%llu live=%zu gpu=%llu\n",mode,phase,(unsigned long long)vm.phys_footprint,
           ms.size_in_use,(unsigned long long)device.currentAllocatedSize);
}
static void Frame(SCNRenderer *renderer, id<MTLCommandQueue> queue,id<MTLTexture> tex,id<MTLTexture> depth,BOOL pixelCheck) {
    MTLRenderPassDescriptor *pass=MTLRenderPassDescriptor.renderPassDescriptor;
    pass.depthAttachment.texture=depth;pass.depthAttachment.loadAction=MTLLoadActionClear;pass.depthAttachment.storeAction=MTLStoreActionDontCare;
    pass.depthAttachment.clearDepth=1;pass.colorAttachments[0].texture=tex;pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;pass.colorAttachments[0].clearColor=MTLClearColorMake(.02,.02,.02,1);
    id<MTLCommandBuffer> cb=queue.commandBuffer;
    [renderer renderAtTime:0 viewport:CGRectMake(0,0,tex.width,tex.height) commandBuffer:cb passDescriptor:pass];
    [cb commit];[cb waitUntilCompleted];CHECK(cb.status==MTLCommandBufferStatusCompleted);
    if(pixelCheck){
        NSMutableData *d=[NSMutableData dataWithLength:tex.width*tex.height*4];
        [tex getBytes:d.mutableBytes bytesPerRow:tex.width*4 fromRegion:MTLRegionMake2D(0,0,tex.width,tex.height) mipmapLevel:0];
        static unsigned shot=0;
        NSString *dir=NSProcessInfo.processInfo.environment[@"RUNNER_TEMP"],*sample=NSProcessInfo.processInfo.environment[@"RAIL_SAMPLE"];
        CHECK(dir.length && sample.length);
        NSString *stamp=[NSString stringWithFormat:@"rail-%@-%u.bgra",sample,shot++];
        CHECK([d writeToFile:[dir stringByAppendingPathComponent:stamp] atomically:NO]);
        uint8_t h[CC_SHA256_DIGEST_LENGTH];CC_SHA256(d.bytes,(CC_LONG)d.length,h);
        const uint32_t *pix=d.bytes;NSUInteger contrast=0;for(NSUInteger i=1;i<d.length/4;i++)contrast+=(pix[i]!=pix[0]);
        CHECK(contrast>1000&&contrast<d.length/4);printf("visible-different=%lu SHA256=",(unsigned long)contrast);
        for(unsigned i=0;i<sizeof(h);i++)printf("%02x",h[i]);puts("");
    }
}
static void Fields(CC_SHA256_CTX *c,const void *p,size_t n){CHECK(n<=UINT32_MAX);CC_SHA256_Update(c,p,(CC_LONG)n);}
static void Hex(CC_SHA256_CTX *c,const char *label){
    uint8_t h[32];CC_SHA256_Final(h,c);printf("%s=",label);for(unsigned j=0;j<32;j++)printf("%02x",h[j]);puts("");
}
static void Sources(LCElevatedRail *rail,LCCityMap *city) {
    CC_SHA256_CTX h;CC_SHA256_Init(&h);const LCRailCover *cover=rail.covers.bytes;
    NSUInteger n=rail.covers.length/sizeof(*cover);CHECK(n&&rail.covers.length==n*sizeof(*cover));
    for(NSUInteger i=0;i<n;++i){
        Fields(&h,&cover[i].center,sizeof(simd_float2));Fields(&h,&cover[i].along,sizeof(simd_float2));
        Fields(&h,&cover[i].half,sizeof(simd_float2));Fields(&h,&cover[i].underside,4);
        simd_float3 p=LCAtHeight(cover[i].center,1.3f),b=[rail.cameraClearance fit:p boom:(simd_float3){1.1f,8.2f,3.8f}];
        float hit[]={b.x,b.y,b.z};Fields(&h,hit,sizeof(hit));
    }
    NSUInteger samples=0;unsigned hits=0,miss=0;
    for(NSArray *portal in city.elevatedRail[@"portals"])for(NSArray *foot in portal){
        simd_float2 p=LCJSONRenderPoint(foot);
        for(unsigned j=0;j<4;j++) {
            simd_float2 q=p+(simd_float2){j==1?1.7f:0,j==2?1.7f:0};
            float altitude=j==3?15:1;
            uint8_t hit=[city blocks:q radius:.15f altitude:altitude travelHeight:nil]?1:0;
            Fields(&h,&hit,1);if(hit)++hits;else ++miss;samples++;
        }
    }
    CHECK(hits&&miss);printf("covers=%lu collision samples=%lu hits=%u misses=%u ",(unsigned long)n,(unsigned long)samples,hits,miss);
    Hex(&h,"cover-collision-sha");
}
static void Motion(LCElevatedRail *rail) {
    CC_SHA256_CTX h;CC_SHA256_Init(&h);NSUInteger count=0,visible=0,bogies=0;
    for(unsigned tick=0;tick<120;++tick){
        [rail update:tick*0.25f];
        for(SCNNode *n in rail.root.childNodes)if([n.name isEqual:@"Loop coach"]){
            uint8_t hidden=n.hidden?1:0;Fields(&h,&hidden,1);count++;
            simd_float4x4 mat=n.simdTransform;Fields(&h,&mat,sizeof(mat));if(!hidden)visible++;
            for(SCNNode *t in n.childNodes)if([t.name isEqual:@"Loop coach truck"]){
                mat=t.simdTransform;Fields(&h,&mat,sizeof(mat));bogies++;
            }
        }
    }
    CHECK(visible&&visible<count&&bogies==2*count);
    printf("coach samples=%lu visible=%lu truck samples=%lu ",(unsigned long)count,(unsigned long)visible,(unsigned long)bogies);Hex(&h,"motion-sha");
}
static void Profile(const char *mode,NSURL *dir,NSURL *data,NSData *identity,NSURL *url){
    BOOL isLive=!strcmp(mode,"live"),isMapped=!strcmp(mode,"mapped"); CHECK(isLive!=isMapped);
    FSSetGame(@"HarborDistrict");
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();CHECK(device);id<MTLCommandQueue> queue=[device newCommandQueue];
    printf("HOST GPU %s\n",device.name.UTF8String);
    @autoreleasepool {
        SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];SCNScene *scene=SCNScene.scene;
        SCNNode *cam=SCNNode.node;cam.camera=SCNCamera.camera;cam.camera.zNear=.2;cam.camera.zFar=400;
        [scene.rootNode addChildNode:cam];
        SCNNode *light=SCNNode.node;light.light=SCNLight.light;light.light.type=SCNLightTypeOmni;light.light.intensity=1100;
        [scene.rootNode addChildNode:light];scene.background.contents=NSColor.blackColor;
        r.scene=scene;r.pointOfView=cam;r.autoenablesDefaultLighting=YES;
        MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:640 height:360 mipmapped:NO];
        desc.usage=MTLTextureUsageRenderTarget;desc.storageMode=MTLStorageModeShared;id<MTLTexture> tex=[device newTextureWithDescriptor:desc];CHECK(tex);
        desc.pixelFormat=MTLPixelFormatDepth32Float;desc.storageMode=MTLStorageModePrivate;id<MTLTexture> depth=[device newTextureWithDescriptor:desc];CHECK(depth);
        LCCityMap *city;NSArray *palette;LCRailCoach *coach;LCElevatedRail *rail;
        @autoreleasepool {
            NSError *err=nil;NSData *layout=[NSData dataWithContentsOfURL:[dir URLByAppendingPathComponent:@"layout.json"]];
            city=[LCCityMap open:dir roots:@[data] layout:layout error:&err];if(!city)NSLog(@"city input %@",err);CHECK(city&&city.elevatedRail);
            id cover=CFBridgingRelease(LCCityImageAtURL([dir URLByAppendingPathComponent:@"landcover.png"],0));CHECK(cover);
            palette=LCCityPalette(city,cover);coach=[[LCRailCoach alloc]initWithRoots:city.roots error:&err];CHECK(coach);
            Frame(r,queue,tex,depth,NO);
        }
        Meter(mode,"empty",device);
        __block unsigned liveMounts=0,mappedMounts=0;CFAbsoluteTime started=CFAbsoluteTimeGetCurrent();
        @autoreleasepool {
            rail=[[LCElevatedRail alloc]initWithSurvey:city.elevatedRail roots:city.roots palette:palette art:coach
                staticNode:^SCNNode *(LCRailSteelwork *steel,NSArray *realPalette){
                    if(isLive){liveMounts++;return [steel nodeWithPalette:realPalette];}
                    CHECK(isMapped);mappedMounts++;
                    NSData *mapping=Map(url);MSFile f;CHECK(MSValidate(mapping.bytes,mapping.length,identity.bytes,LCRailTread+1,&f));
                    return Mount(mapping,&f,realPalette);
                }];
            CHECK(rail);[scene.rootNode addChildNode:rail.root];
        }
        CHECK(liveMounts==(unsigned)isLive && mappedMounts==(unsigned)isMapped);
        printf("PROVIDER mode=%s live=%u mapped=%u mount_seconds=%.6f\n",mode,liveMounts,mappedMounts,CFAbsoluteTimeGetCurrent()-started);
        Meter(mode,"mounted",device);
        @autoreleasepool{Sources(rail,city);Motion(rail);}
        for(unsigned frame=0;frame<6;frame++)@autoreleasepool {
            unsigned station=frame/2;NSArray *center=city.elevatedRail[@"stations"][station][@"center"];
            simd_float2 p=LCJSONRenderPoint(center);
            cam.simdPosition=LCAtHeight(p+(simd_float2){13,23},14);
            [cam lookAt:SCNVector3Make(p.x,6.7f,p.y)];light.simdPosition=LCAtHeight(p+(simd_float2){3,8},20);
            [rail update:5.f+station*9.f];[SCNTransaction flush];Frame(r,queue,tex,depth,frame%2);
        }
        Meter(mode,"drawn",device);
    }
    Meter(mode,"closed",device);
}
int main(int argc,const char *argv[]){ @autoreleasepool {
    if(argc!=5){fprintf(stderr,"usage: review cook|verify|mapped elevated-rail.json loop-coach.json output.fss\n");return 2;}
    BOOL cook=!strcmp(argv[1],"cook"),verify=!strcmp(argv[1],"verify");BOOL bench=!strcmp(argv[1],"bench-live")||!strcmp(argv[1],"bench-mapped");if(!cook&&!verify&&!bench&&strcmp(argv[1],"mapped"))return 2;
    NSData *surveyData=[NSData dataWithContentsOfFile:@(argv[2])],*coachData=[NSData dataWithContentsOfFile:@(argv[3])];
    CHECK(surveyData && coachData);
    NSDictionary *survey=[NSJSONSerialization JSONObjectWithData:surveyData options:0 error:NULL],
                 *coach=[NSJSONSerialization JSONObjectWithData:coachData options:0 error:NULL];
    float gauge=[coach[@"halfGauge"] floatValue];CHECK([survey[@"tracks"] count] && gauge>=.65f && gauge<=.8f);
    NSMutableData *source=[NSMutableData dataWithBytes:RAIL_COOKER_ID length:sizeof(RAIL_COOKER_ID)-1];
    [source appendBytes:&gauge length:4];[source appendData:surveyData];
    uint8_t h[CC_SHA256_DIGEST_LENGTH];CHECK(source.length<=UINT32_MAX);CC_SHA256(source.bytes,(CC_LONG)source.length,h);
    NSData *identity=[NSData dataWithBytes:h length:sizeof(h)]; NSURL *url=[NSURL fileURLWithPath:@(argv[4])];
    if(bench){NSURL *dir=[[NSURL fileURLWithPath:@(argv[2])] URLByDeletingLastPathComponent];
        NSURL *data=[NSURL fileURLWithPath:@(argv[3])];for(unsigned j=0;j<3;j++)data=[data URLByDeletingLastPathComponent];
        Profile(argv[1]+6,dir,data,identity,url);return 0;}
    if(cook){NSData *d=Cook(survey,gauge,identity,nil);CHECK([d writeToURL:url options:NSDataWritingAtomic error:NULL]);printf("cooked %lu bytes\n",(unsigned long)d.length);return 0;}
    NSMutableArray *palette=[NSMutableArray array];for(NSUInteger i=0;i<=LCRailTread;++i)[palette addObject:SCNMaterial.material];
    MSFile f;SCNNode *root;NSUInteger size;
    @autoreleasepool {
        NSData *mapping=Map(url);size=mapping.length;
        CHECK(MSValidate(mapping.bytes,size,h,LCRailTread+1,&f));
        if(verify) @autoreleasepool {CHECK([mapping isEqual:Cook(survey,gauge,identity,palette)]);puts("byte-exact independent recook and live SceneKit triangle/material comparison");}
        root=Mount(mapping,&f,palette);
    } // The only remaining mapping owners must now be slices bound in the native scene.
    CheckVM(f.body.p,url);CheckBacking(root,size,&f,palette);
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];CHECK(renderer.device);
    SCNScene *scene=[SCNScene scene];[scene.rootNode addChildNode:root];renderer.scene=scene;
    CHECK([renderer prepareObject:scene shouldAbortBlock:nil]);CheckVM(f.body.p,url);CheckBacking(root,size,&f,palette);return 0;
}}
