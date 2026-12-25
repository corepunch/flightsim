// Isolated two-stage integration probe, NOT an alternate shipping or startup path.
#import "../render/CityRender.h"
#import "../../buildings/src/LCBuilding.h"
#import "../../buildings/scene-kit/LCScene.h"
#import "../../mesh/Mesh.h"
#include "../../mesh/format/StaticSections.h"
#import <CommonCrypto/CommonDigest.h>
#include <fcntl.h>
#include <libproc.h>
#include <mach/mach_vm.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>

#define CHECK(x) do { if(!(x)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x);exit(1);} } while(0)
// Generous per-owner guardrails above the measured 52 cells, 247,948 vertices,
// 164,024 triangles and 12,889,040 bytes. Refuse growth, never alter geometry to fit.
static const MSBudget RailBudget={16u<<20,128,65536,12,524288,320000,220000,LCRailTread+1};
_Static_assert(LCMeshStride == MSVertexStride, "native city attribute stream changed");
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
    NSMutableData *d=[NSMutableData dataWithLength:MSHeaderBytes];__block uint32_t sections=0,vertices=0,triangles=0,maxLocal=0,groups16=0;
    typedef struct { float low[12],high[12]; } Ranges;
    __block Ranges stats;
    for(unsigned a=0;a<12;a++){stats.low[a]=INFINITY;stats.high[a]=-INFINITY;}
    [d replaceBytesInRange:NSMakeRange(0,4) withBytes:"FSS1"];SetWord(d,4,0x01020304);
    [d replaceBytesInRange:NSMakeRange(16,32) withBytes:identity.bytes];SetWord(d,52,1);
    [steel visitSections:^(int64_t key,LCMesh *mesh){
        // Flip sign bit to map the producer's signed grid key into canonical unsigned sort order.
        uint64_t k=(uint64_t)key^(UINT64_C(1)<<63);
        NSUInteger nv=mesh.vertices.length/MSVertexStride, start=d.length;
        CHECK(nv>0 && nv<=UINT32_MAX && mesh.vertices.length==nv*MSVertexStride && mesh.colors.length==nv*MSColorStride &&
              mesh.groups.count>0 && mesh.groups.count<=UINT32_MAX && nv<=NSUIntegerMax/MSColorStride);
        CHECK(sections<RailBudget.sections && nv<=RailBudget.verticesPerSection && nv<=RailBudget.totalVertices-vertices);
        vertices+=(uint32_t)nv; maxLocal=MAX(maxLocal,(uint32_t)nv);
        const float *attr=mesh.vertices.bytes,*rgba=mesh.colors.bytes;
        for(NSUInteger i=0;i<nv;i++) {
            for(unsigned a=0;a<12;a++){
                float value=a<8?attr[8*i+a]:rgba[4*i+a-8];CHECK(isfinite(value));
                stats.low[a]=fminf(stats.low[a],value);stats.high[a]=fmaxf(stats.high[a],value);
            }
            float nx=attr[8*i+3],ny=attr[8*i+4],nz=attr[8*i+5];
            CHECK(fabsf(nx*nx+ny*ny+nz*nz-1)<.001f);
            // Rail emitter specifically writes grayscale AO, not a city-wide colour rule.
            CHECK(rgba[4*i]>=0 && rgba[4*i]<=1 && rgba[4*i]==rgba[4*i+1] && rgba[4*i]==rgba[4*i+2] && rgba[4*i+3]==1);
        }
        [d increaseLengthBy:MSSectionBytes];SetWord(d,start,(uint32_t)k);SetWord(d,start+4,(uint32_t)(k>>32));
        SetWord(d,start+12,(uint32_t)nv);SetWord(d,start+16,(uint32_t)mesh.groups.count);
        [d appendData:mesh.vertices];[d appendData:mesh.colors];
        for(LCMeshGroup *g in mesh.groups) {
            NSUInteger at=d.length,num=g.indices.length/4;CHECK(g.slot>=0&&g.slot<=LCRailTread&&g.indices.length==num*4&&num<=UINT32_MAX);
            CHECK(num<=RailBudget.indicesPerGroup && num%3==0 && num/3<=RailBudget.totalTriangles-triangles);
            triangles+=(uint32_t)(num/3);groups16+=(nv<=65536);
            [d increaseLengthBy:8];SetWord(d,at,(uint32_t)g.slot);SetWord(d,at+4,(uint32_t)num);
            if(nv<=65536) {
                at=d.length; [d increaseLengthBy:num*2]; uint16_t *dst=(uint16_t *)((uint8_t*)d.mutableBytes+at);
                const uint32_t *src=g.indices.bytes;
                for(NSUInteger i=0;i<num;i++){CHECK(src[i]<nv);dst[i]=CFSwapInt16HostToLittle((uint16_t)src[i]);}
            } else [d appendData:g.indices];
            [d increaseLengthBy:(4-(d.length&3))&3];
        }
        CHECK(d.length<=RailBudget.fileBytes);SetWord(d,start+8,(uint32_t)(d.length-start));sections++;
        if(livePalette) CheckLiveSection((MSSpan){(const uint8_t *)d.bytes+start,d.length-start},mesh,livePalette);
    }];
    SetWord(d,8,(uint32_t)d.length);SetWord(d,12,sections);
    SetWord(d,48,(uint32_t)crc32(0,(const uint8_t *)d.bytes+MSHeaderBytes,(uInt)(d.length-MSHeaderBytes)));
    MSFile f;CHECK(MSValidate(d.bytes,d.length,identity.bytes,RailBudget,&f));
    printf("FSS1 budget actual: %lu/%u bytes, %u/%u sections, %u/%u vertices (%u peak local), %u/%u triangles, %u u16 groups, no u32\n",
       (unsigned long)d.length,RailBudget.fileBytes,sections,RailBudget.sections,vertices,RailBudget.totalVertices,maxLocal,triangles,RailBudget.totalTriangles,groups16);
    const char *names[]={"x","y","z","nx","ny","nz","u","v","r","g","b","a"};
    for(unsigned a=0;a<12;a++)printf("%s=[%.9g,%.9g]%c",names[a],stats.low[a],stats.high[a],a==11?'\n':' ');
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
int main(int argc,const char *argv[]){ @autoreleasepool {
    if(argc!=5){fprintf(stderr,"usage: review cook|verify|mapped elevated-rail.json loop-coach.json output.fss\n");return 2;}
    BOOL cook=!strcmp(argv[1],"cook"),verify=!strcmp(argv[1],"verify");if(!cook&&!verify&&strcmp(argv[1],"mapped"))return 2;
    NSData *surveyData=[NSData dataWithContentsOfFile:@(argv[2])],*coachData=[NSData dataWithContentsOfFile:@(argv[3])];
    CHECK(surveyData && coachData);
    NSDictionary *survey=[NSJSONSerialization JSONObjectWithData:surveyData options:0 error:NULL],
                 *coach=[NSJSONSerialization JSONObjectWithData:coachData options:0 error:NULL];
    float gauge=[coach[@"halfGauge"] floatValue];CHECK([survey[@"tracks"] count] && gauge>=.65f && gauge<=.8f);
    NSMutableData *source=[NSMutableData dataWithBytes:RAIL_COOKER_ID length:sizeof(RAIL_COOKER_ID)-1];
    [source appendBytes:&gauge length:4];[source appendData:surveyData];
    uint8_t h[CC_SHA256_DIGEST_LENGTH];CHECK(source.length<=UINT32_MAX);CC_SHA256(source.bytes,(CC_LONG)source.length,h);
    NSData *identity=[NSData dataWithBytes:h length:sizeof(h)]; NSURL *url=[NSURL fileURLWithPath:@(argv[4])];
    if(cook){NSData *d=Cook(survey,gauge,identity,nil);CHECK([d writeToURL:url options:NSDataWritingAtomic error:NULL]);printf("cooked %lu bytes\n",(unsigned long)d.length);return 0;}
    NSMutableArray *palette=[NSMutableArray array];for(NSUInteger i=0;i<=LCRailTread;++i)[palette addObject:SCNMaterial.material];
    MSFile f;SCNNode *root;NSUInteger size;
    @autoreleasepool {
        NSData *mapping=Map(url);size=mapping.length;
        CHECK(MSValidate(mapping.bytes,size,h,RailBudget,&f));
        if(verify) @autoreleasepool {CHECK([mapping isEqual:Cook(survey,gauge,identity,palette)]);puts("byte-exact independent recook and live SceneKit triangle/material comparison");}
        root=Mount(mapping,&f,palette);
    } // The only remaining mapping owners must now be slices bound in the native scene.
    CheckVM(f.body.p,url);CheckBacking(root,size,&f,palette);
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];CHECK(renderer.device);
    SCNScene *scene=[SCNScene scene];[scene.rootNode addChildNode:root];renderer.scene=scene;
    CHECK([renderer prepareObject:scene shouldAbortBlock:nil]);CheckVM(f.body.p,url);CheckBacking(root,size,&f,palette);return 0;
}}
