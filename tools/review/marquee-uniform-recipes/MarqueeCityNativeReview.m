// Actual canonical Harbor world/renderer. Only the single shared factory is
// swapped in an ephemeral workflow checkout; no alternate renderer, camera-
// locked fill, disabled actors, reduced environment, or fake material picks.
#import "Review.h"
#import "../../../tools/review/marquee-uniform-recipes/Observe.h"
#import <mach/mach.h>
#import <malloc/malloc.h>
#import <QuartzCore/QuartzCore.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

enum {Width=960,Height=540,Finishes=3,Options=5};
typedef struct {BOOL found;NSInteger cell,building,wall;simd_float2 along,outward,wallOrigin;LCFacadeRect rect;float depth;simd_float3 eye,aim,targets[8];NSUInteger targetCount;NSInteger seed;} Site;
static void Receipt(NSString *phase,id<MTLDevice> device,BOOL trace){
    if(trace){ObserveReceipt(phase.UTF8String);return;}
    task_vm_info_data_t vm={0};mach_msg_type_number_t n=TASK_VM_INFO_COUNT;ReviewRequire(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)==KERN_SUCCESS,@"Task memory unavailable");
    malloc_statistics_t s={0};malloc_zone_statistics(NULL,&s);
    printf("MEM %s physical=%llu resident=%llu liveHeap=%zu liveBlocks=%u gpuAllocated=%lu\n",phase.UTF8String,(unsigned long long)vm.phys_footprint,(unsigned long long)vm.resident_size,s.size_in_use,s.blocks_in_use,(unsigned long)device.currentAllocatedSize);
}
static void BottomTargets(LCRegionalBuilding *plan,LCPlateSign sign,Site *site){
    // Candidate points come from the actual final native CPU render packet,
    // not from the photo's projected bounds. The composed scene must later
    // ray-hit that same physical painted underside at a matching location.
    LCBuildingOutput *out=LCBuildingGenerateAtDetail(@[plan],LCBuildingDetailClose);
    LCMesh *mesh=out.upper;if(!mesh)return;const float *v=mesh.vertices.bytes;NSUInteger count=mesh.vertices.length/LCMeshStride;
    for(LCMeshGroup *g in mesh.groups){
        if(g.slot!=sign.paint)continue;
        ReviewRequire(g.indices.length%(3*sizeof(uint32_t))==0,@"Unexpected real marquee index format");const uint32_t *ids=g.indices.bytes;
        for(NSUInteger i=0;i<g.indices.length/sizeof(*ids)&&site->targetCount<8;i+=3){
            simd_float3 p[3];BOOL bottom=YES;
            for(unsigned j=0;j<3;j++){uint32_t index=ids[i+j];ReviewRequire(index<count,@"Invalid real marquee index");const float *a=v+index*8;p[j]=(simd_float3){a[0],a[1],a[2]};bottom&=a[4]<-.6f;}
            if(!bottom)continue;simd_float3 middle=(p[0]+p[1]+p[2])/3.f;simd_float2 relative=middle.xz-site->wallOrigin;
            float x=simd_dot(relative,site->along),z=simd_dot(relative,site->outward);
            if(fabsf(middle.y-site->rect.b)>.045f||x<site->rect.l-.03f||x>site->rect.r+.03f||z<-.20f||z>site->depth+.20f)continue;
            site->targets[site->targetCount++]=middle;
            if(site->targetCount<8)site->targets[site->targetCount++]=p[0]*.2f+p[1]*.4f+p[2]*.4f;
        }
    }
}
static void FindOptions(LCCityMap *city,Site choices[Finishes][Options],NSUInteger counts[Finishes]){
    NSUInteger found=0;
    for(NSInteger cell=0;cell<LCSurveyGridCount(city.grid)&&found<Finishes*Options;cell++)@autoreleasepool{
        NSError *err=nil;NSArray<LCRegionalBuilding *> *plans=[city.architecture plansForKey:cell error:&err];ReviewRequire(plans!=nil,err.localizedDescription?:@"Cannot read actual building plans");
        for(NSUInteger k=0;k<plans.count&&found<Finishes*Options;k++){
            LCRegionalBuilding *plan=plans[k];
            for(NSUInteger j=0;j<plan.walls.count&&found<Finishes*Options;j++){
                LCBuildingWall *w=plan.walls[j];if(!w.streetFront||![w hasBase:plan])continue;
                simd_float2 outward={w.along.y,-w.along.x};float projection=LCStreetProjection(plan,w);simd_float2 origin=w.start+outward*projection;
                NSData *data=LCStreetTiles(plan,w);const LCStreetTile *tiles=data.bytes;
                for(NSUInteger i=0;i<data.length/sizeof(*tiles)&&found<Finishes*Options;i++){
                    LCPlateSign sign=tiles[i].marquee;NSInteger finish=sign.paint-LCMeshMarqueeStart;
                    if(finish<0||finish>=Finishes||counts[finish]>=Options||sign.depth<.075f||LCFacadeRectWidth(sign.rect)<1.2f||LCFacadeRectHeight(sign.rect)<.15f||simd_length_squared(sign.miter)>.00001f)continue;
                    BOOL sameCell=NO;for(NSUInteger q=0;q<counts[finish];q++)sameCell|=choices[finish][q].cell==cell;if(sameCell)continue;
                    LCFacadeRect rect=sign.rect;simd_float2 center=origin+w.along*((rect.l+rect.r)*.5f)+outward*sign.depth;float y=(rect.b+rect.t)*.5f;
                    for(int step=0;step<6;step++){
                        // Oblique human-height legal sidewalk view. Looking below
                        // the front sheet ensures the actual painted underside is visible.
                        float side=(step%2==0?1.f:-1.f)*(1.2f+.25f*(step/2));
                        simd_float2 p=center+outward*(4.2f+1.4f*(step/2))+w.along*side;
                        if(![city contains:p margin:0])continue;
                        float ey=[city bed:p]+1.85f;
                        if(ey>=rect.b-.18f||[city blocks:p radius:.4f altitude:ey travelHeight:nil])continue;
                        BOOL clear=YES;
                        for(float f=.08f;f<=.82f;f+=.08f)if([city blocks:simd_mix(p,center,(simd_float2){f,f}) radius:.13f altitude:ey+(y-ey)*f travelHeight:nil]){clear=NO;break;}
                        if(!clear)continue;
                        Site candidate={.found=YES,.cell=cell,.building=(NSInteger)k,.wall=(NSInteger)j,.along=w.along,.outward=outward,.wallOrigin=origin,.rect=rect,.depth=sign.depth,.eye={p.x,ey,p.y},.aim={center.x,y-.25f,center.y},.seed=plan.seed};
                        BottomTargets(plan,sign,&candidate);if(!candidate.targetCount)break;
                        choices[finish][counts[finish]++]=candidate;found++;break;
                    }
                }
            }
        }
    }
    for(unsigned f=0;f<Finishes;f++){printf("CAMERA_OPTIONS finish=%u count=%lu\n",f,(unsigned long)counts[f]);ReviewRequire(counts[f]>0,@"All actual authored finishes must have legal surveyed candidates");}
}
static BOOL IsMarquee(SCNMaterial *m){return [m.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"float grain = dot(_surface.multiply.rgb"];}
static NSInteger Finish(SCNMaterial *m){
    NSString *s=m.shaderModifiers[SCNShaderModifierEntryPointSurface];if(!IsMarquee(m))return -1;
    static const float pairs[Finishes][2]={{.94f,.65f},{.12f,1.58f},{.42f,6.f}};
    if([s containsString:@"lcGrainBase"]){
        NSNumber *b=[m valueForKey:@"lcGrainBase"],*c=[m valueForKey:@"lcGrainContrast"];
        for(NSInteger f=0;f<Finishes;f++)if(b&&c&&b.floatValue==pairs[f][0]&&c.floatValue==pairs[f][1])return f;
    }else{
        for(NSInteger f=0;f<Finishes;f++)if([s containsString:[NSString stringWithFormat:@"clamp(%f + %f * grain",pairs[f][0],pairs[f][1]]])return f;
    }
    return -1;
}
static BOOL ReadNativeVertex(SCNGeometrySource *source,uint32_t index,simd_float3 *out){
    if(!source.floatComponents||source.bytesPerComponent!=4||source.componentsPerVector<3||index>=source.vectorCount||!source.data)return NO;
    size_t off=source.dataOffset+index*source.dataStride;if(off+3*sizeof(float)>source.data.length)return NO;
    float p[3];memcpy(p,(const uint8_t *)source.data.bytes+off,sizeof p);*out=(simd_float3){p[0],p[1],p[2]};return YES;
}
static BOOL ReadNativeIndex(SCNGeometryElement *e,NSUInteger i,uint32_t *out){
    NSUInteger width=e.bytesPerIndex,off=i*width;if(!e.data||off+width>e.data.length||!(width==1||width==2||width==4))return NO;
    uint32_t n=0;memcpy(&n,(const uint8_t *)e.data.bytes+off,width);*out=n;return YES;
}
static BOOL FindPick(SCNRenderer *r,Site site,NSInteger finish){
    // Use real currently mounted native painted triangles, not just projected
    // CPU source candidates. A single projected underside can be hidden by a
    // front beam/terrain/another object; an actual nearest visible triangle
    // in the unchanged legal camera is a valid witness on any painted face.
    NSMutableArray<NSDictionary *> *candidates=[NSMutableArray array];
    [r.scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *node,BOOL *stop){
        if(node.hidden||!node.geometry)return;SCNGeometry *g=node.geometry;
        NSArray<SCNMaterial *> *materials=g.materials;if(!materials.count)return;
        SCNGeometrySource *vertices=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        if(!vertices.data)return;
        for(NSUInteger e=0;e<g.geometryElementCount;e++){
            SCNMaterial *m=materials[e%materials.count];if(Finish(m)!=finish||![m.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"treeShade"])continue;
            SCNGeometryElement *element=[g geometryElementAtIndex:e];if(element.primitiveType!=SCNGeometryPrimitiveTypeTriangles)continue;
            for(NSUInteger face=0;face<element.primitiveCount;face++){
                simd_float3 p[3];BOOL available=YES;
                for(unsigned j=0;j<3;j++){uint32_t index;if(!ReadNativeIndex(element,face*3+j,&index)||!ReadNativeVertex(vertices,index,&p[j])){available=NO;break;}p[j]=SCNVector3ToFloat3([node convertPosition:SCNVector3FromFloat3(p[j]) toNode:nil]);}
                if(!available)continue;simd_float3 middle=(p[0]+p[1]+p[2])/3.f;float score=simd_distance_squared(middle,site.aim);
                if(score>64.f)continue;simd_float3 normal=simd_cross(p[1]-p[0],p[2]-p[0]);if(simd_length_squared(normal)<1e-10f)continue;normal=simd_normalize(normal);
                // No override of hit-test backface or depth behavior. The
                // actual closest native ray below is the final authority.
                if(fabsf(simd_dot(normal,simd_normalize(site.eye-middle)))<.03f)continue;
                [candidates addObject:@{@"node":node,@"element":@(e),@"face":@(face),@"p":[NSValue valueWithSCNVector3:SCNVector3FromFloat3(middle)],@"score":@(score),@"x":@(middle.x),@"y":@(middle.y),@"z":@(middle.z)}];
            }
        }
    }];
    [candidates sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"score" ascending:YES],[NSSortDescriptor sortDescriptorWithKey:@"x" ascending:YES],[NSSortDescriptor sortDescriptorWithKey:@"y" ascending:YES],[NSSortDescriptor sortDescriptorWithKey:@"z" ascending:YES],[NSSortDescriptor sortDescriptorWithKey:@"element" ascending:YES],[NSSortDescriptor sortDescriptorWithKey:@"face" ascending:YES]]];
    NSUInteger noHit=0,wrongMaterial=0,wrongLocation=0,outside=0,examined=0;
    for(NSDictionary *candidate in candidates){
        SCNNode *expected=candidate[@"node"];NSUInteger materialIndex=[candidate[@"element"] unsignedIntegerValue];simd_float3 target=SCNVector3ToFloat3([candidate[@"p"] SCNVector3Value]);
        simd_float3 direction=simd_normalize(target-site.eye),end=target+direction*.10f;examined++;
        NSArray<SCNHitTestResult *> *hits=[r.scene.rootNode hitTestWithSegmentFromPoint:SCNVector3FromFloat3(site.eye) toPoint:SCNVector3FromFloat3(end) options:@{SCNHitTestOptionSearchMode:@(SCNHitTestSearchModeClosest),SCNHitTestIgnoreHiddenNodesKey:@YES}];
        SCNHitTestResult *hit=hits.firstObject;if(!hit){noHit++;continue;}
        NSArray<SCNMaterial *> *materials=hit.node.geometry.materials;SCNMaterial *m=materials.count?materials[hit.geometryIndex%materials.count]:nil;
        simd_float3 p=SCNVector3ToFloat3(hit.worldCoordinates),normal=SCNVector3ToFloat3(hit.worldNormal);
        if(hit.node!=expected||hit.geometryIndex!=materialIndex||Finish(m)!=finish||![m.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"treeShade"]){
            wrongMaterial++;if(wrongMaterial<=3)printf("PICK_DIAG finish=%ld expected=%s element=%lu hit=%s element=%ld actualFinish=%ld target=%.4f,%.4f,%.4f hit=%.4f,%.4f,%.4f\n",(long)finish,expected.name.UTF8String?:"",(unsigned long)materialIndex,hit.node.name.UTF8String?:"",(long)hit.geometryIndex,(long)Finish(m),target.x,target.y,target.z,p.x,p.y,p.z);continue;
        }
        if(simd_distance(p,target)>.05f){wrongLocation++;continue;}
        SCNVector3 screen=[r projectPoint:hit.worldCoordinates];if(screen.z<=0||screen.z>=1||screen.x<2||screen.y<2||screen.x>=Width-2||screen.y>=Height-2){outside++;continue;}
        CGPoint uv=[hit textureCoordinatesWithMappingChannel:0];
        printf("PICK finish=%ld cell=%ld geometry=%ld face=%ld world=%.7f,%.7f,%.7f normal=%.7f,%.7f,%.7f uv=%.7f,%.7f screen=%.5f,%.5f\n",(long)finish,(long)site.cell,(long)hit.geometryIndex,(long)hit.faceIndex,p.x,p.y,p.z,normal.x,normal.y,normal.z,uv.x,uv.y,screen.x,screen.y);return YES;
    }
    printf("PICK_FAIL finish=%ld actualMountedPaintTriangles=%lu examined=%lu noHit=%lu wrongMaterial=%lu wrongLocation=%lu outsideViewport=%lu\n",(long)finish,(unsigned long)candidates.count,(unsigned long)examined,(unsigned long)noHit,(unsigned long)wrongMaterial,(unsigned long)wrongLocation,(unsigned long)outside);return NO;
}
static uint64_t Hash(uint64_t h,const void *p,NSUInteger n){const uint8_t *b=p;for(NSUInteger i=0;i<n;++i)h=(h^b[i])*UINT64_C(1099511628211);return h;}
static uint64_t Value(uint64_t h,uint64_t n){return Hash(h,&n,sizeof n);}
static uint64_t Float(uint64_t h,float n){return Hash(h,&n,sizeof n);}
static uint64_t Data(uint64_t h,NSData *d){h=Value(h,d!=nil);return Hash(Value(h,d.length),d.bytes,d.length);}
static uint64_t Text(uint64_t h,NSString *s){return Data(h,[s dataUsingEncoding:NSUTF8StringEncoding]);}
static uint64_t Geometry(SCNGeometry *g,NSMapTable *memo){
    if(!g)return 0;NSNumber *saved=[memo objectForKey:g];if(saved)return saved.unsignedLongLongValue;
    uint64_t h=UINT64_C(14695981039346656037);h=Value(h,g.geometryElementCount);
    for(NSString *semantic in @[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal,SCNGeometrySourceSemanticTexcoord,SCNGeometrySourceSemanticColor,SCNGeometrySourceSemanticTangent]){
        NSArray<SCNGeometrySource *> *sources=[g geometrySourcesForSemantic:semantic];h=Value(h,sources.count);
        for(SCNGeometrySource *s in sources){h=Text(h,s.semantic);h=Value(Value(Value(Value(Value(h,s.vectorCount),s.dataStride),s.dataOffset),s.componentsPerVector),s.bytesPerComponent);h=Data(h,s.data);}
    }
    for(SCNGeometryElement *e in g.geometryElements){h=Value(Value(Value(h,e.primitiveCount),e.primitiveType),e.bytesPerIndex);h=Data(h,e.data);}
    for(SCNMaterial *m in g.materials){
        h=Text(Text(h,m.name),m.lightingModelName);h=Float(Float(Float(h,m.transparency),m.diffuse.intensity),m.emission.intensity);h=Value(Value(Value(h,m.doubleSided),m.writesToDepthBuffer),m.blendMode);
        SCNMatrix4 x=m.multiply.contentsTransform;h=Hash(h,&x,sizeof x);
        NSDictionary *mods=m.shaderModifiers;
        for(NSString *key in [mods.allKeys sortedArrayUsingSelector:@selector(compare:)]){
            h=Text(h,key);
            if([key isEqual:SCNShaderModifierEntryPointSurface]&&IsMarquee(m)){NSInteger f=Finish(m);ReviewRequire(f>=0,@"Unknown physical finish role");h=Value(h,f);h=Value(h,[mods[key] containsString:@"treeShade"]);}
            else h=Text(h,mods[key]);
        }
    }
    for(SCNLevelOfDetail *lod in g.levelsOfDetail){h=Float(h,lod.worldSpaceDistance);h=Value(h,Geometry(lod.geometry,memo));}
    [memo setObject:@(h) forKey:g];return h;
}
static void SceneReceipt(SCNScene *scene,NSInteger site){@autoreleasepool{
    NSMapTable *memo=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality|NSPointerFunctionsStrongMemory valueOptions:NSPointerFunctionsStrongMemory];
    NSHashTable *materials=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality|NSPointerFunctionsStrongMemory];
    NSMutableSet *recipes=[NSMutableSet set],*marqueeRecipes=[NSMutableSet set];NSMutableArray<NSNumber *> *nodes=[NSMutableArray array];unsigned long count[Finishes]={0};
    [scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
        uint64_t h=UINT64_C(14695981039346656037);h=Text(h,n.name);simd_float4x4 transform=n.simdWorldTransform;h=Hash(h,&transform,sizeof transform);h=Value(Value(Value(h,n.hidden),n.castsShadow),n.renderingOrder);h=Value(h,Geometry(n.geometry,memo));
        for(SCNMaterial *m in n.geometry.materials){[materials addObject:m];[recipes addObject:m.shaderModifiers?:@{}];if(IsMarquee(m))[marqueeRecipes addObject:m.shaderModifiers];}
        [nodes addObject:@(h)];
    }];
    for(SCNMaterial *m in materials){NSInteger f=Finish(m);if(f>=0)count[f]++;}
    uint64_t digest=UINT64_C(14695981039346656037);for(NSNumber *n in [nodes sortedArrayUsingSelector:@selector(compare:)])digest=Value(digest,n.unsignedLongLongValue);
    printf("STATE site=%ld nodes=%lu distinctGeometry=%lu digest=%016llx materials=%lu appRecipes=%lu marqueeRecipes=%lu marqueeIdentities=%lu,%lu,%lu\n",(long)site,(unsigned long)nodes.count,(unsigned long)memo.count,(unsigned long long)digest,(unsigned long)materials.count,(unsigned long)recipes.count,(unsigned long)marqueeRecipes.count,count[0],count[1],count[2]);
}}
static void Draw(SCNRenderer *r,id<MTLCommandQueue> queue,MTLRenderPassDescriptor *pass,double time){
    id<MTLCommandBuffer> cb=[queue commandBuffer];[SCNTransaction flush];[r renderAtTime:time viewport:CGRectMake(0,0,Width,Height) commandBuffer:cb passDescriptor:pass];[cb commit];[cb waitUntilCompleted];ReviewRequire(cb.status==MTLCommandBufferStatusCompleted,cb.error.localizedDescription?:@"Actual native city draw failed");
}
static void WriteFrame(id<MTLTexture> tex,NSString *output,NSString *label,NSInteger site){@autoreleasepool{
    NSMutableData *raw=[NSMutableData dataWithLength:Width*Height*4];[tex getBytes:raw.mutableBytes bytesPerRow:Width*4 fromRegion:MTLRegionMake2D(0,0,Width,Height) mipmapLevel:0];
    const uint32_t *pixels=raw.bytes;NSUInteger distinct=0;for(NSUInteger i=1;i<Width*Height;i++)distinct+=((pixels[i]^pixels[0])&0xffffff)!=0;
    ReviewRequire(distinct>Width*Height*.1,@"Actual whole-city framebuffer blank");
    NSString *path=[output stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-site%ld.bgra",label,(long)site]];ReviewRequire([raw writeToFile:path atomically:YES],@"Cannot write actual frame bytes");
}}
static void Mount(HWorld *world,HRenderer *view,WorldScene *owner,SCNNode *pose,Site site){
    CGSize viewport=CGSizeMake(Width,Height);pose.simdPosition=site.eye;[pose simdLookAt:site.aim up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];simd_float4x4 transform=pose.simdTransform;
    world.player.position=site.eye.xz;world.photoMode=YES;
    for(unsigned tick=0;tick<20;tick++)[world tick:(HarborInput){0} dt:1.f/60 aspect:(float)Width/Height];
    BOOL ready=NO;
    for(unsigned wait=0;wait<1200;wait++)@autoreleasepool{
        [view publishWorld:world dt:0 viewport:viewport cameraPose:&transform];LCCityScenery *scenery=(LCCityScenery *)owner.renderer;
        if(scenery.buildingsReady){[(NSOperationQueue *)[scenery valueForKey:@"streetQueue"] waitUntilAllOperationsAreFinished];ready=YES;break;}usleep(3000);
    }
    ReviewRequire(ready,@"Actual city streaming failed to settle");for(unsigned settle=0;settle<3;settle++)[view publishWorld:world dt:0 viewport:viewport cameraPose:&transform];
}
int main(int argc,const char *argv[]){@autoreleasepool{
    ReviewRequire(argc==4||argc==5,@"MAP OUTPUT LABEL [trace]");BOOL trace=argc==5&&!strcmp(argv[4],"trace");
    NSString *label=@(argv[3]),*output=@(argv[2]);BOOL discover=[label isEqual:@"discover"];ReviewRequire(!discover||!trace,@"Discovery is not a measurement");[NSApplication sharedApplication];setvbuf(stdout,NULL,_IONBF,0);
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();ReviewRequire(device!=nil,@"Metal unavailable");if(trace)ObserveDeviceCreations(device);
    printf("RUN %s trace=%d device=%s fixedHour=%s fixedWeather=%s\n",label.UTF8String,trace,device.name.UTF8String,[NSProcessInfo.processInfo.environment[@"HARBOR_FIXED_HOUR"] UTF8String],[NSProcessInfo.processInfo.environment[@"HARBOR_FIXED_WEATHER"] UTF8String]);
    id<MTLCommandQueue> queue=[device newCommandQueue];MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:Width height:Height mipmapped:NO];d.usage=MTLTextureUsageRenderTarget;d.storageMode=MTLStorageModeShared;
    id<MTLTexture> target=[device newTextureWithDescriptor:d];ReviewRequire(queue&&target,@"No actual render target");
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];pass.colorAttachments[0].texture=target;pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;Receipt(@"empty",device,trace);
    SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];ReviewRequire(r!=nil,@"No native renderer");r.playing=YES;BOOL allPicks=YES;
    @autoreleasepool{
        HWorld *world=ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);LCCityMap *city=(LCCityMap *)world.city;Site sites[Finishes]={0};
        NSString *manifest=[output stringByAppendingPathComponent:@"actual-visible-cameras.bin"];
        if(!discover){NSData *d=[NSData dataWithContentsOfFile:manifest];ReviewRequire(d.length==sizeof sites,@"Missing genuine preflight camera manifest");memcpy(sites,d.bytes,sizeof sites);
            for(unsigned f=0;f<Finishes;f++)ReviewRequire(sites[f].found&&[city contains:sites[f].eye.xz margin:0]&&![city blocks:sites[f].eye.xz radius:.4 altitude:sites[f].eye.y travelHeight:nil],@"Preflight selected camera is no longer legal");
        }
        Receipt(@"world-loaded",device,trace);WorldScene *owner=nil;HRenderer *view=ReviewRenderer(world,&owner);r.scene=view.scene;r.pointOfView=view.camera;SCNNode *pose=[SCNNode node];world.photoMode=YES;
        if(discover){
            // Single fresh baseline preflight, excluded from every memory and
            // pixel comparison. Choose only a camera with a genuine nearest
            // ray hit on actual mounted copied painted fascia (any of up to
            // five deterministic, legal different-cell authored choices).
            Site choices[Finishes][Options]={0};NSUInteger counts[Finishes]={0};@autoreleasepool{FindOptions(city,choices,counts);}
            for(unsigned f=0;f<Finishes;f++){
                for(NSUInteger k=0;k<counts[f];k++)@autoreleasepool{
                    Site candidate=choices[f][k];Mount(world,view,owner,pose,candidate);for(unsigned n=0;n<3;n++)Draw(r,queue,pass,world.elapsed);
                    printf("DISCOVERY_ATTEMPT finish=%u choice=%lu cell=%ld eye=%.4f,%.4f,%.4f\n",f,(unsigned long)k,(long)candidate.cell,candidate.eye.x,candidate.eye.y,candidate.eye.z);
                    if(FindPick(r,candidate,f)){sites[f]=candidate;break;}
                }
                ReviewRequire(sites[f].found,@"No genuine visible native painted fascia camera in preflight options");
            }
            ReviewRequire([[NSData dataWithBytes:sites length:sizeof sites] writeToFile:manifest atomically:YES],@"Cannot write exact selected camera manifest");
            printf("DISCOVERY PASS selected all three genuine native cameras, excluded from measurement\n");r.scene=nil;r.pointOfView=nil;return 0;
        }
        for(NSInteger site=0;site<Finishes;site++)@autoreleasepool{
            Site s=sites[site];Mount(world,view,owner,pose,s);
            printf("SITE finish=%ld cell=%ld building=%ld wall=%ld seed=%ld eye=%.7f,%.7f,%.7f aim=%.7f,%.7f,%.7f elapsed=%.7f NPCs=%lu cars=%lu\n",(long)site,(long)s.cell,(long)s.building,(long)s.wall,(long)s.seed,s.eye.x,s.eye.y,s.eye.z,s.aim.x,s.aim.y,s.aim.z,world.elapsed,(unsigned long)world.npcs.count,(unsigned long)world.cars.count);
            Receipt([NSString stringWithFormat:@"site%ld-ready",(long)site],device,trace);
            double start=CACurrentMediaTime();Draw(r,queue,pass,world.elapsed);printf("FIRST site=%ld wallMs=%.5f\n",(long)site,(CACurrentMediaTime()-start)*1000);Receipt([NSString stringWithFormat:@"site%ld-first",(long)site],device,trace);
            double steady=0;for(unsigned f=0;f<8;f++)@autoreleasepool{double before=CACurrentMediaTime();Draw(r,queue,pass,world.elapsed);steady+=CACurrentMediaTime()-before;}
            printf("STEADY site=%ld meanWallMs=%.5f\n",(long)site,steady*1000/8);Receipt([NSString stringWithFormat:@"site%ld-steady",(long)site],device,trace);
            // Pick and digest after resource measurement (native hit testing may
            // create its own search/cache). Same real frozen view/time across runs.
            SceneReceipt(view.scene,site);if(!trace)WriteFrame(target,output,label,site);allPicks=FindPick(r,s,site)&&allPicks;
        }
        r.pointOfView=nil;r.scene=nil;
    }
    [SCNTransaction flush];[[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];Receipt(@"scene-released",device,trace);r=nil;[SCNTransaction flush];[[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];Receipt(@"renderer-released",device,trace);
    ReviewRequire(allPicks,@"At least one actual visible native painted fascia ray-pick failed; no promotion");return 0;
}}
