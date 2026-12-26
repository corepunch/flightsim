// Optional independent real-map census (not part of the tiny existing runner).
// Intended to be copied into plugins/city/tests/ only in a disposable runner
// checkout so the normal Harbor test build links actual current City/Buildings.
#import "Review.h"
#import <mach/mach.h>
#import <malloc/malloc.h>
#include <stdio.h>
#include <string.h>

typedef struct { float vertices[3][8]; simd_float4 color[3]; float score; NSInteger cell,part,detail; } Sample;
static void CountMesh(LCMesh *mesh,NSInteger cell,NSInteger detail,NSInteger part,NSUInteger slots,uint64_t *totals,Sample best[3][3]) {
    if(!mesh)return;
    ReviewRequire(mesh.vertices.length%LCMeshStride==0&&mesh.colors.length==mesh.vertices.length/LCMeshStride*sizeof(simd_float4),@"Invalid authored vertex packet");
    const float *v=mesh.vertices.bytes;const simd_float4 *colors=mesh.colors.bytes;NSUInteger count=mesh.vertices.length/LCMeshStride;
    for(LCMeshGroup *g in mesh.groups){
        ReviewRequire(g.slot>=0&&(NSUInteger)g.slot<slots&&g.indices.length%(3*sizeof(uint32_t))==0,@"Unexpected authored material/index packet");
        NSUInteger triangles=g.indices.length/(3*sizeof(uint32_t));totals[g.slot]+=triangles;
        if(g.slot<LCMeshMarqueeStart||g.slot>=LCMeshMarqueeStart+LCMarqueeFinishCount)continue;
        Sample *s=&best[detail][g.slot-LCMeshMarqueeStart];
        const uint32_t *idx=g.indices.bytes;
        for(NSUInteger i=0;i<triangles;i++){
            uint32_t a=idx[3*i],b=idx[3*i+1],c=idx[3*i+2];ReviewRequire(a<count&&b<count&&c<count,@"Invalid marquee indices");
            simd_float3 p={v[a*8],v[a*8+1],v[a*8+2]},q={v[b*8],v[b*8+1],v[b*8+2]},r={v[c*8],v[c*8+1],v[c*8+2]};
            float perimeter=simd_distance(p,q)+simd_distance(q,r)+simd_distance(r,p),area=.5f*simd_length(simd_cross(q-p,r-p));
            if(perimeter<=.01f)continue;float radius=2*area/perimeter;if(radius<=s->score)continue;
            s->score=radius;s->cell=cell;s->part=part;s->detail=detail;
            const uint32_t ids[]={a,b,c};for(unsigned k=0;k<3;k++){memcpy(s->vertices[k],v+8*ids[k],sizeof s->vertices[k]);s->color[k]=colors[ids[k]];}
        }
    }
}
static NSHashTable *PointerSet(void){return [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality|NSPointerFunctionsStrongMemory];}
static void Census(NSArray<SCNMaterial *> *base,NSArray<SCNMaterial *> *lit,uint64_t *counts,NSInteger detail){
    NSHashTable *all=PointerSet(),*used=PointerSet(),*allBase=PointerSet(),*usedBase=PointerSet();
    NSMutableSet *allTexts=[NSMutableSet set],*usedTexts=[NSMutableSet set];NSUInteger usedSlots=0;uint64_t total=0;
    for(NSUInteger slot=0;slot<lit.count;slot++){
        SCNMaterial *m=lit[slot];[all addObject:m];[allBase addObject:base[slot]];[allTexts addObject:m.shaderModifiers?:@{}];
        if(counts[slot]){usedSlots++;total+=counts[slot];[used addObject:m];[usedBase addObject:base[slot]];[usedTexts addObject:m.shaderModifiers?:@{}];}
    }
    NSUInteger copied=0,usedCopied=0;NSHashTable *known=PointerSet();
    for(NSUInteger slot=0;slot<lit.count;slot++){
        SCNMaterial *m=lit[slot];if([known containsObject:m])continue;[known addObject:m];
        if(m!=base[slot]){copied++;usedCopied+=[used containsObject:m];}
    }
    printf("CENSUS detail=%ld slots=%lu/%lu sourceIdentities=%lu/%lu shadedIdentities=%lu/%lu copiedIdentities=%lu/%lu appRecipeDictionaries=%lu/%lu triangles=%llu\n",(long)detail,(unsigned long)usedSlots,(unsigned long)lit.count,(unsigned long)usedBase.count,(unsigned long)allBase.count,(unsigned long)used.count,(unsigned long)all.count,(unsigned long)usedCopied,(unsigned long)copied,(unsigned long)usedTexts.count,(unsigned long)allTexts.count,(unsigned long long)total);
    for(unsigned finish=0;finish<LCMarqueeFinishCount;finish++)printf("MARQUEE detail=%ld finish=%u triangles=%llu\n",(long)detail,finish,(unsigned long long)counts[LCMeshMarqueeStart+finish]);
}
static simd_float3 Vec(float *p){return (simd_float3){p[0],p[1],p[2]};}
static SCNGeometry *Triangle(Sample *sample,SCNMaterial *material){
    LCMeshBatch *batch=[LCMeshBatch new];for(unsigned j=0;j<3;j++){float *v=sample->vertices[j];[batch vertex:Vec(v) normal:Vec(v+3) uv:(simd_float2){v[6],v[7]} color:sample->color[j]];}[batch triangle:0];return LCSceneMeshNode(batch.mesh,@[material]).geometry;
}
static void Capture(SCNRenderer *renderer,id<MTLCommandQueue> queue,FILE *out){
    enum {Edge=128}; MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float width:Edge height:Edge mipmapped:NO];d.usage=MTLTextureUsageRenderTarget;d.storageMode=MTLStorageModeShared;
    id<MTLTexture> tex=[renderer.device newTextureWithDescriptor:d];ReviewRequire(tex!=nil,@"No render target");
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];pass.colorAttachments[0].texture=tex;pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    id<MTLCommandBuffer> cb=[queue commandBuffer];[SCNTransaction flush];[renderer renderAtTime:0 viewport:CGRectMake(0,0,Edge,Edge) commandBuffer:cb passDescriptor:pass];[cb commit];[cb waitUntilCompleted];ReviewRequire(cb.status==MTLCommandBufferStatusCompleted,cb.error.localizedDescription?:@"Render failed");
    uint16_t pixels[Edge*Edge*4];[tex getBytes:pixels bytesPerRow:Edge*8 fromRegion:MTLRegionMake2D(0,0,Edge,Edge) mipmapLevel:0];double energy=0;for(unsigned i=0;i<Edge*Edge*4;i+=4)for(unsigned j=0;j<3;j++){__fp16 f;memcpy(&f,&pixels[i+j],2);energy+=(float)f;}ReviewRequire(energy>1,@"Actual marquee triangle blank");ReviewRequire(fwrite(pixels,1,sizeof pixels,out)==sizeof pixels,@"Write receipt failed");
}
int main(int argc,const char *argv[]){@autoreleasepool{
    ReviewRequire(argc==3,@"Expected ACTUAL_MAP_DIRECTORY OUTPUT_RGBA16F");
    LCCityMap *city=(LCCityMap *)ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]).city;
    NSArray<SCNMaterial *> *base=ReviewPalette(city),*lit=LCBuildingLightPalette(base,city);ReviewRequire(base.count==LCMeshMaterialCount()&&lit.count==base.count&&lit[LCMeshMarqueeStart]!=base[LCMeshMarqueeStart]&&[lit[LCMeshMarqueeStart].shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"treeShade"],@"Actual palette/canopy mismatch");
    // These are actual normal authored meshes across all canonical map cells
    // and LODs, not an assertion about dynamic damage/replacements/other maps.
    NSUInteger n=base.count;uint64_t *count=calloc(n*4,sizeof(uint64_t));ReviewRequire(count!=NULL,@"Census allocation failed");Sample best[3][3]={0};
    for(LCBuildingDetail level=LCBuildingDetailSkyline;level<=LCBuildingDetailClose;level++){
        uint64_t *row=count+level*n;
        for(NSInteger cell=0;cell<LCSurveyGridCount(city.grid);cell++)@autoreleasepool{
            NSError *err=nil;NSArray *plans=[city.architecture plansForKey:cell error:&err];ReviewRequire(plans!=nil,err.localizedDescription?:@"Cannot read surveyed plans");
            LCBuildingOutput *geometry=LCBuildingGenerateAtDetail(plans,level);
            CountMesh(geometry.shell,cell,level,0,n,row,best);CountMesh(geometry.upper,cell,level,1,n,row,best);CountMesh(geometry.street,cell,level,2,n,row,best);
        }
        Census(base,lit,row,level);for(NSUInteger i=0;i<n;i++)count[3*n+i]+=row[i];
    }
    Census(base,lit,count+3*n,-1);free(count);
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();ReviewRequire(device!=nil,@"No Metal");id<MTLCommandQueue> queue=[device newCommandQueue];
    SCNScene *scene=[SCNScene scene];SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];renderer.scene=scene;renderer.autoenablesDefaultLighting=NO;
    SCNNode *receiver=[SCNNode node],*camera=[SCNNode node],*ambient=[SCNNode node],*sun=[SCNNode node];camera.camera=[SCNCamera camera];camera.camera.usesOrthographicProjection=YES;camera.camera.zNear=.01;camera.camera.zFar=100;camera.camera.wantsHDR=NO;
    ambient.light=[SCNLight light];ambient.light.type=SCNLightTypeAmbient;sun.light=[SCNLight light];sun.light.type=SCNLightTypeDirectional;
    for(SCNNode *node in @[receiver,camera,ambient,sun])[scene.rootNode addChildNode:node];renderer.pointOfView=camera;
    FILE *out=fopen(argv[2],"wb");ReviewRequire(out!=NULL,@"Cannot write actual sample pixels");NSUInteger represented=0,captures=0;
    for(unsigned f=0;f<3;f++){
        BOOL any=NO;
        for(unsigned l=0;l<3;l++){
            Sample *sample=&best[l][f];if(sample->score<=.01f)continue;any=YES;
            receiver.geometry=Triangle(sample,lit[LCMeshMarqueeStart+f]);simd_float3 a=Vec(sample->vertices[0]),b=Vec(sample->vertices[1]),c=Vec(sample->vertices[2]);
            simd_float3 lengths={simd_distance(b,c),simd_distance(c,a),simd_distance(a,b)};simd_float3 center=(a*lengths.x+b*lengths.y+c*lengths.z)/(lengths.x+lengths.y+lengths.z);simd_float3 normal=simd_normalize(Vec(sample->vertices[0]+3));
            simd_float3 up=fabsf(normal.y)>.9f?(simd_float3){0,0,1}:(simd_float3){0,1,0};camera.simdPosition=center+normal*2.f;[camera simdLookAt:center up:up localFront:(simd_float3){0,0,-1}];camera.camera.orthographicScale=sample->score;sun.simdTransform=camera.simdTransform;
            for(unsigned mode=0;mode<2;mode++){ambient.light.intensity=mode?340:170;sun.light.intensity=mode?0:540;Capture(renderer,queue,out);captures++;}
            printf("REAL_SAMPLE finish=%u detail=%u cell=%ld part=%ld inradius=%.6f\n",f,l,(long)sample->cell,(long)sample->part,sample->score);
        }
        represented+=any;
    }
    fclose(out);printf("REAL_SAMPLE %lu/%d authored finishes represented, %lu native RGBA16F captures\n",(unsigned long)represented,LCMarqueeFinishCount,(unsigned long)captures);
    ReviewRequire(represented==LCMarqueeFinishCount,@"Cannot claim all actual authored finishes were rendered in this canonical map");return 0;
}}
