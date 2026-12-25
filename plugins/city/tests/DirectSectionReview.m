// Native cold-load witness for complete cooked City sections. Unlike the
// first substitution experiment, selected source LCMesh arrays are never
// generated and then replaced: the normal City streaming owner chooses the
// optional validated package before any native mesh request.
#import "Review.h"
#import "../render/CitySectionAssets.h"
#import "../../../games/harbor-district/tests/Checks.h"
#import "../../../games/harbor-district/cgame/HCharacterVisual.h"
#import "../../../plugins/bsp/BSP.h"
#import "../../../sources/shared/Shared.h"
#import <CommonCrypto/CommonDigest.h>
#import <mach/mach.h>
#import <mach/mach_time.h>
#import <malloc/malloc.h>
#define REQUIRE(x,...) ReviewRequire(!!(x),(__VA_ARGS__))
static NSArray *V2(simd_float2 p){return @[@(p.x),@(p.y)];}
static NSString *SHA(NSData *d){REQUIRE(d&&d.length<=UINT32_MAX,@"Missing/oversize pinned source");unsigned char sha[CC_SHA256_DIGEST_LENGTH];CC_SHA256(d.bytes,(CC_LONG)d.length,sha);NSMutableString *hex=[NSMutableString stringWithCapacity:64];for(int i=0;i<CC_SHA256_DIGEST_LENGTH;++i)[hex appendFormat:@"%02x",sha[i]];return hex;}
static NSDictionary *Memory(void){task_vm_info_data_t info={0};mach_msg_type_number_t n=TASK_VM_INFO_COUNT;REQUIRE(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&info,&n)==KERN_SUCCESS,@"task footprint unavailable");malloc_statistics_t s={0};malloc_zone_statistics(NULL,&s);return @{@"footprint":@(info.phys_footprint),@"peak":@(info.ledger_phys_footprint_peak),@"liveMalloc":@(s.size_in_use),@"liveBlocks":@(s.blocks_in_use)};}
static double Now(void){mach_timebase_info_data_t rate;mach_timebase_info(&rate);return mach_absolute_time()*(double)rate.numer/rate.denom*1e-9;}
static void Bytes(NSMutableDictionary *unique,NSData *d){if(d.length)unique[[NSString stringWithFormat:@"%p:%lu",d.bytes,(unsigned long)d.length]]=@(d.length);}
static void GeometryBytes(NSMutableDictionary *unique,SCNGeometry *g){if(!g)return;for(NSString *sem in @[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal,SCNGeometrySourceSemanticTexcoord,SCNGeometrySourceSemanticColor,SCNGeometrySourceSemanticTangent])for(SCNGeometrySource *s in [g geometrySourcesForSemantic:sem])Bytes(unique,s.data);for(SCNGeometryElement *e in g.geometryElements)Bytes(unique,e.data);}
static NSUInteger Total(NSDictionary *d){NSUInteger n=0;for(NSNumber *v in d.allValues)n+=v.unsignedIntegerValue;return n;}
static void SaveJSON(NSDictionary *doc,NSURL *out,NSString *name){NSData *d=[NSJSONSerialization dataWithJSONObject:doc options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:NULL];REQUIRE(d&&[d writeToURL:[out URLByAppendingPathComponent:name] options:NSDataWritingAtomic error:NULL],@"Cannot save receipt");}
static id JSONSafe(id v){if(!v||v==NSNull.null||[v isKindOfClass:NSString.class]||[v isKindOfClass:NSNumber.class])return v?:NSNull.null;if([v isKindOfClass:NSData.class])return @{@"byteCount":@([v length]),@"sha256":SHA(v)};if([v isKindOfClass:NSArray.class]){NSMutableArray *a=[NSMutableArray array];for(id item in v)[a addObject:JSONSafe(item)];return a;}if([v isKindOfClass:NSDictionary.class]){NSMutableDictionary *d=[NSMutableDictionary dictionary];for(NSString *key in v)d[key]=JSONSafe(v[key]);return d;}if([v isKindOfClass:NSURL.class])return [v absoluteString];if([v isKindOfClass:NSValue.class]){NSUInteger size=0;NSGetSizeAndAlignment([v objCType],&size,NULL);NSMutableData *d=[NSMutableData dataWithLength:size];[v getValue:d.mutableBytes size:size];return @{@"encoding":@([v objCType]),@"sha256":SHA(d)};}[NSException raise:NSInternalInconsistencyException format:@"Unserializable host receipt class %@",[v class]];return NSNull.null;}
static NSDictionary *WorldState(HWorld *w,HRenderer *game){NSMutableArray *cars=[NSMutableArray array],*people=[NSMutableArray array];for(HCar *c in [w.cars sortedArrayUsingComparator:^NSComparisonResult(HCar *a,HCar *b){return [a.identifier compare:b.identifier];}])[cars addObject:@{@"id":c.identifier,@"p":V2(c.position),@"yaw":@(c.yaw),@"speed":@(c.speed),@"damage":@(c.damage)}];for(HPerson *p in [w.npcs sortedArrayUsingComparator:^NSComparisonResult(HPerson *a,HPerson *b){return [a.identifier compare:b.identifier];}])[people addObject:@{@"id":p.identifier,@"p":V2(p.position),@"yaw":@(p.yaw)}];NSDictionary *state=@{@"elapsed":@(w.elapsed),@"player":V2(w.player.position),@"cars":cars,@"people":people,@"playerReceipt":JSONSafe([game characterReceiptForIdentity:@"player"]?:@{})};return state;}
static NSString *StateDigest(NSDictionary *state){return SHA([NSJSONSerialization dataWithJSONObject:state options:NSJSONWritingSortedKeys error:NULL]);}
// Preserve the original combined host digest AND component data so an
// asynchronous presentation-settle discrepancy can be distinguished from
// actual simulation, inputs, actor locations, clock or rendered player state.
static NSDictionary *StateComponents(NSDictionary *state){
    NSMutableDictionary *simulation=state.mutableCopy;[simulation removeObjectForKey:@"playerReceipt"];
    return @{@"combined":StateDigest(state),@"simulation":StateDigest(simulation),@"cars":StateDigest(@{@"cars":state[@"cars"]}),@"people":StateDigest(@{@"people":state[@"people"]}),@"playerVisual":StateDigest(state[@"playerReceipt"]),@"elapsed":state[@"elapsed"],@"player":state[@"player"],@"playerReceipt":state[@"playerReceipt"]};
}
static NSString *ContactDigest(LCCityMap *city,NSInteger key){NSMutableData *samples=[NSMutableData data];for(NSInteger i=0;i<city.flowCount;++i)@autoreleasepool{NSArray *points=[city flowPoints:i];for(NSUInteger j=0;j<points.count;++j){simd_float2 p=HVec(points[j]);simd_int2 at=[city cell:p];if(LCSurveyGridKey(city.grid,at.x,at.y)!=key)continue;float v[4]={p.x,p.y,[city bed:p],0};NSNumber *ground=[city groundSurfaceAt:p];v[3]=ground?ground.floatValue:-9999;[samples appendBytes:v length:sizeof(v)];BOOL blocks=[city blocks:p radius:.35 altitude:v[2]+.9 travelHeight:ground];[samples appendBytes:&blocks length:sizeof(blocks)];}}REQUIRE(samples.length,@"No physical route in section");return SHA(samples);}

static NSDictionary *TimingRows(NSArray<NSNumber *> *values){NSArray *rows=[values sortedArrayUsingSelector:@selector(compare:)];NSUInteger n=rows.count;return @{@"frames":@(n),@"p50":rows[(NSUInteger)ceil(.5*n)-1],@"p95":rows[(NSUInteger)ceil(.95*n)-1],@"min":rows.firstObject,@"max":rows.lastObject};}
static NSDictionary *Profile(SCNRenderer *renderer,id<MTLDevice> device,HRenderer *game,HWorld *world,simd_float4x4 pose,CGSize size){
    // Same native offscreen command-buffer path as CityProfile; do not time
    // PNG encoding. World ticks and presentation run normally, fixed camera
    // stays in the already settled section. Single-process order still
    // matters, so report distributions as one matched daytime/night pair.
    id<MTLCommandQueue> queue=[device newCommandQueue];MTLTextureDescriptor *descriptor=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB width:(NSUInteger)size.width height:(NSUInteger)size.height mipmapped:NO];descriptor.usage=MTLTextureUsageRenderTarget;descriptor.storageMode=MTLStorageModeShared;id<MTLTexture> tex=[device newTextureWithDescriptor:descriptor];REQUIRE(queue&&tex,@"Cannot allocate timing render target");
    MTLRenderPassDescriptor *pass=MTLRenderPassDescriptor.renderPassDescriptor;pass.colorAttachments[0].texture=tex;pass.colorAttachments[0].loadAction=MTLLoadActionClear;pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    NSMutableArray *simulation=[NSMutableArray array],*presentation=[NSMutableArray array],*wall=[NSMutableArray array],*gpu=[NSMutableArray array];renderer.playing=YES;
    for(int f=-10;f<30;++f)@autoreleasepool{double a=Now();[world tick:(HarborInput){0} dt:1.f/60 aspect:size.width/size.height];double b=Now();[game publishWorld:world dt:1.f/60 viewport:size cameraPose:&pose];double c=Now();id<MTLCommandBuffer> cb=queue.commandBuffer;[renderer renderAtTime:world.elapsed viewport:(CGRect){CGPointZero,size} commandBuffer:cb passDescriptor:pass];[cb commit];[cb waitUntilCompleted];double d=Now();REQUIRE(cb.status==MTLCommandBufferStatusCompleted&&cb.GPUEndTime>cb.GPUStartTime,@"Timing native Metal frame failed");if(f>=0){[simulation addObject:@((b-a)*1000.)];[presentation addObject:@((c-b)*1000.)];[wall addObject:@((d-c)*1000.)];[gpu addObject:@((cb.GPUEndTime-cb.GPUStartTime)*1000.)];}}
    NSMutableData *scan=[NSMutableData dataWithLength:(NSUInteger)size.width*4];[tex getBytes:scan.mutableBytes bytesPerRow:(NSUInteger)size.width*4 fromRegion:MTLRegionMake2D(0,(NSUInteger)size.height/2,(NSUInteger)size.width,1) mipmapLevel:0];const uint32_t *pixels=scan.bytes;BOOL varied=NO;for(NSUInteger i=1;i<(NSUInteger)size.width;++i)if((pixels[i]^pixels[0])&0xffffff){varied=YES;break;}REQUIRE(varied,@"Offscreen timing target remained blank");
    return @{@"resolution":@[@(size.width),@(size.height)],@"warmup":@10,@"simulationMS":TimingRows(simulation),@"presentationMS":TimingRows(presentation),@"renderWaitMS":TimingRows(wall),@"gpuCommandMS":TimingRows(gpu)};
}

static simd_float2 RealGroundNear(LCCityMap *city,simd_float2 goal,NSInteger requiredKey){float best=INFINITY;simd_float2 result=0;for(NSInteger i=0;i<city.throughFlowCount;++i)@autoreleasepool{if([city flowHeights:i])continue;for(NSValue *row in [city flowPoints:i]){simd_float2 p=HVec(row);simd_int2 c=[city cell:p];if(requiredKey>=0&&LCSurveyGridKey(city.grid,c.x,c.y)!=requiredKey)continue;float d=simd_distance_squared(p,goal);if(d<best&&[city groundSurfaceAt:p]){best=d;result=p;}}}REQUIRE(best<10000,@"No real ground traffic pose for section demand witness");return result;}
static simd_float3 GroundEye(LCCityMap *city,simd_float2 p){return (simd_float3){p.x,[city bed:p]+1.72f,p.y};}
static BOOL StrikeSection(LCCityMap *city,NSInteger key){
    NSArray *plans=[city.architecture plansForKey:key error:NULL];REQUIRE(!city.windowHitCount,@"Unexpected prior damage");
    for(LCRegionalBuilding *plan in plans)for(LCBuildingWall *wall in plan.walls)@autoreleasepool{if(!wall.front||![wall hasBase:plan])continue;simd_float2 normal={wall.along.y,-wall.along.x};NSData *data=LCStreetTiles(plan,wall);const LCStreetTile *tiles=data.bytes;for(NSUInteger i=0;i<data.length/sizeof(*tiles);++i){LCWindowBay bay=tiles[i].window;if(!bay.measured)continue;NSData *pieces=LCWindowBayPanes(bay);const LCFacadeRect *panes=pieces.bytes;for(NSUInteger j=0;j<pieces.length/sizeof(*panes);++j){simd_float2 p=LCFacadeRectCenter(panes[j]);if(LCFacadeRectWidth(panes[j])<=.35f)continue;simd_float2 near=wall.start+wall.along*p.x+normal*(LCStreetProjection(plan,wall)+.57f);if([city blocks:near radius:.04 altitude:p.y travelHeight:nil])continue;[city strike:near direction:-normal reach:1.1f height:p.y time:7.25f];if(city.windowHitCount){REQUIRE(city.windowHitCount==1&&[city damageForKey:key],@"Real strike hit a different section");return YES;}}}}return NO;
}

static NSArray<NSNumber *> *Keys(void){return @[@136,@137];}
static NSDictionary *Residency(LCCityScenery *scenery){@autoreleasepool{
    // The scene query returns an autoreleased array of actual SCNNodes.
    // Scope the entire census so it cannot retain the owners it measures.
    NSMutableArray *rows=[NSMutableArray array];NSMutableDictionary *backing=[NSMutableDictionary dictionary];NSUInteger nodeCount=0,triangles=0;
    for(NSNumber *key in Keys())@autoreleasepool{
        [rows addObject:[scenery sectionResidencyForKey:key.integerValue]];
        SCNNode *root=[[scenery valueForKey:@"loaded"] objectForKey:key];if(!root)continue;
        if(root.geometry){GeometryBytes(backing,root.geometry);triangles+=ReviewTriangles(root.geometry);nodeCount++;}
        for(SCNNode *n in [root childNodesPassingTest:^BOOL(SCNNode *n,BOOL *stop){return n.geometry!=nil;}]){GeometryBytes(backing,n.geometry);triangles+=ReviewTriangles(n.geometry);nodeCount++;}
    }
    NSUInteger cookedNodes=[scenery.node childNodesPassingTest:^BOOL(SCNNode *n,BOOL *stop){return [n.name hasPrefix:@"CookedCitySection:"];}].count;
    return @{@"owners":rows,@"cookedSceneRoots":@(cookedNodes),@"wholeCellUniqueBackingBytes":@(Total(backing)),@"wholeCellDrawTriangles":@(triangles),@"wholeCellGeometryNodes":@(nodeCount)};
} }
static void ExactColdOwners(LCCityScenery *scenery,BOOL cooked,NSUInteger mounts){
    NSUInteger nodes=0;
    for(NSNumber *key in Keys()){
        NSDictionary *r=[scenery sectionResidencyForKey:key.integerValue];BOOL active=[r[@"mounted"] boolValue];nodes+=active;
        REQUIRE(active==cooked&&[r[@"catalogued"] boolValue]==cooked,[NSString stringWithFormat:@"Incorrect cold owner %@ receipt %@",key,r]);
        if(cooked){REQUIRE([r[@"nativeBaseRequests"] isEqual:@0]&&[r[@"nativeDetailRequests"] isEqual:@0]&&[r[@"nativeHousingRequests"] isEqual:@0]&&[r[@"cookedMounts"] isEqual:@(mounts)]&&[r[@"cookedPrepares"] isEqual:@(mounts)],[NSString stringWithFormat:@"Direct section constructed selected original geometry or reused wrong owner %@",r]);NSUInteger selected=key.integerValue==136?4544:4464,residual=key.integerValue==136?3868:1130;REQUIRE([r[@"selectedTriangles"] isEqual:@(selected)]&&[r[@"residualTriangles"] isEqual:@(residual)]&&[r[@"sourceTriangles"] isEqual:@(selected+residual)],@"Direct cooked/source triangle partition changed");}
        else REQUIRE([r[@"nativeBaseRequests"] unsignedIntegerValue]&&[r[@"nativeDetailRequests"] unsignedIntegerValue]&&[r[@"nativeHousingRequests"] unsignedIntegerValue]&&[r[@"cookedMounts"] isEqual:@0],@"Baseline did not generate actual native section");
    }
    REQUIRE([Residency(scenery)[@"cookedSceneRoots"] unsignedIntegerValue]==nodes,@"Duplicate cooked scene roots");
}
static HRenderer *Renderer(HWorld *world,WorldScene **outScene,BOOL cooked){
    WorldScene *ws=nil;HRenderer *game=nil;@autoreleasepool{
        SCNScene *scene=SCNScene.scene;SCNNode *camera=SCNNode.node;[scene.rootNode addChildNode:camera];ws=[[WorldScene alloc]initWithParent:scene.rootNode];
        if(cooked){BSPRegister(EngineRegistry.shared);NSError *error=nil;ws.renderLoader=[EngineRegistry.shared providerWithIdentifier:@"corepunch.bsp" interface:@protocol(WorldRenderLoaderV1) version:PluginInterfaceV1 error:&error];REQUIRE(ws.renderLoader&&!error,@"Registered render-only BSP provider unavailable");}
        game=[[HRenderer alloc]initWithWorld:world scene:scene camera:camera parent:scene.rootNode worldScene:ws];REQUIRE(game,@"Actual Harbor renderer failed");
    }*outScene=ws;return game;
}
static simd_float4x4 Pose(simd_float3 eye,simd_float3 look){SCNNode *view=SCNNode.node;view.simdPosition=eye;[view simdLookAt:look up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];return view.simdTransform;}
static void Snapshot(SCNRenderer *renderer,HWorld *world,NSURL *out,NSString *name){@autoreleasepool{
    NSImage *image=[renderer snapshotAtTime:world.elapsed withSize:CGSizeMake(1280,768) antialiasingMode:SCNAntialiasingModeMultisampling4X];REQUIRE(image,@"Actual native section snapshot missing");ReviewSavePNG([[NSBitmapImageRep alloc]initWithData:image.TIFFRepresentation],[out URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"png"]]);[SCNTransaction flush];
}}
static NSDictionary *Present(NSString *name,HWorld *world,HRenderer *game,LCCityScenery *scenery,SCNRenderer *renderer,NSURL *out,simd_float3 eye,simd_float3 look,NSUInteger ticks){@autoreleasepool{
    world.player.position=eye.xz;world.photoMode=YES;game.camera.camera.fieldOfView=58;simd_float4x4 pose=Pose(eye,look);
    for(NSUInteger i=0;i<ticks;++i)[world tick:(HarborInput){0} dt:1.f/60 aspect:5.f/3];
    double start=Now();NSUInteger publications=0;NSDictionary *first=nil;
    for(int i=0;i<500;++i)@autoreleasepool{[game publishWorld:world dt:0 viewport:CGSizeMake(1280,768) cameraPose:&pose];publications++;if(i==0)first=StateComponents(WorldState(world,game));if(scenery.buildingsReady)break;[NSThread sleepForTimeInterval:.01];}
    REQUIRE(scenery.buildingsReady,@"Native section presentation did not settle");[SCNTransaction flush];double settle=(Now()-start)*1000.;
    NSDictionary *settled=WorldState(world,game),*settledMemory=Memory();Snapshot(renderer,world,out,name);NSDictionary *afterImage=Memory();
    // Record a separate identical completed presentation, not a hidden
    // normalization of the original raw settle or game-state comparison.
    [game publishWorld:world dt:0 viewport:CGSizeMake(1280,768) cameraPose:&pose];[SCNTransaction flush];
    REQUIRE(scenery.buildingsReady,@"Completed publication unexpectedly changed native geometry");
    NSDictionary *next=WorldState(world,game),*residency=Residency(scenery);printf("STAGE %s settle %.3fms state %s publicationCount=%lu owners %s\n",name.UTF8String,settle,StateDigest(next).UTF8String,(unsigned long)publications,[residency[@"owners"] description].UTF8String);
    return @{@"stage":name,@"eye":@[@(eye.x),@(eye.y),@(eye.z)],@"lookAt":@[@(look.x),@(look.y),@(look.z)],@"ticks":@(ticks),@"inputsZero":@YES,@"settleMS":@(settle),@"publicationCount":@(publications),@"memorySettled":settledMemory,@"memoryAfterImage":afterImage,@"first":first,@"settled":StateComponents(settled),@"next":StateComponents(next),@"residency":residency,@"physical136":ContactDigest((LCCityMap*)world.city,136),@"physical137":ContactDigest((LCCityMap*)world.city,137),@"windowHits":@(((LCCityMap*)world.city).windowHitCount)};
}}
static NSUInteger Alive(NSHashTable *table){@autoreleasepool{return table.allObjects.count;}}
static void RememberOwners(LCCityScenery *scenery,NSHashTable *providers,NSHashTable *roots,NSHashTable *geometry,NSHashTable *data){@autoreleasepool{
    for(LCCookedCitySection *owner in [[scenery valueForKey:@"cookedOwners"] allValues]){[providers addObject:owner.renderer];[roots addObject:owner.renderer.node];for(SCNNode *node in [owner.renderer.node childNodesPassingTest:^BOOL(SCNNode *n,BOOL *stop){return n.geometry!=nil;}]){[geometry addObject:node.geometry];for(NSString *semantic in @[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal,SCNGeometrySourceSemanticTexcoord,SCNGeometrySourceSemanticColor])for(SCNGeometrySource *s in [node.geometry geometrySourcesForSemantic:semantic])if(s.data)[data addObject:s.data];for(SCNGeometryElement *e in node.geometry.geometryElements)if(e.data)[data addObject:e.data];}}
}}
int main(int argc,const char *argv[]){@autoreleasepool{
    REQUIRE(argc==5,@"MAP OUTPUT before|cooked REVISION");BOOL cooked=!strcmp(argv[3],"cooked");REQUIRE(cooked||!strcmp(argv[3],"before"),@"Unknown mode");HTestAcquireReviewSlot();setvbuf(stdout,NULL,_IONBF,0);FSSetGame(@"HarborDistrict");
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*out=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];REQUIRE([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:NULL],@"Output unavailable");
    REQUIRE(HLocalCharacterPackRequested()&&HPrepareCharacterVisuals(NULL),@"Actual owner-local roster required");NSDictionary *initialMemory=Memory();double worldStart=Now();HWorld *world=ReviewWorld(map);world.checkpointingEnabled=NO;LCCityMap *city=(LCCityMap*)world.city;double worldLoad=(Now()-worldStart)*1000.;
    simd_float3 a=GroundEye(city,(simd_float2){699,-377.9f}),b=GroundEye(city,(simd_float2){701,-377.9f}),lookA={818,a.y-1,a.z},lookB={580,b.y-1,b.z};
    world.photoMode=YES;world.player.position=a.xz;world.cameraYaw=M_PI_2;world.cameraPitch=-.01f;for(int i=0;i<20;++i)[world tick:(HarborInput){0} dt:1.f/60 aspect:5.f/3];
    NSDictionary *beforeAssembly=Memory();double sceneStart=Now();WorldScene *ws=nil;HRenderer *game=Renderer(world,&ws,cooked);double sceneLoad=(Now()-sceneStart)*1000.;NSDictionary *afterAssembly=Memory();LCCityScenery *scenery=(LCCityScenery*)ws.renderer;REQUIRE([scenery isKindOfClass:LCCityScenery.class],@"Native City renderer missing");
    // This is the actual constructor result, before explicit review camera or
    // any after-render replacement: both complete selected meshes must never
    // have been requested in the direct package path.
    NSDictionary *assemblyResidency=Residency(scenery);ExactColdOwners(scenery,cooked,1);printf("COLD scene %.3fms memory %s owners %s\n",sceneLoad,afterAssembly.description.UTF8String,[assemblyResidency[@"owners"] description].UTF8String);
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();REQUIRE(device,@"Native Metal unavailable");SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];renderer.scene=game.scene;renderer.pointOfView=game.camera;
    NSMutableArray *stages=[NSMutableArray array];[stages addObject:Present(@"cold-seam-a",world,game,scenery,renderer,out,a,lookA,0)];ExactColdOwners(scenery,cooked,1);
    NSDictionary *profile=Profile(renderer,device,game,world,Pose(a,lookA),CGSizeMake(1280,768)),*profileMemory=Memory();ExactColdOwners(scenery,cooked,1);
    SaveJSON(@{@"mode":cooked?@"cooked":@"before",@"revision":@(argv[4]),@"worldLoadMS":@(worldLoad),@"sceneAssemblyMS":@(sceneLoad),@"memoryInitial":initialMemory,@"memoryWorld":beforeAssembly,@"memoryAfterAssembly":afterAssembly,@"assemblyResidency":assemblyResidency,@"profile":profile,@"memoryAfterProfile":profileMemory,@"coldStage":stages.firstObject},out,@"cold.json");
    [stages addObject:Present(@"seam-b",world,game,scenery,renderer,out,b,lookB,20)];ExactColdOwners(scenery,cooked,1);
    [stages addObject:Present(@"seam-a-return",world,game,scenery,renderer,out,a,lookA,20)];ExactColdOwners(scenery,cooked,1);
    NSHashTable *providers=[NSHashTable weakObjectsHashTable],*roots=[NSHashTable weakObjectsHashTable],*geometry=[NSHashTable weakObjectsHashTable],*data=[NSHashTable weakObjectsHashTable];if(cooked)RememberOwners(scenery,providers,roots,geometry,data);
    simd_float3 far=GroundEye(city,RealGroundNear(city,(simd_float2){-650,-650},-1));[stages addObject:Present(@"far-eviction",world,game,scenery,renderer,out,far,far+(simd_float3){70,-1,0},20)];
    if(cooked){
        for(int frame=0;frame<6;++frame){printf("RETIRE completed=%d providers=%lu roots=%lu geometry=%lu data=%lu\n",frame,(unsigned long)Alive(providers),(unsigned long)Alive(roots),(unsigned long)Alive(geometry),(unsigned long)Alive(data));if(!Alive(providers)&&!Alive(roots)&&!Alive(geometry)&&!Alive(data))break;
            @autoreleasepool{[NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.02]];[SCNTransaction flush];NSImage *completed=[renderer snapshotAtTime:world.elapsed+(frame+1)/60. withSize:CGSizeMake(1280,768) antialiasingMode:SCNAntialiasingModeMultisampling4X];REQUIRE(completed,@"Far retirement frame missing");[SCNTransaction flush];}}
        REQUIRE([Residency(scenery)[@"cookedSceneRoots"] isEqual:@0]&&!Alive(providers)&&!Alive(roots)&&!Alive(geometry)&&!Alive(data),[NSString stringWithFormat:@"Direct cooked owner retained after actual far frames: %lu/%lu/%lu/%lu",(unsigned long)Alive(providers),(unsigned long)Alive(roots),(unsigned long)Alive(geometry),(unsigned long)Alive(data)]);
    }
    [stages addObject:Present(@"reentry",world,game,scenery,renderer,out,a,lookA,20)];ExactColdOwners(scenery,cooked,2);
    REQUIRE(StrikeSection(city,137),@"Actual measured damage strike unavailable");[stages addObject:Present(@"damage-fallback",world,game,scenery,renderer,out,a,lookA,20)];
    if(cooked){NSDictionary *r137=[scenery sectionResidencyForKey:137],*r136=[scenery sectionResidencyForKey:136];REQUIRE(![r137[@"mounted"] boolValue]&&[r136[@"mounted"] boolValue]&&[r137[@"cookedInvalidations"] isEqual:@1]&&[r137[@"nativeHousingRequests"] unsignedIntegerValue]&&[r136[@"nativeHousingRequests"] isEqual:@0],@"Actual direct package damage did not selectively restore native cell");}
    simd_float3 lod=GroundEye(city,(simd_float2){680,a.z});[stages addObject:Present(@"lod-fallback",world,game,scenery,renderer,out,lod,(simd_float3){580,lod.y-1,lod.z},20)];
    NSDictionary *r136=[scenery sectionResidencyForKey:136];NSArray *expectedLevels=@[@2,@2,@2,@2];REQUIRE([r136[@"levels"] isEqual:expectedLevels]&&city.windowHitCount==1,@"Actual LOD changed unexpectedly");
    if(cooked)REQUIRE(![r136[@"mounted"] boolValue]&&[r136[@"cookedInvalidations"] isEqual:@1]&&[r136[@"nativeHousingRequests"] unsignedIntegerValue]&&[Residency(scenery)[@"cookedSceneRoots"] isEqual:@0],@"Actual direct LOD mismatch did not restore native owner");
    SaveJSON(@{@"mode":cooked?@"cooked":@"before",@"revision":@(argv[4]),@"hour":NSProcessInfo.processInfo.environment[@"HARBOR_FIXED_HOUR"]?:@"dynamic",@"worldLoadMS":@(worldLoad),@"sceneAssemblyMS":@(sceneLoad),@"memoryInitial":initialMemory,@"memoryWorld":beforeAssembly,@"memoryAfterAssembly":afterAssembly,@"assemblyResidency":assemblyResidency,@"profile":profile,@"memoryAfterProfile":profileMemory,@"stages":stages},out,@"direct.json");
    printf("PASS complete native direct section cold load, opposite seam, retirement/reentry, physical damage and LOD fallback\n");return 0;
}}
