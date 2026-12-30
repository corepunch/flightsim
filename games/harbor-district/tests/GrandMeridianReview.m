// Native public landmark walk: one real stock city, on-foot input, image output
// through the ordinary world renderer, and byte-exact paused outdoor state.
#import "Checks.h"
#import "../../../sources/app/FinalHUD.h"
#import "../cgame/HInterior.h"
#import "../cgame/HCharacterVisual.h"
#import "../../../plugins/bsp/BSP.h"
#import "TextureImages.h"
#import "Common.h"
#import "../../../plugins/buildings/scene-kit/LCScene.h"
#import <Metal/Metal.h>
#import "../../../plugins/mesh/MeshPickableAttributes.h"
#import "../../../sources/render/ReviewModels.h"
#import "SkeletalLocalCharacterPack.h"
#import <CommonCrypto/CommonDigest.h>
#import <mach/mach.h>
#import <ImageIO/ImageIO.h>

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
static BOOL ResidentMode,ResetRendererMode,StartupMode;
static FXTriangleHUD *DisplayHUD;
static id<MTLDevice> ReviewDevice;
static id<MTLCommandQueue> ReviewQueue;
static MTLRenderPassDescriptor *ReviewPass;
static NSMutableDictionary *ResidentStages;
static __weak WorldScene *DisplayWorld;
static NSURL *ResidentReceiptURL;

static NSDictionary *Residency(SCNScene *scene) {
    // Sample charged memory before the diagnostic traversal touches material slots.
    HReviewMemory bytes=HReviewProcessMemory();
    uint64_t deviceBytes=ReviewDevice.currentAllocatedSize;
    // Reading every material property can create lazy SceneKit objects.
    // Sample startup without touching any slots until the first GPU draw.
    if (!scene) return @{@"physicalBytes":@(bytes.physical),@"deviceAllocatedBytes":@(deviceBytes),
        @"mallocLiveBytes":@(bytes.live),@"mallocAllocatedBytes":@(bytes.allocated)};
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
    return @{@"physicalBytes":@(bytes.physical),@"deviceAllocatedBytes":@(deviceBytes),
        @"mallocLiveBytes":@(bytes.live),@"mallocAllocatedBytes":@(bytes.allocated),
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
static void SampleStartup(NSString *name) {
    @autoreleasepool {ResidentStages[name]=Residency(nil);}
}
static void PrepareResidentTarget(id<MTLDevice> device,BOOL srgb,BOOL transientDepth,BOOL allowViews) {
    ReviewDevice=device;ReviewQueue=[device newCommandQueue];HCheck(ReviewQueue);
    MTLTextureDescriptor *color=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:ReviewSize.width height:ReviewSize.height mipmapped:NO];
    color.usage=MTLTextureUsageRenderTarget;color.storageMode=MTLStorageModePrivate;
    if(srgb)color.pixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
    if(allowViews)color.usage|=MTLTextureUsagePixelFormatView;
    MTLTextureDescriptor *depth=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float width:ReviewSize.width height:ReviewSize.height mipmapped:NO];
    depth.usage=MTLTextureUsageRenderTarget;depth.storageMode=transientDepth&&[device supportsFamily:MTLGPUFamilyApple1]?MTLStorageModeMemoryless:MTLStorageModePrivate;
    ReviewPass=[MTLRenderPassDescriptor renderPassDescriptor];
    ReviewPass.colorAttachments[0].texture=[device newTextureWithDescriptor:color];
    ReviewPass.colorAttachments[0].loadAction=MTLLoadActionClear;ReviewPass.colorAttachments[0].storeAction=MTLStoreActionStore;
    ReviewPass.depthAttachment.texture=[device newTextureWithDescriptor:depth];
    ReviewPass.depthAttachment.clearDepth=1;ReviewPass.depthAttachment.loadAction=MTLLoadActionClear;ReviewPass.depthAttachment.storeAction=MTLStoreActionDontCare;
    HCheck(ReviewPass.colorAttachments[0].texture&&ReviewPass.depthAttachment.texture);
    ResidentStages=[NSMutableDictionary dictionary];
}
static double CompleteFrame(HSession *session,SCNRenderer *renderer) {
    id<MTLCommandBuffer> commands=[ReviewQueue commandBuffer];HCheck(commands);
    [DisplayWorld renderAtTime:session.world.elapsed renderer:renderer
                         bounds:(CGRect){CGPointZero,ReviewSize} commands:commands pass:ReviewPass];
    if(DisplayHUD){
        id<MTLTexture> output=ReviewPass.colorAttachments[0].texture;
        HCheck(!renderer.overlaySKScene && !session.hud && [session.hudController isKindOfClass:HPolygonHUD.class]);
        HCheck([DisplayHUD encodeHUD:(HPolygonHUD *)session.hudController buffer:commands output:output]);
        HCheck(DisplayHUD.vertexCount>0 && DisplayHUD.vertexCount%3==0 && DisplayHUD.batchCount>0);
    }
    [commands commit];[commands waitUntilCompleted];HCheck(commands.status==MTLCommandBufferStatusCompleted);
    id<WorldRenderer> world=DisplayWorld.renderer;
    double prepass=[world respondsToSelector:@selector(prepassGPUTime)] ? [world prepassGPUTime] : 0;
    return (prepass+commands.GPUEndTime-commands.GPUStartTime)*1000;
}
static void ResidentDraw(HSession *session,SCNRenderer *renderer,NSString *name) {
    // Same native SceneKit device, real command-buffer draws, reused targets,
    // explicit completion. No snapshot, image readback, conversion or PNG.
    BOOL firstView=StartupMode && !ResidentStages[@"01-first-completed-frame"];
    if (firstView) SampleStartup(@"00-ready-before-draw");
    for(int frame=0;frame<12;frame++) {
        @autoreleasepool { CompleteFrame(session,renderer); }
        if (firstView && !frame) SampleStartup(@"01-first-completed-frame");
    }
    if (StartupMode) SampleStartup(name);
    else RecordStage(name,renderer.scene);
}
static void ReplaceDiagnosticRenderer(SCNRenderer *__strong *slot,SCNScene *scene,SCNNode *camera,NSString *phase) {
    if (!ResetRendererMode)return;
    __weak SCNRenderer *old=*slot;
    @autoreleasepool {(*slot).scene=nil;(*slot).pointOfView=nil;*slot=nil;[SCNTransaction flush];}
    HCheck(!old);RecordStage(phase,scene);
    @autoreleasepool {*slot=[SCNRenderer rendererWithDevice:ReviewDevice options:nil];(*slot).scene=scene;(*slot).pointOfView=camera;}
}
static void ShotAtPose(HSession *session,WorldScene *worldScene,SCNRenderer *renderer,NSURL *out,NSString *name,
                       const simd_float4x4 *pose) {
    @autoreleasepool {
        // A direct update to the installed WorldScene hides stale provider
        // ownership. Poll through the same bounds, camera and publishing
        // path as gameplay without advancing the frozen simulation clock.
        if (pose && [worldScene.renderer respondsToSelector:@selector(encodeWorld:pass:camera:)]) {
            HRenderer *active=[session valueForKey:@"renderer"];
            [active publishWorld:session.world dt:0 viewport:ReviewSize cameraPose:pose];
        } else if (!session.insideLocalInterior&&[worldScene.renderer respondsToSelector:@selector(buildingsReady)]) {
            HRenderer *active=[session valueForKey:@"renderer"];NSUInteger polls=0;
            while(polls<180 && ((pose && !polls) || ![(id)worldScene.renderer buildingsReady])) {
                @autoreleasepool { [active publishWorld:session.world dt:0 viewport:ReviewSize cameraPose:pose]; }
                polls++;[NSThread sleepForTimeInterval:.01];
            }
            HCheck([(id)worldScene.renderer buildingsReady]);
            if(ResidentMode)ResidentStages[[name stringByAppendingString:@"-readiness"]]=@{@"ready":@YES,@"polls":@(polls)};
        }
        [SCNTransaction flush];
        id<WorldMetalSurfaceRenderer> world = [worldScene.renderer conformsToProtocol:@protocol(WorldMetalSurfaceRenderer)]
            ? (id)worldScene.renderer : nil;
        NSUInteger frames=[world.metalGeometryStats[@"encodedFrames"] unsignedIntegerValue];
        if (ResidentMode) {
            ResidentDraw(session,renderer,name);
            if (world) {
                NSDictionary *stats=world.metalGeometryStats;
                HCheck([stats[@"encodedFrames"] unsignedIntegerValue]>=frames+12);
                HCheck([stats[@"lastDraws"] unsignedIntegerValue]>0 && !world.node.childNodes.count && !world.node.geometry);
                ResidentStages[[name stringByAppendingString:@"-metal"]]=stats;
            }
            return;
        }
        NSImage *image=[renderer snapshotAtTime:session.world.elapsed withSize:ReviewSize antialiasingMode:SCNAntialiasingModeMultisampling2X];
        if (world) HCheck([world.metalGeometryStats[@"encodedFrames"] unsignedIntegerValue]>frames &&
                          [world.metalGeometryStats[@"lastDraws"] unsignedIntegerValue]);
        NSBitmapImageRep *bitmap=[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
        HCheck(bitmap);NSData *png=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        HCheck([png writeToURL:[out URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"png"]] atomically:YES]);
    }
}
static void Shot(HSession *session,WorldScene *worldScene,SCNRenderer *renderer,NSURL *out,NSString *name) {
    ShotAtPose(session,worldScene,renderer,out,name,NULL);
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
    NSUInteger preparedCount = 0, attributeBytes = 0, indexBytes = 0, boundaryMeshBytes = 0, saved = 0;
    NSUInteger storedAttributeBytes = 0, storedIndexBytes = 0;
    for (NSOperation *job in jobs.allValues) {
        HCheck(job.finished && !job.cancelled);
        LCPreparedSceneMesh *mesh = [job valueForKey:@"prepared"];
        LCMesh *boundary = [job valueForKey:@"mesh"];
        if (!mesh) {
            boundaryMeshBytes += boundary.vertices.length + boundary.colors.length;
            for(LCMeshGroup *group in boundary.groups) boundaryMeshBytes += group.indices.length;
            continue;
        }
        HCheck(!boundary);
        preparedCount++;
        attributeBytes += mesh.attributeBytes;
        storedAttributeBytes += mesh.storedAttributeBytes;
        indexBytes += mesh.indexBytes;
        storedIndexBytes += mesh.storedIndexBytes;
        saved += mesh.indexBytesSaved;
    }
    HCheck(preparedCount && saved);
    HCheck(storedAttributeBytes <= attributeBytes && storedIndexBytes <= indexBytes);
    printf("Street prefetch indices: %lu compact bytes, %lu stored bytes\n",
           (unsigned long)indexBytes,(unsigned long)storedIndexBytes);
    printf("Street prefetch attributes: %lu logical bytes, %lu stored bytes\n",
           (unsigned long)attributeBytes,(unsigned long)storedAttributeBytes);
    printf("Completed street prefetch: %lu jobs, %lu with prepared meshes, %lu logical index bytes saved (%lu to %lu)\n",
           (unsigned long)jobs.count, (unsigned long)preparedCount, (unsigned long)saved,
           (unsigned long)(indexBytes + saved), (unsigned long)indexBytes);
    ResidentStages[@"05-settled-street-prefetch"]=@{@"jobs":@(jobs.count),@"preparedMeshes":@(preparedCount),
        @"logicalAttributeBytes":@(attributeBytes),@"storedAttributeBytes":@(storedAttributeBytes),
        @"logicalIndexBytes":@(indexBytes),@"storedIndexBytes":@(storedIndexBytes),
        @"logicalBoundaryMeshBytes":@(boundaryMeshBytes),@"logicalIndexBytesSaved":@(saved)};
}
static NSDictionary *CityGeometryBacking(SCNNode *root) {
    // Measure the logical data that SceneKit exposes for mounted city
    // geometry and reachable LODs. Shared interleaved streams and reused
    // meshes only contribute once per backing object.
    NSHashTable *geometries=[[NSHashTable alloc]initWithOptions:NSPointerFunctionsObjectPointerPersonality capacity:0];
    NSHashTable *sources=[[NSHashTable alloc]initWithOptions:NSPointerFunctionsObjectPointerPersonality capacity:0];
    NSHashTable *indices=[[NSHashTable alloc]initWithOptions:NSPointerFunctionsObjectPointerPersonality capacity:0];
    NSMutableArray<SCNGeometry *> *pending=[NSMutableArray array];
    [root enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
        if(n.geometry) [pending addObject:n.geometry];
    }];
    NSHashTable *shading=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSHashTable *packed=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    uint64_t sourceBytes=0,indexBytes=0,packedBytes=0,packedAllocation=0;
    while(pending.count) @autoreleasepool {
        SCNGeometry *geometry=pending.lastObject;
        [pending removeLastObject];
        if([geometries containsObject:geometry]) continue;
        [geometries addObject:geometry];
        for(SCNLevelOfDetail *lod in geometry.levelsOfDetail)
            if(lod.geometry) [pending addObject:lod.geometry];
        id<MTLBuffer> cell=LCBuildingVertexBuffer(geometry);
        if (cell && ![packed containsObject:cell]) {
            [packed addObject:cell];
            packedBytes+=cell.length;
            packedAllocation+=cell.allocatedSize;
            sourceBytes+=cell.length;
        }
        if (!cell) for(SCNGeometrySource *source in geometry.geometrySources) {
            id<MTLBuffer> attributes=MeshAttributeBuffer(geometry,source);
            if (attributes) {
                if (![shading containsObject:attributes]) {
                    [shading addObject:attributes];
                    sourceBytes+=attributes.length;
                }
                continue;
            }
            NSData *data=source.data;
            if(!data || [sources containsObject:data]) continue;
            [sources addObject:data];
            sourceBytes+=data.length;
        }
        for(SCNGeometryElement *element in geometry.geometryElements) {
            NSData *data=element.data;
            if(!data || [indices containsObject:data]) continue;
            [indices addObject:data];
            indexBytes+=data.length;
        }
    }
    HCheck(geometries.count && sourceBytes && indexBytes);
    return @{@"uniqueGeometries":@(geometries.count),@"logicalSourceBytes":@(sourceBytes),
             @"logicalIndexBytes":@(indexBytes),@"packedBuildingCells":@(packed.count),
             @"packedBuildingBytes":@(packedBytes),@"packedBuildingAllocatedBytes":@(packedAllocation)};
}
static void CheckInstalledPatchGrid(id<WorldRenderer> renderer) {
    HCheck([renderer conformsToProtocol:@protocol(WorldMetalSurfaceRenderer)]);
    HCheck(!renderer.node.geometry && !renderer.node.childNodes.count);
    NSString *path=NSProcessInfo.processInfo.environment[@"HARBOR_PATCH_GRID_RECEIPT"];
    if (!path.length) return;
    NSDictionary *stats=[(id<WorldMetalSurfaceRenderer>)renderer metalGeometryStats];
    HCheck([stats[@"triangles"] unsignedLongLongValue] && [stats[@"vertices"] unsignedLongLongValue] &&
           [stats[@"vertexBytes"] unsignedLongLongValue] && [stats[@"indexBytes"] unsignedLongLongValue] &&
           [stats[@"draws"] unsignedLongLongValue]);
    NSDictionary *receipt=@{@"triangles":stats[@"triangles"],@"vertices":stats[@"vertices"],
        @"vertexStreamBytes":stats[@"vertexBytes"],@"indexBytes":stats[@"indexBytes"],@"drawNodes":stats[@"draws"]};
    NSData *d=[NSJSONSerialization dataWithJSONObject:receipt options:0 error:NULL];
    HCheck([d writeToFile:path atomically:YES]);
}
static void CheckIndoorCamera(ReviewedWorldScene *world,SCNNode *cam,NSUInteger earlier) {
    HCheck(world.delivered>earlier && world.lastProvider==world.renderer);
    HCheck(CGSizeEqualToSize(world.lastViewport,ReviewSize) && simd_distance(world.lastEye,cam.simdWorldPosition)<1e-5f);
}

// MARK: - Actor presentation cost

// Keep the census outside all measured frames. Accessing SceneKit materials
// or looking up model trees may instantiate otherwise lazy objects.
static NSDictionary *ActorCensus(NSDictionary *views,BOOL vehicles) {
    NSHashTable *geometry=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSHashTable *materials=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    __block NSUInteger nodes=0,meshNodes=0;
    NSUInteger mounted=0,near=0;
    for (id view in views.allValues) @autoreleasepool {
        SCNNode *root=[view valueForKey:@"root"];
        if (vehicles) {
            if (![view valueForKey:@"mounted"]) continue;
            SCNNode *detail=[root childNodeWithName:@"Vehicle:near" recursively:NO];
            HCheck(detail);
            near+=!detail.hidden;
        } else if (![[view valueForKey:@"hasRig"] boolValue]) continue;
        mounted++;
        [root enumerateHierarchyUsingBlock:^(SCNNode *node,BOOL *stop) {
            nodes++;
            if (!node.geometry) return;
            meshNodes++;
            [geometry addObject:node.geometry];
            for (SCNMaterial *material in node.geometry.materials) [materials addObject:material];
        }];
    }
    return @{@"views":@(views.count),@"mounted":@(mounted),@"near":@(near),@"nodes":@(nodes),
             @"meshNodes":@(meshNodes),@"geometries":@(geometry.count),@"materials":@(materials.count)};
}

static NSData *ActorDigest(NSData *data) {
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes,(CC_LONG)data.length,hash);
    return [NSData dataWithBytes:hash length:sizeof(hash)];
}

// Measure common cast ownership in a separate process. Even a player-only
// scene uses the validated profiles and animation library.
static void CharacterLibraryCost(NSURL *out) {
    HCheck([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:NULL]);
    ResidentStages=[NSMutableDictionary dictionary];
    ResidentReceiptURL=[out URLByAppendingPathComponent:@"resident-stages.plist"];
    ReviewDevice=MTLCreateSystemDefaultDevice();
    ReviewQueue=[ReviewDevice newCommandQueue];
    HCheck(ReviewQueue);
    SampleStartup(@"before");
    __weak HCharacterVisualLibrary *owner;
    @autoreleasepool {
        HCharacterVisualLibrary *library;
        @autoreleasepool {
            NSError *error=nil;
            library=[[HCharacterVisualLibrary alloc] initWithError:&error];
            HCheck(library && !error);
        }
        owner=library;
        SampleStartup(@"loaded");
        @autoreleasepool { HCheck([library prepareForCommandQueue:ReviewQueue]); }
        SampleStartup(@"prepared");
        SkeletalLocalPack *pack=[library valueForKey:@"pack"];
        ResidentStages[@"influenceBytes"]=@(pack.retainedSkinInfluenceBytes);
        ResidentStages[@"manifestSHA256"]=HCharacterRoster.shared.manifestSHA256;
    }
    HCheck(!owner);
    SampleStartup(@"released");
    SaveResidentStages();
}

// Read the actual sRGB display target after the HUD in a separate process.
// The cost runs never allocate a readback buffer or encode a blit.
static void SaveDisplayFrame(NSURL *folder,int step) {
    id<MTLTexture> output=ReviewPass.colorAttachments[0].texture;
    HCheck(output.pixelFormat==MTLPixelFormatBGRA8Unorm_sRGB);
    NSUInteger stride=output.width*4,length=stride*output.height;
    __attribute__((objc_precise_lifetime)) id<MTLBuffer> staging=[ReviewDevice newBufferWithLength:length options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> commands=[ReviewQueue commandBuffer];
    id<MTLBlitCommandEncoder> blit=[commands blitCommandEncoder];
    [blit copyFromTexture:output sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
               sourceSize:MTLSizeMake(output.width,output.height,1) toBuffer:staging destinationOffset:0
    destinationBytesPerRow:stride destinationBytesPerImage:length];
    [blit endEncoding];[commands commit];[commands waitUntilCompleted];
    HCheck(staging && commands.status==MTLCommandBufferStatusCompleted);
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGDataProviderRef bytes=CGDataProviderCreateWithData(NULL,staging.contents,length,NULL);
    CGImageRef image=CGImageCreate(output.width,output.height,8,32,stride,space,
            kCGBitmapByteOrder32Little|kCGImageAlphaNoneSkipFirst,bytes,NULL,false,kCGRenderingIntentDefault);
    NSURL *url=[folder URLByAppendingPathComponent:[NSString stringWithFormat:@"frame-%03d.png",step]];
    CGImageDestinationRef file=CGImageDestinationCreateWithURL((__bridge CFURLRef)url,CFSTR("public.png"),1,NULL);
    HCheck(image && file);CGImageDestinationAddImage(file,image,NULL);
    HCheck(CGImageDestinationFinalize(file));
    CFRelease(file);CGImageRelease(image);CGDataProviderRelease(bytes);CGColorSpaceRelease(space);
}
static void ActorTurn(HSession *session,SCNRenderer *renderer,NSURL *framesFolder) {
    enum { frames=120 };
    struct { uint64_t phys,heap,metal; double tick,drawGPU,frame; } samples[frames];
    simd_float4x4 camera[frames];
    HRenderer *active=[session valueForKey:@"renderer"];
    HWorld *world=session.world;
    NSDictionary *seats=[active valueForKey:@"occupants"];
    NSUInteger peakSeats=seats.count;
    @autoreleasepool { ResidentStages[@"initialState"]=ActorDigest(Trace(world)); }
    float yaw=world.cameraYaw;
    if (framesFolder) @autoreleasepool { SaveDisplayFrame(framesFolder,0); }
    // Relative look is real input. Keep traffic, pedestrians, the player
    // and HUD ticking while turning back to the original heading.
    for (int i=0;i<frames;i++) {
        double start=CACurrentMediaTime();
        @autoreleasepool {
            [session tick:1.f/60 input:(HarborInput){.lookDelta={2*M_PI/frames,0}} viewport:ReviewSize];
            [SCNTransaction flush];
            samples[i].tick=(CACurrentMediaTime()-start)*1000;
            samples[i].drawGPU=CompleteFrame(session,renderer);
            if (framesFolder && (i+1)%10==0) SaveDisplayFrame(framesFolder,i+1);
        }
        samples[i].frame=(CACurrentMediaTime()-start)*1000;
        HReviewMemory memory=HReviewProcessMemory();
        samples[i].phys=memory.physical;
        samples[i].heap=memory.live;
        samples[i].metal=ReviewDevice.currentAllocatedSize;
        camera[i]=active.camera.simdTransform;
        peakSeats=MAX(peakSeats,seats.count);
    }
    HCheck(fabsf(HShortAngle(world.cameraYaw-yaw))<.001f);
    SampleStartup(@"turn-360");
    task_vm_info_data_t vm={0};
    mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    HCheck(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&count)==KERN_SUCCESS && count>=TASK_VM_INFO_REV3_COUNT);
    ResidentStages[@"highWaterBytes"]=@(vm.ledger_phys_footprint_peak);
    ResidentStages[@"finalState"]=ActorDigest(Trace(world));
    ResidentStages[@"cameraPath"]=ActorDigest([NSData dataWithBytes:camera length:sizeof(camera)]);
    NSMutableArray *series=[NSMutableArray arrayWithCapacity:frames];
    for (int i=0;i<frames;i++) {
        [series addObject:@[@(samples[i].phys),@(samples[i].heap),@(samples[i].metal),
                            @(samples[i].tick),@(samples[i].drawGPU),@(samples[i].frame)]];
    }
    ResidentStages[@"actorFrames"]=series;
    NSDictionary *vehicles=[active valueForKey:@"vehicles"];
    NSUInteger traffic=0,moving=0;
    for (HCar *car in world.cars) if (vehicles[car.identifier]) {
        traffic+=car.flow!=nil;
        moving+=fabsf(car.speed)>.01f;
    }
    NSDictionary *cars=ActorCensus(vehicles,YES);
    NSDictionary *people=ActorCensus([active valueForKey:@"people"],NO);
    NSDictionary *occupants=ActorCensus(seats,NO);
    HCheck([cars[@"mounted"] unsignedIntegerValue]==vehicles.count);
    HCheck(!HReviewSkip(HReviewCars) || !vehicles.count);
    HCheck(!HReviewSkip(HReviewPeople) || ![people[@"views"] unsignedIntegerValue]);
    HCheck(!HReviewSkip(HReviewPeople) || !peakSeats);
    ResidentStages[@"actors"]=@{@"cars":cars,@"people":people,@"occupants":occupants,
                                @"traffic":@(traffic),@"moving":@(moving),@"peakOccupants":@(peakSeats)};
    ResidentStages[@"device"]=ReviewDevice.name;
}

static int ReviewMap(int argc,char **argv,NSURL *out,NSHashTable *owners){@autoreleasepool {
    if(argc==4){
        ResidentMode=YES;
        StartupMode=owners||!strcmp(argv[3],"--startup")||!strcmp(argv[3],"--startup-display");
        ResetRendererMode=!strcmp(argv[3],"--resident-reset");
        HCheck(StartupMode||ResetRendererMode||!strcmp(argv[3],"--resident")||!strcmp(argv[3],"--resident-display"));
    }
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    HCheck([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:NULL]);
    SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;[scene.rootNode addChildNode:cam];
    id device=MTLCreateSystemDefaultDevice();HCheck(device);
    float displayDistance=0;
    BOOL metalJourney=argc==4 && !strcmp(argv[3],"--resident-display");
    if (owners || metalJourney || (StartupMode && !strcmp(argv[3],"--startup-display"))) @autoreleasepool {
        NSDictionary *presentation=FSGameManifest(FSGame())[@"presentation"];
        HCheck([presentation[@"desktopHUD"] isEqual:@"triangles"]);
        displayDistance=HCityConfigureView(presentation);
        printf("City view distance %.0f m\n",displayDistance);
        NSString *file=NSProcessInfo.processInfo.environment[@"HARBOR_DISPLAY_LIBRARY"];
        HCheck(file.isAbsolutePath);
        id<MTLLibrary> library=[device newLibraryWithURL:[NSURL fileURLWithPath:file] error:NULL];
        DisplayHUD=[[FXTriangleHUD alloc] initWithDevice:device library:library];
        HCheck(DisplayHUD);
    }
    // Match the device supplied by SceneKitRefresh in both comparison arms.
    ReviewedWorldScene *presentation=[[ReviewedWorldScene alloc]initWithParent:scene.rootNode device:device];
    if(ResidentMode){
        // The shipping game has no SceneKit city. Only this review binary
        // links the original provider for the matched control.
        BOOL reference=[NSProcessInfo.processInfo.environment[@"HARBOR_DISPLAY_REFERENCE"] boolValue];
        presentation.supportsWorldPass=DisplayHUD && !reference;
        DisplayWorld=presentation;
        PrepareResidentTarget(device,DisplayHUD!=nil,DisplayHUD && reference,NO);
        if (DisplayHUD) ResidentStages[@"cityRenderer"]=reference ? @"scene" : @"metal";
        // SceneKitRefresh supplies the draw queue before character creation.
        // The local pack must skin on the same queue as the reviewed frames.
        presentation.commandQueue=ReviewQueue;
        ResidentReceiptURL=[out URLByAppendingPathComponent:@"resident-stages.plist"];
        if(StartupMode) SampleStartup(@"00-target-before-world");
        else RecordStage(@"00-target-before-world",scene);
    }
    // A native app yields back to the event loop after launch. A command-line
    // review must not keep launch autoreleases alive until the entire route ends.
    HSession *session=nil; @autoreleasepool {
        session=[[HSession alloc]initWithMapDirectory:map questPack:nil checkpoints:NO checkpointDirectory:nil
            scene:scene camera:cam parent:scene.rootNode worldScene:presentation hudClass:DisplayHUD?HPolygonHUD.class:HHUD.class];
    }
    HWorld *w=session.world;HCheck(w&&!session.insideLocalInterior);
    if(StartupMode) SampleStartup(@"00-outdoor-CPU-before-draw");
    else if(ResidentMode) RecordStage(@"00-outdoor-CPU-before-draw",scene);
    SCNRenderer *renderer=nil;@autoreleasepool {renderer=[SCNRenderer rendererWithDevice:device options:nil];renderer.scene=scene;renderer.pointOfView=cam;}
    if (presentation.supportsWorldPass) renderer.usesReverseZ=YES;
    if(StartupMode) {
        // Original spawn, selected roster, normal HUD and no input or camera override.
        @autoreleasepool {
            if(!DisplayHUD)renderer.overlaySKScene=session.hud;
            [session tick:1.f/60 input:(HarborInput){0} viewport:ReviewSize];
        }
        Shot(session,presentation,renderer,out,@"02-twelfth-completed-frame");
        NSDictionary *first=ResidentStages[@"01-first-completed-frame"];
        uint64_t physical=[first[@"physicalBytes"] unsignedLongLongValue];
        HCheck(physical>0);
        // The ownership census can materialize lazy SceneKit objects.
        // Run it after all scored samples and keep it out of those rows.
        if (!owners) @autoreleasepool {
            ResidentStages[@"03-post-measurement-scene-census"]=Residency(scene);
            HCheck([ResidentStages[@"03-post-measurement-scene-census"][@"sceneNodes"] unsignedIntegerValue]>1);
            if (presentation.renderer.node)
                ResidentStages[@"04-mounted-city-geometry"]=CityGeometryBacking(presentation.renderer.node);
            // Rail, garages and actors are siblings of the city renderer.
            // These nested scopes overlap and must never be added together.
            ResidentStages[@"06-mounted-scene-geometry"]=CityGeometryBacking(scene.rootNode);
            if (presentation.renderer.node && [NSProcessInfo.processInfo.environment[@"CITY_PACKED_BUILDINGS"] boolValue])
                HCheck([ResidentStages[@"04-mounted-city-geometry"][@"packedBuildingCells"] unsignedIntegerValue]>0);
        }
        printf("Harbor first complete frame: %.2f MB physical (target 300 MB), %.2f MB live heap, %.2f MB Metal, %lu cars, %lu NPCs\n",
            physical/1e6,[first[@"mallocLiveBytes"] doubleValue]/1e6,
            [first[@"deviceAllocatedBytes"] doubleValue]/1e6,(unsigned long)w.cars.count,(unsigned long)w.npcs.count);
        if (DisplayHUD) {
            HCheck([presentation.renderer respondsToSelector:@selector(encodeWorld:pass:camera:)]==presentation.supportsWorldPass);
            HCheck((presentation.renderer.node==nil)==presentation.supportsWorldPass);
            if (presentation.supportsWorldPass)
                HCheck(![scene.rootNode childNodeWithName:@"CityMap:terrain" recursively:YES]);
            SCNLight *sun=[scene.rootNode childNodeWithName:@"CityMap:sun" recursively:YES].light;
            HCheck(sun);
            CGSize size=sun.shadowMapSize;
            ResidentStages[@"cityView"]=@{@"metres":@(displayDistance),
                @"shadowWidth":@(size.width),@"shadowHeight":@(size.height),
                @"shadowMetres":@(sun.maximumShadowDistance),@"castsShadow":@(sun.castsShadow || (presentation.supportsWorldPass && sun.intensity>2))};
            if (owners || !NSProcessInfo.processInfo.environment[@"CITY_VIEW_METRES"].length) {
                HCheck(displayDistance==525 && size.width==1536 && size.height==1536);
                HCheck(sun.maximumShadowDistance==84);
            }
        }
        ResidentStages[@"presentation"]=DisplayHUD?@"triangles":@"sceneOverlay";
        HCheck(session.characterLibrary && HCharacterRoster.shared);
        HCheck([scene.rootNode childNodeWithName:@"Harbor:character:external" recursively:YES]);
        ResidentStages[@"roster"]=@{@"local":@YES, @"manifestSHA256":HCharacterRoster.shared.manifestSHA256,
                                    @"appearances":@(HCharacterRoster.shared.roles.count)};
        ResidentStages[@"scenario"]=@{@"width":@(ReviewSize.width),@"height":@(ReviewSize.height),
                                      @"cars":@(w.cars.count),@"npcs":@(w.npcs.count)};
        if (owners) {
            // Timing runs are fixed at clear noon. A night comparison must
            // also verify that the directional pass actually turns off.
            if (strcmp(argv[3],"--actor-frames"))
                HCheck([ResidentStages[@"cityView"][@"castsShadow"] boolValue]);
            if (!strcmp(argv[3],"--actor-cost") || !strcmp(argv[3],"--actor-frames")) {
                @autoreleasepool { ActorTurn(session,renderer,!strcmp(argv[3],"--actor-frames") ? out : nil); }
            } else {
                // Same spawn and frozen simulation as the first draw. Keep the
                // original camera transform for the exact return at 360 degrees.
                HCheck(w.cars.count==330 && w.npcs.count==121);
                simd_float4x4 initial=cam.simdTransform;
                for (int step=1;step<=4;step++) @autoreleasepool {
                    simd_float4x4 pose=initial;
                    if (step<4) pose=simd_mul(initial,simd_matrix4x4(simd_quaternion(step*(float)M_PI_2,(simd_float3){0,1,0})));
                    NSString *stage=[NSString stringWithFormat:@"turn-%d",90*step];
                    ShotAtPose(session,presentation,renderer,out,stage,&pose);
                    HCheck(simd_equal(cam.simdTransform.columns[3],initial.columns[3]));
                    HCheck(simd_distance(cam.simdTransform.columns[2],pose.columns[2])<1e-5f);
                }
            }
            if (presentation.supportsWorldPass) {
                ResidentStages[@"cityMetal"]=[(id)presentation.renderer metalGeometryStats];
                HCheck([ResidentStages[@"cityMetal"][@"draws"] unsignedIntegerValue]>0);
                HCheck(([ResidentStages[@"cityMetal"][@"shadowDraws"] unsignedIntegerValue]>0)==
                       [ResidentStages[@"cityView"][@"castsShadow"] boolValue]);
                // The player remains in all four cases. A draw with a zero
                // index count must not pass the actor shadow regression.
                HCheck(([ResidentStages[@"cityMetal"][@"actorShadowTriangles"] unsignedIntegerValue]>0)==
                       [ResidentStages[@"cityView"][@"castsShadow"] boolValue]);
            }
            for (id object in @[session,w,scene,renderer,presentation,presentation.renderer,
                                [session valueForKey:@"renderer"],session.characterLibrary])
                [owners addObject:object];
            DisplayHUD=nil;renderer.scene=nil;renderer.pointOfView=nil;
            ReviewPass=nil;ReviewQueue=nil;
            return 0;
        }
        if (presentation.renderer.node) RecordStreetPrefetch(presentation);
        else ResidentStages[@"cityMetal"]=[(id)presentation.renderer metalGeometryStats];
        SaveResidentStages();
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
    if (metalJourney) HCheck(!presentation.renderer.node && [[(id)presentation.renderer metalGeometryStats][@"draws"] unsignedIntegerValue]);
    NSData *before=Trace(w);uint64_t exteriorRAM=HReviewProcessMemory().physical;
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
    uint64_t interiorRAM=HReviewProcessMemory().physical;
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
    NSMutableArray *route=[NSMutableArray array];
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
        NSDictionary *anim=inside.animationReceipt;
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
    NSDictionary *bspStats=inside.renderer.metalGeometryStats;
    HCheck([bspStats[@"encodedFrames"] unsignedIntegerValue]>0 && [bspStats[@"lastDraws"] unsignedIntegerValue]>0);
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
    if (metalJourney) {
        HCheck(!outside && !presentation.renderer.node);
        HCheck([[(id)presentation.renderer metalGeometryStats][@"draws"] unsignedIntegerValue]);
    }
    if(ResidentMode){
        @autoreleasepool {
            HCheck(![session valueForKey:@"interior"]&&lobby!=presentation.renderer&&!lobbyActors.parentNode);
            ResidentStages[@"09-retired-world-owners-after-draw"]=@{@"HInteriorAlive":@(retired!=nil),@"lobbyRootsAlive":@(lobbyActors!=nil),@"lobbyWorldRendererAlive":@(lobby!=nil),@"outsideRootAlive":@(outsideRoot!=nil),@"outsideWorldRendererAlive":@(outside!=nil)};
        }SaveResidentStages();HCheck(!retired);
    }else HCheck(!retired&&!lobbyActors&&!lobby);
    uint64_t restoredRAM=HReviewProcessMemory().physical;
    // Outdoor world resumes ordinary simulation on the subsequent tick.
    [session tick:1.f/60 input:(HarborInput){0} viewport:ReviewSize];HCheck(![Trace(w) isEqual:before]);
    if(ResidentMode){
        __weak SCNRenderer *finishedRenderer=renderer;
        @autoreleasepool {renderer.scene=nil;renderer.pointOfView=nil;renderer=nil;[SCNTransaction flush];}
        HCheck(!finishedRenderer);RecordStage(@"10-active-exterior-after-renderer-release",scene);
    }
    NSDictionary *receipt=@{@"entryCameraDistance":@(entryCameraDistance),@"route":route,@"registeredViews":registeredViews,@"residentStages":ResidentStages?:@{},@"rendererReset":@(ResetRendererMode),@"exteriorBytes":@(exteriorRAM),@"interiorBytes":@(interiorRAM),@"restoredBytes":@(restoredRAM),@"frozenStateBytes":@(before.length),@"bsp":bspStats};
    NSData *report=[NSPropertyListSerialization dataWithPropertyList:receipt format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    HCheck([report writeToURL:[out URLByAppendingPathComponent:@"receipt.plist"] atomically:YES]);
    if (metalJourney) @autoreleasepool {
        // Photo mode has different targets. Keep it outside all scored
        // samples and never touch the user's last photo or evidence state.
        [session.characterLibrary waitForSkinning];
        CGImageRef photo=[presentation newWorldImageAtTime:w.elapsed scene:scene camera:cam size:CGSizeMake(960,540)];
        HCheck(photo && CGImageGetWidth(photo)==960 && CGImageGetHeight(photo)==540);
        NSURL *url=[out URLByAppendingPathComponent:@"world-photo.png"];
        CGImageDestinationRef file=CGImageDestinationCreateWithURL((__bridge CFURLRef)url,CFSTR("public.png"),1,NULL);
        HCheck(file);
        CGImageDestinationAddImage(file,photo,NULL);
        HCheck(CGImageDestinationFinalize(file));
        CFRelease(file);CGImageRelease(photo);
    }
    printf("PASS %s public entry, native BSP rooms, return and exact %luB frozen exterior-state trace\n",portal.name.UTF8String,(unsigned long)before.length);
    renderer.scene=nil;renderer.pointOfView=nil;[SCNTransaction flush];return 0;
}}

int main(int argc,char **argv){@autoreleasepool {
    HCheck(argc==3||argc==4);HTestAcquireReviewSlot();FSSetGame(@"HarborDistrict");BSPRegister(EngineRegistry.shared);
    NSURL *out=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    if (argc==4 && !strcmp(argv[3],"--character-library")) { CharacterLibraryCost(out);return 0; }
    BOOL actors=argc==4 && (!strcmp(argv[3],"--actor-cost") || !strcmp(argv[3],"--actor-frames"));
    if (!actors && (argc!=4 || strcmp(argv[3],"--display-cycle"))) return ReviewMap(argc,argv,out,nil);
    for (int cycle=1;cycle<=(actors?1:2);cycle++) @autoreleasepool {
        NSHashTable *owners=[NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory|NSPointerFunctionsObjectPointerPersonality];
        NSURL *folder=[out URLByAppendingPathComponent:[NSString stringWithFormat:@"cycle-%d",cycle] isDirectory:YES];
        int result=ReviewMap(argc,argv,folder,owners);
        if (result) return result;
        @autoreleasepool {
            [SCNTransaction flush];
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.75]];
        }
        SampleStartup(@"unloaded");
        NSArray *retained=owners.allObjects;
        NSCAssert(!retained.count,@"Retained after city teardown: %@",[retained valueForKey:@"class"]);
        ResidentStages[@"retainedOwners"]=@(retained.count);
        for (NSString *stage in @[@"01-first-completed-frame",@"02-twelfth-completed-frame",@"turn-360",@"unloaded"]) {
            NSDictionary *r=ResidentStages[stage];
            HCheck([r[@"physicalBytes"] unsignedLongLongValue]>0);
            printf("Harbor cycle %d %s %.2f MB physical, %.2f MB live heap, %.2f MB Metal\n",cycle,stage.UTF8String,
                   [r[@"physicalBytes"] doubleValue]/1e6,[r[@"mallocLiveBytes"] doubleValue]/1e6,
                   [r[@"deviceAllocatedBytes"] doubleValue]/1e6);
        }
        SaveResidentStages();
    }
    return 0;
}}
