#import "Review.h"
#import <stdlib.h>

// Render unchanged packed city triangles using the actual palette, canonical
// landcover, real geometry/samplers and ordinary SceneKit Metal lighting.
// This produces an exact per-slot linear HDR comparison across two builds.
enum { Edge=128 };
typedef struct {
    float vertex[3][8];
    simd_float4 color[3];
    float score;
    NSInteger cell;
} Sample;
static void Choose(LCMesh *mesh,NSInteger cell,NSArray *slots,Sample *chosen) {
    if(!mesh) return;
    const float *v=mesh.vertices.bytes;
    const simd_float4 *color=mesh.colors.bytes;
    for(LCMeshGroup *g in mesh.groups) {
        NSUInteger k=[slots indexOfObject:@(g.slot)];
        if(k==NSNotFound)continue;
        MeshIndexSpan idx=g.indexSpan;
        for(NSUInteger i=0;i<idx.count;i+=3) {
            uint32_t a=MeshIndexAt(idx,i),b=MeshIndexAt(idx,i+1),c=MeshIndexAt(idx,i+2);
            simd_float2 p={v[a*8],v[a*8+2]},q={v[b*8],v[b*8+2]},r={v[c*8],v[c*8+2]};
            simd_float2 u=q-p,w=r-p;
            float area=fabsf(u.x*w.y-u.y*w.x)*.5f;
            float perim=simd_distance(p,q)+simd_distance(q,r)+simd_distance(r,p);
            if(perim<=.01f)continue;
            float radius=2*area/perim;
            if(radius<=chosen[k].score)continue;
            Sample *sample=&chosen[k];
            sample->score=radius;sample->cell=cell;
            uint32_t indices[3]={a,b,c};
            for(int j=0;j<3;++j) {
                memcpy(sample->vertex[j],v+indices[j]*8,sizeof(sample->vertex[j]));
                sample->color[j]=color[indices[j]];
            }
        }
    }
}
static simd_float3 Position(float *v) {return (simd_float3){v[0],v[1],v[2]};}
static SCNGeometry *Triangle(Sample *sample,SCNMaterial *material) {
    LCMeshBatch *batch=[LCMeshBatch new];
    for(int j=0;j<3;++j) {
        float *v=sample->vertex[j];
        [batch vertex:Position(v) normal:Position(v+3) uv:(simd_float2){v[6],v[7]} color:sample->color[j]];
    }
    [batch triangle:0];
    return LCSceneMeshNode(batch.mesh,@[material]).geometry;
}
static void Capture(SCNRenderer *renderer,id<MTLCommandQueue> queue,FILE *out) {
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float width:Edge height:Edge mipmapped:NO];
    desc.usage=MTLTextureUsageRenderTarget;desc.storageMode=MTLStorageModeShared;
    id<MTLTexture> tex=[renderer.device newTextureWithDescriptor:desc];
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=tex;pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    id<MTLCommandBuffer> command=[queue commandBuffer];
    [SCNTransaction flush];
    [renderer renderAtTime:0 viewport:CGRectMake(0,0,Edge,Edge) commandBuffer:command passDescriptor:pass];
    [command commit];[command waitUntilCompleted];
    ReviewRequire(command.status==MTLCommandBufferStatusCompleted,command.error.localizedDescription?:@"Metal draw failed");
    uint16_t pixels[Edge*Edge*4];
    [tex getBytes:pixels bytesPerRow:Edge*8 fromRegion:MTLRegionMake2D(0,0,Edge,Edge) mipmapLevel:0];
    double energy=0;
    for(NSUInteger i=0;i<Edge*Edge*4;i+=4)for(int j=0;j<3;++j) {
        __fp16 channel;memcpy(&channel,&pixels[i+j],2);energy+=(float)channel;
    }
    ReviewRequire(energy>1,@"Actual material produced blank RGB");
    ReviewRequire(fwrite(pixels,1,sizeof(pixels),out)==sizeof(pixels),@"Cannot write pixel comparison");
}
int main(int argc,const char *argv[]){@autoreleasepool {
    if(argc!=3)return 2;
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    ReviewRequire(device!=nil,@"No native Metal device");
    LCCityMap *city=(LCCityMap *)ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]).city;
    NSMutableArray *ground=[ReviewPalette(city) mutableCopy];
    NSArray *slots=@[@0,@1,@2,@9,@10,@(LCMeshYellowPaint),@(LCMeshAsphaltLot),@(LCMeshNaturalWalk),@(LCMeshLawn),@(LCMeshBikeLane)];
    LCVehicleOcclusion *mobile=[LCVehicleOcclusion new];
    [mobile bind:ground slots:slots];[mobile update:NSData.data];
    Sample chosen[10]={0};
    for(NSInteger cell=0;cell<LCSurveyGridCount(city.grid);++cell)@autoreleasepool {
        for(int detail=0;detail<=1;++detail) {
            NSError *err=nil;LCMesh *mesh=[city terrainMesh:cell detail:detail error:&err];
            ReviewRequire(err==nil,err.localizedDescription?:@"Could not stream terrain");Choose(mesh,cell,slots,chosen);
        }
    }
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];
    SCNScene *scene=[SCNScene scene];renderer.scene=scene;renderer.autoenablesDefaultLighting=NO;
    SCNNode *camera=[SCNNode node];camera.camera=[SCNCamera camera];
    camera.camera.usesOrthographicProjection=YES;camera.camera.zNear=.01;camera.camera.zFar=150;
    camera.eulerAngles=SCNVector3Make(-M_PI_2,0,0);
    renderer.pointOfView=camera;[scene.rootNode addChildNode:camera];
    SCNNode *ambient=[SCNNode node],*sun=[SCNNode node],*receiver=[SCNNode node];
    ambient.light=[SCNLight light];ambient.light.type=SCNLightTypeAmbient;
    sun.light=[SCNLight light];sun.light.type=SCNLightTypeDirectional;sun.eulerAngles=SCNVector3Make(-M_PI_2,0,0);
    [scene.rootNode addChildNode:ambient];[scene.rootNode addChildNode:sun];[scene.rootNode addChildNode:receiver];
    id<MTLCommandQueue> queue=[device newCommandQueue];FILE *out=fopen(argv[2],"wb");ReviewRequire(out!=NULL,@"Cannot open pixel receipt");
    NSMutableSet *sources=[NSMutableSet set];
    NSUInteger captures=0;
    for(NSUInteger i=0;i<slots.count;++i) {
        // Some authored maps have no bike lanes. Still qualify the exact
        // recipe binding in RoadMaterialRecipes; never fake a city surface.
        Sample *s=&chosen[i];NSInteger slot=[slots[i] integerValue];
        if(s->score<=.01f){printf("slot %ld has no actual triangle\n",(long)slot);continue;}
        SCNMaterial *material=ground[slot];
        [sources addObject:material.shaderModifiers];
        receiver.geometry=Triangle(s,material);
        simd_float3 a=Position(s->vertex[0]),b=Position(s->vertex[1]),c=Position(s->vertex[2]);
        simd_float2 lengths={simd_distance(b.xz,c.xz),simd_distance(c.xz,a.xz)};
        float length=simd_distance(a.xz,b.xz),perim=lengths.x+lengths.y+length;
        simd_float3 center=(a*lengths.x+b*lengths.y+c*length)/perim;
        camera.simdPosition=center+(simd_float3){0,45,0};camera.camera.orthographicScale=s->score;
        for(int mode=0;mode<2;++mode) {
            ambient.light.intensity=mode?340:170;sun.light.intensity=mode?.001:540;
            Capture(renderer,queue,out);captures++;
        }
        printf("slot=%ld cell=%ld radius=%.4f native sampled triangle %lu\n",(long)slot,(long)s->cell,s->score,(unsigned long)(captures/2));fflush(stdout);
    }
    fclose(out);
    // Missing recipe classes are disclosed. Six real unique road/land
    // material slots must be covered, not just a synthetic blank surface.
    ReviewRequire(captures>=12,@"Insufficient canonical road/land render coverage");
    printf("captures=%lu shader-modifier-signatures=%lu (app recipes, not Metal pipeline states)\n",(unsigned long)captures,(unsigned long)sources.count);
    return 0;
}}
