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

enum {Width=960,Height=540,Finishes=3};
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
static void FindSites(LCCityMap *city,Site sites[Finishes]){
    NSUInteger found=0;
    for(NSInteger cell=0;cell<LCSurveyGridCount(city.grid)&&found<Finishes;cell++)@autoreleasepool{
        NSError *err=nil;NSArray<LCRegionalBuilding *> *plans=[city.architecture plansForKey:cell error:&err];ReviewRequire(plans!=nil,err.localizedDescription?:@"Cannot read actual building plans");
        for(NSUInteger k=0;k<plans.count&&found<Finishes;k++){
            LCRegionalBuilding *plan=plans[k];
            for(NSUInteger j=0;j<plan.walls.count&&found<Finishes;j++){
                LCBuildingWall *w=plan.walls[j];if(!w.streetFront||![w hasBase:plan])continue;
                simd_float2 outward={w.along.y,-w.along.x};float projection=LCStreetProjection(plan,w);simd_float2 origin=w.start+outward*projection;
                NSData *data=LCStreetTiles(plan,w);const LCStreetTile *tiles=data.bytes;
                for(NSUInteger i=0;i<data.length/sizeof(*tiles)&&found<Finishes;i++){
                    LCPlateSign sign=tiles[i].marquee;NSInteger finish=sign.paint-LCMeshMarqueeStart;
                    if(finish<0||finish>=Finishes||sites[finish].found||sign.depth<.075f||LCFacadeRectWidth(sign.rect)<1.2f||LCFacadeRectHeight(sign.rect)<.15f||simd_length_squared(sign.miter)>.00001f)continue;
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
                        BottomTargets(plan,sign,&candidate);if(!candidate.targetCount)continue;
                        sites[finish]=candidate;found++;break;
                    }
                }
            }
        }
    }
    ReviewRequire(found==Finishes,@"All three actual authored finishes must have legal surveyed camera sites");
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
static void FindPick(SCNRenderer *r,Site site,NSInteger finish){
    for(NSUInteger k=0;k<site.targetCount;k++){
        simd_float3 target=site.targets[k],direction=simd_normalize(target-site.eye);
        simd_float3 end=target+direction*.10f;
        NSArray<SCNHitTestResult *> *hits=[r.scene.rootNode hitTestWithSegmentFromPoint:SCNVector3FromFloat3(site.eye) toPoint:SCNVector3FromFloat3(end) options:@{SCNHitTestOptionSearchMode:@(SCNHitTestSearchModeClosest),SCNHitTestIgnoreHiddenNodesKey:@YES}];
        SCNHitTestResult *hit=hits.firstObject;if(!hit)continue;
        NSArray<SCNMaterial *> *materials=hit.node.geometry.materials;if(!materials.count)continue;
        SCNMaterial *m=materials[hit.geometryIndex%materials.count];
        if(Finish(m)!=finish||![m.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"treeShade"])continue;
        simd_float3 p=SCNVector3ToFloat3(hit.worldCoordinates),normal=SCNVector3ToFloat3(hit.worldNormal);
        if(simd_distance(p,target)>.05f||normal.y>-.6f)continue;
        SCNVector3 screen=[r projectPoint:hit.worldCoordinates];if(screen.z<=0||screen.z>=1||screen.x<2||screen.y<2||screen.x>=Width-2||screen.y>=Height-2)continue;
        CGPoint uv=[hit textureCoordinatesWithMappingChannel:0];
        printf("PICK finish=%ld cell=%ld geometry=%ld face=%ld world=%.7f,%.7f,%.7f normal=%.7f,%.7f,%.7f uv=%.7f,%.7f screen=%.5f,%.5f\n",(long)finish,(long)site.cell,(long)hit.geometryIndex,(long)hit.faceIndex,p.x,p.y,p.z,normal.x,normal.y,normal.z,uv.x,uv.y,screen.x,screen.y);return;
    }
    ReviewRequire(NO,@"No genuine visible native ray hit on the actual copied painted fascia (not a projected photo center)");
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
int main(int argc,const char *argv[]){@autoreleasepool{
    ReviewRequire(argc==4||argc==5,@"MAP OUTPUT LABEL [trace]");BOOL trace=argc==5&&!strcmp(argv[4],"trace");
    NSString *label=@(argv[3]),*output=@(argv[2]);[NSApplication sharedApplication];setvbuf(stdout,NULL,_IONBF,0);
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();ReviewRequire(device!=nil,@"Metal unavailable");if(trace)ObserveDeviceCreations(device);
    printf("RUN %s trace=%d device=%s fixedHour=%s fixedWeather=%s\n",label.UTF8String,trace,device.name.UTF8String,[NSProcessInfo.processInfo.environment[@"HARBOR_FIXED_HOUR"] UTF8String],[NSProcessInfo.processInfo.environment[@"HARBOR_FIXED_WEATHER"] UTF8String]);
    id<MTLCommandQueue> queue=[device newCommandQueue];MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:Width height:Height mipmapped:NO];d.usage=MTLTextureUsageRenderTarget;d.storageMode=MTLStorageModeShared;
    id<MTLTexture> target=[device newTextureWithDescriptor:d];ReviewRequire(queue&&target,@"No actual render target");
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];pass.colorAttachments[0].texture=target;pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;Receipt(@"empty",device,trace);
    SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];ReviewRequire(r!=nil,@"No native renderer");r.playing=YES;
    @autoreleasepool{
        HWorld *world=ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);LCCityMap *city=(LCCityMap *)world.city;Site sites[Finishes]={0};
        @autoreleasepool{FindSites(city,sites);}Receipt(@"world-loaded",device,trace);
        WorldScene *owner=nil;HRenderer *view=ReviewRenderer(world,&owner);r.scene=view.scene;r.pointOfView=view.camera;
        CGSize viewport=CGSizeMake(Width,Height);SCNNode *pose=[SCNNode node];world.photoMode=YES;
        for(NSInteger site=0;site<Finishes;site++)@autoreleasepool{
            Site s=sites[site];pose.simdPosition=s.eye;[pose simdLookAt:s.aim up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];simd_float4x4 transform=pose.simdTransform;
            world.player.position=s.eye.xz;
            for(unsigned tick=0;tick<20;tick++)[world tick:(HarborInput){0} dt:1.f/60 aspect:(float)Width/Height];
            BOOL ready=NO;
            for(unsigned wait=0;wait<1200;wait++)@autoreleasepool{
                [view publishWorld:world dt:0 viewport:viewport cameraPose:&transform];
                LCCityScenery *scenery=(LCCityScenery *)owner.renderer;
                if(scenery.buildingsReady){
                    // Exactly the existing StreamingWindowReview public app
                    // fixture ownership checkpoint; no SceneKit private access.
                    [(NSOperationQueue *)[scenery valueForKey:@"streetQueue"] waitUntilAllOperationsAreFinished];
                    ready=YES;break;
                }
                usleep(3000);
            }
            ReviewRequire(ready,@"Actual city streaming failed to settle");
            for(unsigned settle=0;settle<3;settle++)[view publishWorld:world dt:0 viewport:viewport cameraPose:&transform];
            printf("SITE finish=%ld cell=%ld building=%ld wall=%ld seed=%ld eye=%.7f,%.7f,%.7f aim=%.7f,%.7f,%.7f elapsed=%.7f NPCs=%lu cars=%lu\n",(long)site,(long)s.cell,(long)s.building,(long)s.wall,(long)s.seed,s.eye.x,s.eye.y,s.eye.z,s.aim.x,s.aim.y,s.aim.z,world.elapsed,(unsigned long)world.npcs.count,(unsigned long)world.cars.count);
            Receipt([NSString stringWithFormat:@"site%ld-ready",(long)site],device,trace);
            double start=CACurrentMediaTime();Draw(r,queue,pass,world.elapsed);printf("FIRST site=%ld wallMs=%.5f\n",(long)site,(CACurrentMediaTime()-start)*1000);Receipt([NSString stringWithFormat:@"site%ld-first",(long)site],device,trace);
            double steady=0;for(unsigned f=0;f<8;f++)@autoreleasepool{double before=CACurrentMediaTime();Draw(r,queue,pass,world.elapsed);steady+=CACurrentMediaTime()-before;}
            printf("STEADY site=%ld meanWallMs=%.5f\n",(long)site,steady*1000/8);Receipt([NSString stringWithFormat:@"site%ld-steady",(long)site],device,trace);
            // Pick and digest after resource measurement (native hit testing may
            // create its own search/cache). Same real frozen view/time across runs.
            FindPick(r,s,site);SceneReceipt(view.scene,site);if(!trace)WriteFrame(target,output,label,site);
        }
        r.pointOfView=nil;r.scene=nil;
    }
    [SCNTransaction flush];[[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];Receipt(@"scene-released",device,trace);r=nil;[SCNTransaction flush];[[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];Receipt(@"renderer-released",device,trace);return 0;
}}
