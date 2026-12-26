// Native public landmark walk: one real stock city, on-foot input, image output
// through the ordinary world renderer, and byte-exact paused outdoor state.
#import "Checks.h"
#import "../cgame/HInterior.h"
#import "../../../plugins/bsp/BSP.h"
#import <mach/mach.h>
#import <malloc/malloc.h>
#import "TextureImages.h"
#import "Common.h"
#import "../../../plugins/buildings/scene-kit/LCScene.h"
#import <Metal/Metal.h>

#define Field(out,expr) do { __auto_type field=(expr); [out appendBytes:&field length:sizeof(field)]; } while(0)
static void String(NSMutableData *out,NSString *string) {
    NSData *utf8=[string dataUsingEncoding:NSUTF8StringEncoding];
    uint32_t length=string?(uint32_t)utf8.length:UINT32_MAX;
    Field(out,length);if(string)[out appendData:utf8];
}
static void Person(NSMutableData *out,HPerson *p) {
    String(out,p.identifier);String(out,p.appearance);String(out,p.vehicleIdentifier);
    Field(out,p.clothVariant);Field(out,p.position);Field(out,p.yaw);Field(out,p.speed);
    Field(out,p.activity);Field(out,p.gait);Field(out,p.reaction);Field(out,p.transitPilot);
    Field(out,p.agenda!=nil);Field(out,p.agenda.seed);Field(out,p.agenda.completedTrips);
    Field(out,p.agenda.destination);Field(out,p.agenda.dwellUntil);Field(out,p.agenda.plannedTransit);
    Field(out,p.patrol.next);
}
static NSData *Trace(HWorld *w) {
    NSMutableData *out=[NSMutableData data];
    Field(out,w.elapsed);Field(out,w.playerBase);Field(out,w.cameraYaw);Field(out,w.cameraPitch);
    Field(out,w.missions.missionIndex);Field(out,w.missions.stepIndex);
    String(out,w.occupiedCar);String(out,w.lastCar);String(out,w.toast);
    Field(out,w.civicAlert);Field(out,w.transitBoardedCount);Field(out,w.transitAlightedCount);
    Field(out,w.transitMatchedWaits);Field(out,w.transitRejectedGeometry);Field(out,w.transitRejectedTime);
    Field(out,w.transitPilotPhase);String(out,w.transitPilotResident);String(out,w.transitPilotBus);
    Person(out,w.player);Field(out,w.npcs.count);
    for(HPerson *person in w.npcs)Person(out,person);
    Field(out,w.cars.count);
    for(HCar *car in w.cars){
        String(out,car.identifier);String(out,car.model.identifier);String(out,car.civilianDriver.identifier);
        String(out,car.civilianPassenger.identifier);Field(out,car.style);Field(out,car.damage);
        Field(out,car.position);Field(out,car.yaw);Field(out,car.speed);Field(out,car.steering);
        Field(out,car.flow!=nil);Field(out,car.flow.integerValue);Field(out,car.patrol.next);
        Field(out,car.bus!=nil);Field(out,car.bus.next);Field(out,car.bus.dwell);Field(out,car.bus.opening);
    }
    return out;
}


static const CGSize ReviewSize={1280,768};
static BOOL ResidentMode,ResetRendererMode,StartupMode,LifetimeMode;
static id<MTLDevice> ReviewDevice;
static id<MTLCommandQueue> ReviewQueue;
static MTLRenderPassDescriptor *ReviewPass;
static NSMutableDictionary *ResidentStages;
static NSURL *ResidentReceiptURL;

static uint64_t Footprint(void) {
    task_vm_info_data_t info={0};mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    HCheck(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&info,&count)==KERN_SUCCESS);
    return info.phys_footprint;
}
static NSDictionary *Residency(SCNScene *scene) {
    // Sample charged memory before the diagnostic traversal touches material slots.
    uint64_t physical=Footprint(), deviceBytes=ReviewDevice.currentAllocatedSize;
    malloc_statistics_t stats={0};malloc_zone_statistics(NULL,&stats);
    // Reading every material property can create lazy SceneKit objects.
    // Sample startup without touching any slots until the first GPU draw.
    if (!scene) return @{@"physicalBytes":@(physical),@"deviceAllocatedBytes":@(deviceBytes),
        @"mallocLiveBytes":@(stats.size_in_use),@"mallocAllocatedBytes":@(stats.size_allocated)};
    __block uint64_t cgBytes=0,mtlBytes=0,nodes=0;
    NSUInteger cgCount=0,mtlCount=0,imageCount=0;
    // SceneKit returns autoreleased source and material arrays. Census
    // temporaries must NOT keep retired world nodes/textures alive across
    // a transition; measure after this dedicated pool has drained.
    @autoreleasepool {
        NSHashTable *cg=[[NSHashTable alloc]initWithOptions:NSPointerFunctionsObjectPointerPersonality capacity:0];
        NSHashTable *mtl=[[NSHashTable alloc]initWithOptions:NSPointerFunctionsObjectPointerPersonality capacity:0];
        NSHashTable *images=[[NSHashTable alloc]initWithOptions:NSPointerFunctionsObjectPointerPersonality capacity:0];
        [scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
            nodes++;
            for (SCNMaterial *m in n.geometry.materials) {
                for (SCNMaterialProperty *slot in @[m.diffuse,m.multiply,m.normal,m.emission,m.selfIllumination,m.ambient,m.specular,m.roughness,m.metalness,m.reflective,m.transparent]) {
                    id contents=slot.contents;
                    switch(RenderTextureRasterRepresentation(contents)) {
                        case RenderTextureRasterCGImage:
                            if(![cg containsObject:contents]){[cg addObject:contents];CGImageRef image=(__bridge CGImageRef)contents;
                                cgBytes+=CGImageGetBytesPerRow(image)*CGImageGetHeight(image);}break;
                        case RenderTextureRasterMetal:
                            if(![mtl containsObject:contents]){[mtl addObject:contents];mtlBytes+=[(id<MTLTexture>)contents allocatedSize];}break;
                        case RenderTextureRasterPlatformImage: [images addObject:contents];break;
                        default:break;
                    }
                }
            }
        }];
        cgCount=cg.count;mtlCount=mtl.count;imageCount=images.count;
    }
    // These are independent owner metrics, NOT additive physical charges.
    return @{@"physicalBytes":@(physical),@"deviceAllocatedBytes":@(deviceBytes),
        @"mallocLiveBytes":@(stats.size_in_use),@"mallocAllocatedBytes":@(stats.size_allocated),
        @"sceneNodes":@(nodes),@"attachedCGIdentities":@(cgCount),@"attachedCGNominalBytes":@(cgBytes),
        @"attachedExplicitMetalIdentities":@(mtlCount),@"attachedExplicitMetalBytes":@(mtlBytes),@"attachedPlatformImages":@(imageCount)};
}
static void SaveResidentStages(void) {
    @autoreleasepool {
        NSData *bytes=[NSPropertyListSerialization dataWithPropertyList:ResidentStages format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
        HCheck([bytes writeToURL:ResidentReceiptURL atomically:YES]);
    }
}
static void RecordStage(NSString *name,SCNScene *scene) {
    @autoreleasepool {ResidentStages[name]=Residency(scene);}SaveResidentStages();
}
static void PrepareResidentTarget(id<MTLDevice> device) {
    ReviewDevice=device;ReviewQueue=[device newCommandQueue];HCheck(ReviewQueue);
    MTLTextureDescriptor *color=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:ReviewSize.width height:ReviewSize.height mipmapped:NO];
    color.usage=MTLTextureUsageRenderTarget;color.storageMode=MTLStorageModePrivate;
    MTLTextureDescriptor *depth=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float width:ReviewSize.width height:ReviewSize.height mipmapped:NO];
    depth.usage=MTLTextureUsageRenderTarget;depth.storageMode=MTLStorageModePrivate;
    ReviewPass=[MTLRenderPassDescriptor renderPassDescriptor];
    ReviewPass.colorAttachments[0].texture=[device newTextureWithDescriptor:color];
    ReviewPass.colorAttachments[0].loadAction=MTLLoadActionClear;ReviewPass.colorAttachments[0].storeAction=MTLStoreActionStore;
    ReviewPass.depthAttachment.texture=[device newTextureWithDescriptor:depth];
    ReviewPass.depthAttachment.clearDepth=1;ReviewPass.depthAttachment.loadAction=MTLLoadActionClear;ReviewPass.depthAttachment.storeAction=MTLStoreActionDontCare;
    HCheck(ReviewPass.colorAttachments[0].texture&&ReviewPass.depthAttachment.texture);
}
static void ResidentDraw(HSession *session,SCNRenderer *renderer,NSString *name) {
    // Same native SceneKit device, real command-buffer draws, reused targets,
    // explicit completion. No snapshot, image readback, conversion or PNG.
    double totalMilliseconds=0, maximumMilliseconds=0;
    for(int frame=0;frame<12;frame++) {
        double start=LifetimeMode ? CFAbsoluteTimeGetCurrent() : 0;
        @autoreleasepool {
            id<MTLCommandBuffer> commands=[ReviewQueue commandBuffer];HCheck(commands);
            [renderer renderAtTime:session.world.elapsed viewport:CGRectMake(0,0,ReviewSize.width,ReviewSize.height)
                       commandBuffer:commands passDescriptor:ReviewPass];
            [commands commit];[commands waitUntilCompleted];HCheck(commands.status==MTLCommandBufferStatusCompleted);
        }
        if (LifetimeMode) {
            double elapsed=(CFAbsoluteTimeGetCurrent()-start)*1000;
            totalMilliseconds+=elapsed;
            maximumMilliseconds=fmax(maximumMilliseconds,elapsed);
        }
        if (StartupMode && !frame && !ResidentStages[@"01-first-completed-frame"]) RecordStage(@"01-first-completed-frame",renderer.scene);
    }
    if (LifetimeMode) {
        @autoreleasepool {
            ResidentStages[[name stringByAppendingString:@"-render-timing"]]=@{
                @"meanSubmitToCompletionMilliseconds":@(totalMilliseconds/12),
                @"maxSubmitToCompletionMilliseconds":@(maximumMilliseconds)};
        }
    }
    RecordStage(name,renderer.scene);
}
static void ReplaceDiagnosticRenderer(SCNRenderer *__strong *slot,SCNScene *scene,SCNNode *camera,NSString *phase) {
    if (!ResetRendererMode)return;
    __weak SCNRenderer *old=*slot;
    @autoreleasepool {(*slot).scene=nil;(*slot).pointOfView=nil;*slot=nil;[SCNTransaction flush];}
    HCheck(!old);RecordStage(phase,scene);
    @autoreleasepool {*slot=[SCNRenderer rendererWithDevice:ReviewDevice options:nil];(*slot).scene=scene;(*slot).pointOfView=camera;}
}
static void Shot(HSession *session,WorldScene *worldScene,SCNRenderer *renderer,NSURL *out,NSString *name) {
    @autoreleasepool {
        // A direct update to the installed WorldScene hides stale provider
        // ownership. Poll through the same bounds, camera and publishing
        // path as gameplay without advancing the frozen simulation clock.
        if (!session.insideLocalInterior&&[worldScene.renderer respondsToSelector:@selector(buildingsReady)]) {
            HRenderer *active=[session valueForKey:@"renderer"];NSUInteger polls=0;
            while(polls<180&&![(id)worldScene.renderer buildingsReady]) {
                @autoreleasepool { [active publishWorld:session.world dt:0 viewport:ReviewSize cameraPose:NULL]; }
                polls++;[NSThread sleepForTimeInterval:.01];
            }
            HCheck([(id)worldScene.renderer buildingsReady]);
            if(ResidentMode)ResidentStages[[name stringByAppendingString:@"-readiness"]]=@{@"ready":@YES,@"polls":@(polls)};
        }
        [SCNTransaction flush];
        if (ResidentMode) {ResidentDraw(session,renderer,name);return;}
        NSImage *image=[renderer snapshotAtTime:session.world.elapsed withSize:ReviewSize antialiasingMode:SCNAntialiasingModeMultisampling2X];
        NSBitmapImageRep *bitmap=[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
        HCheck(bitmap);NSData *png=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        HCheck([png writeToURL:[out URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"png"]] atomically:YES]);
    }
}
static void MoveTo(HSession *session,simd_float2 destination,BOOL indoor) {
    for(int tick=0;tick<1200;tick++) @autoreleasepool {
        HInterior *inside=[session valueForKey:@"interior"];
        simd_float2 here=indoor?inside.position.xz:session.world.player.position;
        simd_float2 delta=destination-here;
        if(simd_length(delta)<.15f)break;
        float look=indoor?[[inside valueForKey:@"lookYaw"] floatValue]:session.world.cameraYaw;
        simd_float2 f=HForward(look),r={-f.y,f.x};simd_float2 motion=simd_normalize(delta)*fminf(.75f,simd_length(delta)*2.f);
        [session tick:1.f/60 input:(HarborInput){.move={simd_dot(motion,r),simd_dot(motion,f)}} viewport:ReviewSize];
    }
    @autoreleasepool {
        HInterior *inside=[session valueForKey:@"interior"];
        simd_float2 actual=indoor?inside.position.xz:session.world.player.position;
        if(simd_distance(actual,destination)>=.22f) NSLog(@"Public door walk blocked: %@ at (%.3f,%.3f), requested (%.3f,%.3f)",indoor?@"indoor":@"street",actual.x,actual.y,destination.x,destination.y);
        HCheck(simd_distance(actual,destination)<.22f);
    }
}
// Observe the production call, never update visibility on the game's behalf.
@interface ReviewedWorldScene : WorldScene
@property(nonatomic,readonly) NSUInteger delivered;
@property(nonatomic,readonly,weak) id<WorldRenderer> lastProvider;
@property(nonatomic,readonly) simd_float3 lastEye;
@property(nonatomic,readonly) CGSize lastViewport;
@end
@implementation ReviewedWorldScene
- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time {
    id<WorldRenderer> provider=self.renderer;
    [super updateForCamera:camera viewport:viewport time:time];
    if(![provider respondsToSelector:_cmd])return;
    _lastProvider=provider;_lastEye=camera.simdWorldPosition;_lastViewport=viewport;++_delivered;
}
@end
static void RecordStreetPrefetch(ReviewedWorldScene *world) {
    // Let the normal worker queue finish only after the first-frame and
    // twelfth-frame measurements have been taken.
    NSOperationQueue *queue = [(id)world.renderer valueForKey:@"streetQueue"];
    NSDictionary *jobs = [(id)world.renderer valueForKey:@"streetJobs"];
    HCheck(queue && jobs.count);
    [queue waitUntilAllOperationsAreFinished];
    NSUInteger preparedCount = 0, indexBytes = 0, saved = 0;
    for (NSOperation *job in jobs.allValues) {
        HCheck(job.finished && !job.cancelled);
        LCPreparedSceneMesh *mesh = [job valueForKey:@"prepared"];
        if (!mesh) continue;
        HCheck(![job valueForKey:@"mesh"]);
        preparedCount++;
        indexBytes += mesh.indexBytes;
        saved += mesh.indexBytesSaved;
    }
    HCheck(preparedCount && saved);
    printf("Completed street prefetch: %lu jobs, %lu with prepared meshes, %lu logical index bytes saved (%lu to %lu)\n",
           (unsigned long)jobs.count, (unsigned long)preparedCount, (unsigned long)saved,
           (unsigned long)(indexBytes + saved), (unsigned long)indexBytes);
}
static void CheckInstalledPatchGrid(id<WorldRenderer> renderer) {
    NSString *path=NSProcessInfo.processInfo.environment[@"HARBOR_PATCH_GRID_RECEIPT"];
    if (!path.length) return;
    __block uint64_t triangles=0,vertices=0,indices=0,vertexBytes=0,drawNodes=0;
    @autoreleasepool {
        void (^visit)(SCNNode *)=^(SCNNode *n) {
            SCNGeometry *g=n.geometry;if(!g)return;drawNodes++;
            // BSPDrawBatch binds all semantics into the same interleaved buffer.
            // Count its position view once; don't depend on NSData wrapper identity.
            NSArray<SCNGeometrySource *> *positions=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex];
            HCheck(positions.count==1);SCNGeometrySource *pos=positions.firstObject;
            HCheck(pos.data.length==pos.dataStride*pos.vectorCount);
            vertices+=pos.vectorCount;vertexBytes+=pos.data.length;
            for(SCNGeometryElement *e in g.geometryElements){
                HCheck(e.primitiveType==SCNGeometryPrimitiveTypeTriangles);triangles+=e.primitiveCount;indices+=e.data.length;
            }
        };
        visit(renderer.node);[renderer.node enumerateChildNodesUsingBlock:^(SCNNode *n,BOOL *stop){visit(n);}];
    }
    HCheck(triangles&&vertices&&vertexBytes&&indices&&drawNodes);
    NSDictionary *receipt=@{@"triangles":@(triangles),@"vertices":@(vertices),@"vertexStreamBytes":@(vertexBytes),
                            @"indexBytes":@(indices),@"drawNodes":@(drawNodes)};
    NSData *d=[NSJSONSerialization dataWithJSONObject:receipt options:0 error:NULL];
    HCheck([d writeToFile:path atomically:YES]);
}
static void ActorCensus(HSession *session,NSString *stage) {
    @autoreleasepool {
        HRenderer *view=[session valueForKey:@"renderer"];
        NSDictionary *people=[view valueForKey:@"people"];
        NSDictionary *offscreen=[view valueForKey:@"offscreenPeople"];
        NSDictionary *occupants=[view valueForKey:@"occupants"];
        NSUInteger visibleRigs=0,hiddenRigs=0,offscreenRigs=0,occupantRigs=0;
        for (id person in people.allValues) {
            SCNNode *root=[person valueForKey:@"root"];
            if (!root.childNodes.count) continue;
            if (root.hidden) hiddenRigs++;
            else visibleRigs++;
        }
        for (id person in offscreen.allValues) {
            SCNNode *root=[person valueForKey:@"root"];
            offscreenRigs+=root.childNodes.count>0;
        }
        for (id person in occupants.allValues) {
            SCNNode *root=[person valueForKey:@"root"];
            occupantRigs+=root.childNodes.count>0;
        }
        ResidentStages[stage]=@{@"visiblePedestrianRigs":@(visibleRigs),@"hiddenPedestrianRigs":@(hiddenRigs),
            @"offscreenRecords":@(offscreen.count),@"offscreenRigs":@(offscreenRigs),@"occupantRigs":@(occupantRigs),
            @"logicalNPCs":@(session.world.npcs.count),@"logicalCars":@(session.world.cars.count)};
    }
}
static void WalkActorRoute(HSession *session,const simd_float2 *points,NSUInteger count,NSString *stage) {
    NSUInteger at=0,steps=0;
    double total=0,max=0;
    HWorld *world=session.world;
    while (at<count && steps<3000) @autoreleasepool {
        simd_float2 delta=points[at]-world.player.position;
        if (simd_length(delta)<.28f) { at++; continue; }
        simd_float2 direction=simd_normalize(delta)*fminf(1,simd_length(delta)*.75f);
        simd_float2 forward=HForward(world.cameraYaw),right={-forward.y,forward.x};
        CFAbsoluteTime before=CFAbsoluteTimeGetCurrent();
        [session tick:1.f/60 input:(HarborInput){.move={simd_dot(direction,right),simd_dot(direction,forward)}} viewport:ReviewSize];
        double milliseconds=(CFAbsoluteTimeGetCurrent()-before)*1000;
        total+=milliseconds;max=fmax(max,milliseconds);steps++;
    }
    HCheck(at==count && steps);
    ResidentStages[stage]=@{@"tickMeanMilliseconds":@(total/steps),@"tickMaxMilliseconds":@(max),@"ticks":@(steps)};
}
static SCNRenderer *ReviewRenderer(id<MTLDevice> device, SCNScene *scene, SCNNode *camera) {
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];
    HCheck(renderer);
    renderer.scene=scene;
    renderer.pointOfView=camera;
    return renderer;
}

static void PlayOutdoorRoute(HSession *session, ReviewedWorldScene *presentation, SCNRenderer *renderer, NSURL *out) {
    simd_float2 spawn=session.world.player.position;
    simd_float2 route[]={{-70.4,-112.4},{-32.5,-112.4},{-32.0,-111.15},{-22.0,-111.15},{-22.0,-113.5},{-16.4,-113.5}};
    simd_float2 back[]={{-22.0,-113.5},{-22.0,-111.15},{-32.0,-111.15},{-32.5,-112.4},{-70.4,-112.4},spawn};
    WalkActorRoute(session,route,6,@"03-outbound-ticks");
    Shot(session,presentation,renderer,out,@"03-completed-populated-route");
    ActorCensus(session,@"actor-rigs-route");
    WalkActorRoute(session,back,6,@"04-return-ticks");
    Shot(session,presentation,renderer,out,@"04-completed-return");
    ActorCensus(session,@"actor-rigs-return");
}

static void WatchOwner(NSMutableDictionary *owners, NSString *name, id object) {
    if (!owners[name]) {
        owners[name]=[[NSHashTable alloc]initWithOptions:NSPointerFunctionsWeakMemory|NSPointerFunctionsObjectPointerPersonality capacity:1];
    }
    if (object) [owners[name] addObject:object];
}

static void RecordLifetime(NSString *stage, NSDictionary *owners) {
    @autoreleasepool {
        NSMutableDictionary *sample=[Residency(nil) mutableCopy];
        NSMutableDictionary *alive=[NSMutableDictionary dictionary];
        [owners enumerateKeysAndObjectsUsingBlock:^(NSString *name, NSHashTable *objects, BOOL *stop) {
            alive[name]=@(objects.allObjects.count);
        }];
        sample[@"weakLiveCounts"]=alive;
        ResidentStages[stage]=sample;
    }
    SaveResidentStages();
}

static void WatchOutdoor(NSMutableDictionary *owners, HSession *session, ReviewedWorldScene *presentation,
                         SCNScene *scene, SCNNode *camera, SCNRenderer *renderer) {
    @autoreleasepool {
        id view=[session valueForKey:@"renderer"];
        id provider=presentation.renderer;
        WatchOwner(owners,@"HSession",session);
        WatchOwner(owners,@"HWorld",session.world);
        WatchOwner(owners,@"cityMap",session.world.city);
        WatchOwner(owners,@"HRenderer",view);
        WatchOwner(owners,@"HUD",session.hud);
        WatchOwner(owners,@"WorldScene",presentation);
        WatchOwner(owners,@"staticProvider",provider);
        WatchOwner(owners,@"staticRoot",presentation.renderer.node);
        WatchOwner(owners,@"exteriorRoot",[session valueForKey:@"exteriorRoot"]);
        WatchOwner(owners,@"SCNScene",scene);
        WatchOwner(owners,@"camera",camera);
        WatchOwner(owners,@"SCNRenderer",renderer);
        WatchOwner(owners,@"player",session.world.player);
        for (id map in @[[view valueForKey:@"people"],[view valueForKey:@"offscreenPeople"],[view valueForKey:@"occupants"]]) {
            for (id actor in [map allValues]) {
                id visual=[actor valueForKey:@"visual"];
                id recipe=[visual valueForKey:@"recipe"]; // stock HSkinnedPerson
                WatchOwner(owners,@"personView",actor);
                WatchOwner(owners,@"personRoot",[actor valueForKey:@"root"]);
                WatchOwner(owners,@"stockRecipe",recipe);
                WatchOwner(owners,@"stockRigTemplate",[recipe valueForKey:@"templateNode"]);
                WatchOwner(owners,@"stockDyedGeometry",[recipe valueForKey:@"clothGeometry"]);
            }
        }
        NSDictionary *jobs=[provider valueForKey:@"streetJobs"];
        NSUInteger finishedJobs=0, preparedJobs=0, preparedBytes=0, boundaryMeshBytes=0;
        for (NSOperation *job in jobs.allValues) {
            WatchOwner(owners,@"streetJob",job);
            if (!job.finished || job.cancelled) continue;
            finishedJobs++;
            LCPreparedSceneMesh *prepared=[job valueForKey:@"prepared"];
            if (prepared) {
                preparedJobs++;
                preparedBytes+=prepared.indexBytes+[[prepared valueForKey:@"vertices"] length]+[[prepared valueForKey:@"colors"] length];
                WatchOwner(owners,@"preparedStreetMesh",prepared);
            }
            LCMesh *boundary=[job valueForKey:@"mesh"];
            boundaryMeshBytes+=boundary.vertices.length+boundary.colors.length;
            for (LCMeshGroup *group in boundary.groups) boundaryMeshBytes+=group.indices.length;
            WatchOwner(owners,@"boundaryStreetMesh",boundary);
        }
        ResidentStages[@"streetJobPayloadAtLastWitness"]=@{@"jobs":@(jobs.count),@"finishedJobs":@(finishedJobs),
            @"preparedJobs":@(preparedJobs),@"preparedPayloadBytes":@(preparedBytes),
            @"boundaryMeshPayloadBytes":@(boundaryMeshBytes)};
        WatchOwner(owners,@"targetColor",ReviewPass.colorAttachments[0].texture);
        WatchOwner(owners,@"targetDepth",ReviewPass.depthAttachment.texture);
        WatchOwner(owners,@"commandQueue",ReviewQueue);
        ResidentStages[@"targetAllocatedBytes"]=@([ReviewPass.colorAttachments[0].texture allocatedSize]+
                                                [ReviewPass.depthAttachment.texture allocatedSize]);
    }
}

static void LifetimeCycle(NSURL *map, NSURL *out, NSMutableDictionary *owners) {
    NSOperationQueue *street=nil, *housing=nil;
    @autoreleasepool {
        PrepareResidentTarget(ReviewDevice);
        RecordStage(@"00-target-only",nil);
        SCNScene *scene=SCNScene.scene;
        SCNNode *camera=SCNNode.node;
        [scene.rootNode addChildNode:camera];
        ReviewedWorldScene *presentation=[[ReviewedWorldScene alloc]initWithParent:scene.rootNode];
        HSession *session=nil;
        @autoreleasepool {
            session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:camera parent:scene.rootNode worldScene:presentation];
        }
        HCheck(session.world && !session.insideLocalInterior);
        RecordStage(@"00-outdoor-CPU-before-draw",nil);
        SCNRenderer *renderer=nil;
        @autoreleasepool {
            renderer=ReviewRenderer(ReviewDevice,scene,camera);
            renderer.overlaySKScene=session.hud;
            [session tick:1.f/60 input:(HarborInput){0} viewport:ReviewSize];
        }
        Shot(session,presentation,renderer,out,@"02-twelfth-completed-frame");
        // The first ordinary tick reconciles the streamed fleet around spawn.
        // Match the existing cold-frame sample, which reports the active roster.
        NSUInteger cars=session.world.cars.count, npcs=session.world.npcs.count;
        if (cars!=330 || npcs!=121) {
            NSLog(@"Expected stock cold-frame roster of 330 cars and 121 NPCs, got %lu cars and %lu NPCs",
                  (unsigned long)cars,(unsigned long)npcs);
        }
        HCheck(cars==330 && npcs==121 && !session.insideLocalInterior);
        ActorCensus(session,@"actor-rigs-spawn");
        WatchOutdoor(owners,session,presentation,scene,camera,renderer);
        PlayOutdoorRoute(session,presentation,renderer,out);
        WatchOutdoor(owners,session,presentation,scene,camera,renderer);
        @autoreleasepool {
            id provider=presentation.renderer;
            street=[provider valueForKey:@"streetQueue"];
            housing=[provider valueForKey:@"housingQueue"];
            HCheck(street && housing);
            ResidentStages[@"workerOperationsBeforeUnload"]=@{@"street":@(street.operationCount),@"housing":@(housing.operationCount)};
        }
        RecordLifetime(@"04-GPU-complete-world-alive",owners);
        @autoreleasepool {
            renderer.scene=nil;
            renderer.pointOfView=nil;
            renderer.overlaySKScene=nil;
            renderer=nil;
            session=nil;
            presentation=nil;
            camera=nil;
            scene=nil;
            [SCNTransaction flush];
        }
        RecordLifetime(@"05-nil-before-world-pool-drains",owners);
    }
    RecordLifetime(@"06-world-pool-drained",owners);
    @autoreleasepool {
        [street waitUntilAllOperationsAreFinished];
        [housing waitUntilAllOperationsAreFinished];
        street=nil;
        housing=nil;
        [SCNTransaction flush];
    }
    RecordLifetime(@"07-workers-joined-transaction-flushed",owners);
    @autoreleasepool {
        ReviewPass=nil;
        ReviewQueue=nil;
    }
    RecordLifetime(@"08-target-released",owners);
}

static void RunLifetimeReview(NSURL *map, NSURL *out) {
    ReviewDevice=MTLCreateSystemDefaultDevice();
    HCheck(ReviewDevice);
    ResidentReceiptURL=[out URLByAppendingPathComponent:@"empty-stages.plist"];
    ResidentStages=[NSMutableDictionary dictionary];
    NSMutableDictionary *empty=[NSMutableDictionary dictionary];
    RecordLifetime(@"00-device-only",empty);
    @autoreleasepool {
        SCNRenderer *renderer=ReviewRenderer(ReviewDevice,nil,nil);
        WatchOwner(empty,@"SCNRenderer",renderer);
        RecordLifetime(@"01-empty-renderer",empty);
    }
    RecordLifetime(@"02-empty-renderer-pool-drained",empty);
    NSMutableArray *earlier=[NSMutableArray array];
    for (NSUInteger cycle=1;cycle<=3;cycle++) @autoreleasepool {
        NSURL *folder=[out URLByAppendingPathComponent:[NSString stringWithFormat:@"cycle-%lu",(unsigned long)cycle] isDirectory:YES];
        HCheck([NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:NULL]);
        ResidentReceiptURL=[folder URLByAppendingPathComponent:@"resident-stages.plist"];
        ResidentStages=[NSMutableDictionary dictionary];
        NSMutableDictionary *owners=[NSMutableDictionary dictionary];
        LifetimeCycle(map,folder,owners);
        [earlier enumerateObjectsUsingBlock:^(NSDictionary *old, NSUInteger index, BOOL *stop) {
            RecordLifetime([NSString stringWithFormat:@"09-witnesses-from-cycle-%lu",(unsigned long)index+1],old);
        }];
        [earlier addObject:owners];
    }
}

static void CheckIndoorCamera(ReviewedWorldScene *world,SCNNode *cam,NSUInteger earlier) {
    HCheck(world.delivered>earlier && world.lastProvider==world.renderer);
    HCheck(CGSizeEqualToSize(world.lastViewport,ReviewSize) && simd_distance(world.lastEye,cam.simdWorldPosition)<1e-5f);
}
int main(int argc,char **argv){@autoreleasepool {
    HCheck(argc==3||argc==4);HTestAcquireReviewSlot();FSSetGame(@"HarborDistrict");BSPRegister(EngineRegistry.shared);
    if(argc==4){
        ResidentMode=YES;
        LifetimeMode=!strcmp(argv[3],"--lifetime");
        StartupMode=LifetimeMode||!strcmp(argv[3],"--startup");
        ResetRendererMode=!strcmp(argv[3],"--resident-reset");
        HCheck(StartupMode||ResetRendererMode||!strcmp(argv[3],"--resident"));
    }
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*out=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    HCheck([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:NULL]);
    if (LifetimeMode) {RunLifetimeReview(map,out);return 0;}
    SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;[scene.rootNode addChildNode:cam];
    ReviewedWorldScene *presentation=[[ReviewedWorldScene alloc]initWithParent:scene.rootNode];
    id device=MTLCreateSystemDefaultDevice();HCheck(device);
    if(ResidentMode){ResidentStages=[NSMutableDictionary dictionary];PrepareResidentTarget(device);ResidentReceiptURL=[out URLByAppendingPathComponent:@"resident-stages.plist"];RecordStage(@"00-target-before-world",scene);}
    // A native app yields back to the event loop after launch. A command-line
    // review must not keep launch autoreleases alive until the entire route ends.
    HSession *session=nil; @autoreleasepool {
        session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:cam parent:scene.rootNode worldScene:presentation];
    }
    HWorld *w=session.world;HCheck(w&&!session.insideLocalInterior);
    if(ResidentMode)RecordStage(@"00-outdoor-CPU-before-draw",StartupMode ? nil : scene);
    SCNRenderer *renderer=nil;@autoreleasepool {renderer=ReviewRenderer(device,scene,cam);}
    if(StartupMode) {
        // Original spawn, public roster, normal HUD and no input or camera override.
        @autoreleasepool {
            renderer.overlaySKScene=session.hud;
            [session tick:1.f/60 input:(HarborInput){0} viewport:ReviewSize];
        }
        Shot(session,presentation,renderer,out,@"02-twelfth-completed-frame");
        NSDictionary *first=ResidentStages[@"01-first-completed-frame"];
        uint64_t physical=[first[@"physicalBytes"] unsignedLongLongValue];
        HCheck(physical>0 && [first[@"sceneNodes"] unsignedIntegerValue]>1);
        printf("Harbor first complete frame: %.2f MB physical (target 300 MB), %.2f MB live heap, %.2f MB Metal, %lu cars, %lu NPCs\n",
            physical/1e6,[first[@"mallocLiveBytes"] doubleValue]/1e6,
            [first[@"deviceAllocatedBytes"] doubleValue]/1e6,(unsigned long)w.cars.count,(unsigned long)w.npcs.count);
        ActorCensus(session,@"actor-rigs-spawn");
        if ([NSProcessInfo.processInfo.environment[@"HARBOR_REVIEW_ACTOR_ROUTE"] boolValue]) {
            PlayOutdoorRoute(session,presentation,renderer,out);
        }
        RecordStreetPrefetch(presentation);
        @autoreleasepool {
            renderer.scene=nil;renderer.pointOfView=nil;renderer.overlaySKScene=nil;
            renderer=nil;session=nil;w=nil;presentation=nil;cam=nil;scene=nil;
            [SCNTransaction flush];
        }
        RecordStage(@"05-after-teardown",nil);
        return 0;
    }
    NSString *expected=NSProcessInfo.processInfo.environment[@"HARBOR_REVIEW_INTERIOR"]?:@"grand-meridian";
    BOOL cathedral=[expected isEqual:@"st-elian"];HCheck(cathedral||[expected isEqual:@"grand-meridian"]);
    HInteriorPortal *portal=nil;
    NSArray<HInteriorPortal *> *portals=[session valueForKey:@"interiorPortals"];
    for (HInteriorPortal *p in portals) if ([p.identifier isEqual:expected]) {HCheck(!portal);portal=p;}
    HCheck(portal);
    // Real public approach: only test's starting point is selected near the
    // surveyed door. Every subsequent move/threshold uses actual input.
    simd_float2 origin=portal.stance-portal.inward*(cathedral?7.2f:1.35f);
    HCheck([w clear:origin radius:.38f]);[w.player enter:HActivityOnFoot vehicle:nil at:origin];
    w.player.yaw=w.cameraYaw=HBearing(portal.inward);
    MoveTo(session,portal.stance,NO);
    if(![portal allowsEntry:w]) NSLog(@"Public door rejected: %@, stance %.2f/%.2f, player %.2f/%.2f, ground %@ base %.3f",portal.identifier,portal.stance.x,portal.stance.y,w.player.position.x,w.player.position.y,[w.city groundSurfaceAt:w.player.position],w.playerBase);
    HCheck([portal allowsEntry:w]);
    Shot(session,presentation,renderer,out,@"01-actual-public-door");
    NSData *before=Trace(w);uint64_t exteriorRAM=Footprint();
    __weak id<WorldRenderer> outside=nil;__weak HRenderer *outsideView=nil;__weak SCNNode *outsideRoot=nil;
    NSUInteger beforeEntryCamera=presentation.delivered;
    @autoreleasepool {
        outside=presentation.renderer;outsideView=[session valueForKey:@"renderer"];outsideRoot=[session valueForKey:@"exteriorRoot"];
        [session tick:1.f/60 input:(HarborInput){.interact=true} viewport:ReviewSize];
        HCheck(session.insideLocalInterior&&[Trace(w) isEqual:before]);
        CheckIndoorCamera(presentation,cam,beforeEntryCamera);
        CheckInstalledPatchGrid(presentation.renderer);
        HCheck(![session valueForKey:@"renderer"]&&outside!=presentation.renderer);
    }
    // Snapshot one committed frame before judging SceneKit's retired node
    // owner. No renderer/device flush or teardown masquerading as gameplay.
    if(ResidentMode)RecordStage(@"01-entered-CPU-before-draw",scene);
    ReplaceDiagnosticRenderer(&renderer,scene,cam,@"01-entered-old-renderer-released");
    Shot(session,presentation,renderer,out,@"02-vestibule");
    if(ResidentMode){
        @autoreleasepool {
            HCheck(![session valueForKey:@"renderer"]&&outside!=presentation.renderer);
            HCheck(!outsideRoot.parentNode);
            ResidentStages[@"02-retired-outdoor-owner-after-draw"]=@{@"HRendererAlive":@(outsideView!=nil),@"rootAlive":@(outsideRoot!=nil),@"WorldRendererAlive":@(outside!=nil)};
        }SaveResidentStages();HCheck(!outsideView);
    }else HCheck(!outsideView&&!outsideRoot&&!outside);
    uint64_t interiorRAM=Footprint();
    HInterior *inside=nil;@autoreleasepool {inside=[session valueForKey:@"interior"];}HCheck(inside);
    HCheck(simd_distance(inside.position.xz,(simd_float2){0,cathedral?-3.72f:-1.15f})<.05f);
    const float entryCameraDistance=simd_distance(cam.simdWorldPosition,inside.position+(simd_float3){0,1.35f,0});
    // Real first gameplay camera: no orbit or delayed capture at the portal.
    if(cathedral)HCheck(entryCameraDistance>2.65f && !inside.nearExit);
    else HCheck(inside.nearExit);
    BOOL compareArt=[NSProcessInfo.processInfo.environment[@"HARBOR_MERIDIAN_ART_COMPARE"] boolValue] && !ResidentMode;
    NSMutableDictionary *registeredViews=[NSMutableDictionary dictionary];
    void (^registerView)(NSString *)=^(NSString *name) {
        if(!compareArt)return;
        simd_float4x4 M=cam.simdWorldTransform;
        NSMutableArray *v=[NSMutableArray array];
        for(int col=0;col<4;col++)for(int row=0;row<4;row++)[v addObject:@(M.columns[col][row])];
        [v addObject:@(cam.camera.fieldOfView)];registeredViews[name]=v;
    };
    NSMutableArray *route=[NSMutableArray array];BOOL sawFixtureShadow=NO,admittedFixture=NO;
    const simd_float2 hotelGoals[]={{0,-5.7f},{-2.7f,-7.8f},{-4.8f,-12.8f},{-5.3f,-15.8f},{-5.8f,-19.0f},{-5.7f,-22.3f}};
    // A real unobstructed cross aisle at y=30.25 reaches both genuine
    // transept wings, then the sanctuary. All targets are ordinary play input.
    const simd_float2 cathedralGoals[]={{0,-5.7f},{0,-14.5f},{0,-30.25f},{-6.5f,-30.25f},{-9.60f,-30.25f},
        {-6.55f,-30.25f},{-6.50f,-15.f},{-6.5f,-30.25f},{0,-30.25f},{9.52f,-30.25f},{0,-30.25f},{0,-34.2f}};
    const simd_float2 *goals=cathedral?cathedralGoals:hotelGoals;
    NSArray *names=cathedral?@[@"03-narthex-to-nave",@"04-processional-nave",@"05-crossing",@"06-west-arcade",
        @"07-west-chapel",@"08-west-transept",@"09-west-side-aisle",@"10-west-crossing",@"11-east-crossing",
        @"12-east-chapel",@"13-rose-approach",@"14-sanctuary"]:@[@"03-reception-entry",@"04-reception-desk",@"05-grand-hall",@"06-gallery",@"07-lounge-entry",@"08-lounge"];
    for(NSUInteger i=0;i<names.count;i++) {
        NSUInteger earlier=presentation.delivered;
        MoveTo(session,goals[i],YES);HCheck([Trace(w) isEqual:before]);
        NSLog(@"Public room %@: reached %@ at (%.2f,%.2f,%.2f)",portal.identifier,names[i],inside.position.x,inside.position.y,inside.position.z);
        CheckIndoorCamera(presentation,cam,earlier);
        NSDictionary *anim=inside.animationReceipt;sawFixtureShadow|=[anim[@"localDirectShadowActive"] boolValue];
        admittedFixture|=[anim[@"localDirectShadowAvailable"] boolValue];
        [route addObject:@[@(inside.position.x),@(inside.position.y),@(inside.position.z),anim?:@{}]];
        // Registered views are produced through player look input only.
        // Look across the real arcade from the side aisle or toward the chapel altar.
        if (cathedral && (i==4||i==6||i==9)) {
            simd_float2 target=i==4?(simd_float2){-10.6f,-28.5f}:i==9?(simd_float2){10.6f,-28.5f}:(simd_float2){1.f,-24.5f};
            float yaw=[[inside valueForKey:@"lookYaw"] floatValue];float turn=HShortAngle(HBearing(target-inside.position.xz)-yaw);
            [session tick:1.f/60 input:(HarborInput){.lookDelta={turn,0}} viewport:ReviewSize];
            Shot(session,presentation,renderer,out,names[i]);registerView(names[i]);
            [session tick:1.f/60 input:(HarborInput){.lookDelta={-turn,0}} viewport:ReviewSize];
        } else {Shot(session,presentation,renderer,out,names[i]);registerView(names[i]);}
        // Optional normal-input look toward a fitted piece of furniture.
        // No camera teleport, fake scene, altered FOV or renderer override.
        if(!cathedral && compareArt && (i==1 || i==5)) {
            simd_float2 target=i==1 ? (simd_float2){9.3f,-8.95f} : (simd_float2){-.76f,-22.3f};
            float initial=[[inside valueForKey:@"lookYaw"] floatValue];
            float delta=HShortAngle(HBearing(target-inside.position.xz)-initial);
            [session tick:1.f/60 input:(HarborInput){.lookDelta={delta,0}} viewport:ReviewSize];
            NSString *detail=i==1 ? @"04b-concierge-turn" : @"08b-hearth-turn";
            Shot(session,presentation,renderer,out,detail);registerView(detail);
            [session tick:1.f/60 input:(HarborInput){.lookDelta={-delta,0}} viewport:ReviewSize];
            HCheck([Trace(w) isEqual:before]);
        }
    }
    // The strict optional channel must actually cast during its route.
    // Ordinary BSP maps explicitly report its absence; no shadow claim.
    HCheck(admittedFixture==sawFixtureShadow);
    // Return through the identical linked spaces with the same input path.
    for(NSInteger i=(NSInteger)names.count-2;i>=0;i--)MoveTo(session,goals[i],YES);
    MoveTo(session,(simd_float2){0,-1.15f},YES);
    HCheck(inside.nearExit&&[Trace(w) isEqual:before]);
    __weak HInterior *retired=inside;__weak SCNNode *lobbyActors=inside.actors;__weak id<WorldRenderer> lobby=presentation.renderer;
    inside=nil;
    @autoreleasepool {
        [session tick:1.f/60 input:(HarborInput){.interact=true} viewport:ReviewSize];
        HCheck(!session.insideLocalInterior&&[Trace(w) isEqual:before]);
        HCheck(lobby!=presentation.renderer);
    }
    if(ResidentMode)RecordStage(@"08-returned-CPU-before-draw",scene);
    ReplaceDiagnosticRenderer(&renderer,scene,cam,@"08-returned-old-renderer-released");
    Shot(session,presentation,renderer,out,@"09-restored-street");
    if(ResidentMode){
        @autoreleasepool {
            HCheck(![session valueForKey:@"interior"]&&lobby!=presentation.renderer&&!lobbyActors.parentNode);
            ResidentStages[@"09-retired-world-owners-after-draw"]=@{@"HInteriorAlive":@(retired!=nil),@"lobbyRootsAlive":@(lobbyActors!=nil),@"lobbyWorldRendererAlive":@(lobby!=nil),@"outsideRootAlive":@(outsideRoot!=nil),@"outsideWorldRendererAlive":@(outside!=nil)};
        }SaveResidentStages();HCheck(!retired);
    }else HCheck(!retired&&!lobbyActors&&!lobby);
    uint64_t restoredRAM=Footprint();
    // Outdoor world resumes ordinary simulation on the subsequent tick.
    [session tick:1.f/60 input:(HarborInput){0} viewport:ReviewSize];HCheck(![Trace(w) isEqual:before]);
    if(ResidentMode){
        __weak SCNRenderer *finishedRenderer=renderer;
        @autoreleasepool {renderer.scene=nil;renderer.pointOfView=nil;renderer=nil;[SCNTransaction flush];}
        HCheck(!finishedRenderer);RecordStage(@"10-active-exterior-after-renderer-release",scene);
    }
    NSDictionary *receipt=@{@"entryCameraDistance":@(entryCameraDistance),@"route":route,@"registeredViews":registeredViews,@"residentStages":ResidentStages?:@{},@"rendererReset":@(ResetRendererMode),@"exteriorBytes":@(exteriorRAM),@"interiorBytes":@(interiorRAM),@"restoredBytes":@(restoredRAM),@"frozenStateBytes":@(before.length),@"directFixtureAdmitted":@(admittedFixture),@"directFixtureActive":@(sawFixtureShadow)};
    NSData *report=[NSPropertyListSerialization dataWithPropertyList:receipt format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    HCheck([report writeToURL:[out URLByAppendingPathComponent:@"receipt.plist"] atomically:YES]);
    printf("PASS %s public entry, native BSP rooms, return and exact %luB frozen exterior-state trace\n",portal.name.UTF8String,(unsigned long)before.length);
    renderer.scene=nil;renderer.pointOfView=nil;[SCNTransaction flush];return 0;
}}
