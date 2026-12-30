#import "Checks.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import "../../../plugins/mesh/Mesh.h"
#import "../../../plugins/city/metal/CityMetal.h"

@protocol HActorShadowStats <NSObject>
@property(nonatomic,readonly) simd_float3 shadowDirection;
- (NSDictionary *)metalGeometryStats;
@end

static NSBitmapImageRep *Frame(WorldScene *worldScene, HRenderer *view, double time, CGSize size) {
    CGImageRef image=[worldScene newWorldImageAtTime:time scene:view.scene camera:view.camera size:size];
    HCheck(image);
    NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithCGImage:image];
    CGImageRelease(image);
    HCheck(bitmap);
    return bitmap;
}

static NSDictionary *MetalStats(HRenderer *renderer) {
    id district=[renderer valueForKey:@"district"];
    HCheck([district respondsToSelector:@selector(metalGeometryStats)]);
    NSDictionary *stats=[(id<HActorShadowStats>)district metalGeometryStats];
    HCheck(stats[@"shadowTechnique"] && [stats[@"shadowTechnique"] isEqual:@"stencilVolumes"]);
    return stats;
}

static SCNNode *PoseNode(SCNNode *root) {
    __block SCNNode *result=nil;
    [root enumerateHierarchyUsingBlock:^(SCNNode *node, BOOL *stop) {
        if (MeshShadowPoseForNode(node)) { result=node; *stop=YES; }
    }];
    return result;
}

static void CheckLivePose(SCNNode *root) {
    SCNNode *node=PoseNode(root);
    id<MeshShadowPose> pose=MeshShadowPoseForNode(node);
    HCheck(node && pose && pose.posedJointNames.count>24);
    NSMutableData *points=[NSMutableData dataWithLength:pose.posedJointNames.count*sizeof(simd_float3)];
    BOOL valid=[pose copyPosedJointPositions:points.mutableBytes capacity:pose.posedJointNames.count];
    HCheck(valid);
    const simd_float3 *joints=points.bytes;
    float low=INFINITY,high=-INFINITY;
    for (NSUInteger i=0;i<pose.posedJointNames.count;++i) {
        HCheck(isfinite(joints[i].x)&&isfinite(joints[i].y)&&isfinite(joints[i].z));
        low=fminf(low,joints[i].y); high=fmaxf(high,joints[i].y);
    }
    fprintf(stderr,"%s joint height %.3f to %.3f m\n",root.name.UTF8String,low,high);
    HCheck(high-low>1.2f && high-low<2.8f);
}

static void CheckActorCounts(HRenderer *view, NSUInteger people, NSUInteger vehicles) {
    NSDictionary *stats=MetalStats(view);
    fprintf(stderr,"Visible cast: %u walking, %u vehicles.\n",[stats[@"personCasters"] unsignedIntValue],[stats[@"vehicleCasters"] unsignedIntValue]);
    HCheck([stats[@"personCasters"] unsignedIntegerValue]>=people);
    HCheck([stats[@"vehicleCasters"] unsignedIntegerValue]>=vehicles);
}

static NSArray<SCNNode *> *VehicleRoots(SCNNode *scene) {
    return [scene childNodesPassingTest:^BOOL(SCNNode *node, BOOL *stop) {
        return MeshShadowPositions(node)!=nil && MeshShadowFaces(node)!=nil;
    }];
}

static void CheckHull(SCNNode *node) {
    NSData *positions=MeshShadowPositions(node), *faces=MeshShadowFaces(node);
    HCheck(positions.length>=4*sizeof(simd_float3) && faces.length>=4*sizeof(RCFace));
    RCShadowMesh *mesh=[RCShadowMesh points:positions.bytes count:positions.length/sizeof(simd_float3)
                                       faces:faces.bytes count:faces.length/sizeof(RCFace) closed:YES];
    RCShadowBatch *batch=[[RCShadowBatch alloc] initWithSun:simd_normalize((simd_float3){1,2,-1})];
    [batch add:mesh transform:node.simdWorldTransform];
    HCheck(batch.vertexCount && batch.isClosed);
}

static void CheckFleet(NSURL *directory) {
    NSError *error=nil;
    NSArray<HCarModel *> *profiles=[HCarModel lineupIn:directory error:&error];
    HCheck(profiles.count && !error);
    HVehicleArtLibrary *library=[HVehicleArtLibrary new];
    for (HCarModel *profile in profiles) @autoreleasepool {
        HVehicleArt *art=[library loadDirectory:directory profile:profile error:&error];
        HCheck(art && !error);
        SCNNode *root=SCNNode.node;
        HVehicleMounted *mounted=[art mountOn:root paint:0x407786 disc:0 livery:1 wear:3];
        HCheck(mounted);
        CheckHull(root);
    }
    fprintf(stderr,"Closed shadow hulls for %lu car profiles.\n",(unsigned long)profiles.count);
}

static SCNNode *VehicleRootAt(SCNNode *scene, HCar *car) {
    simd_float3 target={car.position.x,0,car.position.y};
    SCNNode *best=nil; float nearest=INFINITY;
    for (SCNNode *node in VehicleRoots(scene)) {
        float distance=simd_distance_squared(node.simdWorldPosition,target);
        if (distance<nearest) { nearest=distance; best=node; }
    }
    HCheck(best && nearest<4.f);
    CheckHull(best);
    return best;
}

static NSArray<SCNNode *> *PoseNodes(SCNNode *scene) {
    return [scene childNodesPassingTest:^BOOL(SCNNode *node, BOOL *stop) {
        return MeshShadowPoseForNode(node)!=nil;
    }];
}

static NSArray<SCNNode *> *HideOthers(SCNNode *scene, SCNNode *keep, NSMutableArray<NSNumber *> **oldStates) {
    NSArray *nodes=[PoseNodes(scene) arrayByAddingObjectsFromArray:VehicleRoots(scene)];
    NSMutableArray *hiddenNodes=[NSMutableArray array], *states=[NSMutableArray array];
    for (SCNNode *node in nodes) if (node!=keep) {
        [hiddenNodes addObject:node]; [states addObject:@(node.hidden)]; node.hidden=YES;
    }
    *oldStates=states;
    return hiddenNodes;
}

static void RestoreOthers(NSArray<SCNNode *> *nodes, NSArray<NSNumber *> *states) {
    for (NSUInteger i=0;i<nodes.count;++i) nodes[i].hidden=states[i].boolValue;
}

static void CheckPersonShadow(HRenderer *view, WorldScene *worldScene, SCNNode *scene, SCNNode *personRoot) {
    NSMutableArray<NSNumber *> *oldStates=nil;
    NSArray<SCNNode *> *hidden=HideOthers(scene,personRoot,&oldStates);
    CGSize size=CGSizeMake(1170,670);
    personRoot.hidden=NO;
    NSBitmapImageRep *lit=Frame(worldScene,view,.65,size);
    NSDictionary *litStats=MetalStats(view);
    HCheck([litStats[@"personCasters"] unsignedIntegerValue] == 1);
    id<MeshShadowPose> pose=MeshShadowPoseForNode(personRoot);
    MeshSetShadowPose(personRoot,nil);
    NSBitmapImageRep *bare=Frame(worldScene,view,.65,size);
    NSDictionary *bareStats=MetalStats(view);
    HCheck([bareStats[@"personCasters"] unsignedIntegerValue] == 0);
    MeshSetShadowPose(personRoot,pose);
    RestoreOthers(hidden,oldStates);
    // Sample pavement on the sun-opposite side of the boots, outside the body.
    int total=0,dark=0;
    for(int y=size.height*.85;y<size.height;y+=3) for(int x=size.width*.66;x<size.width*.88;x+=3) {
        CGFloat road=[bare colorAtX:x y:y].greenComponent;
        if([lit colorAtX:x y:y].greenComponent<road*.8)dark++;
        total++;
    }
    fprintf(stderr,"Pedestrian %d / %d pavement samples.\n",dark,total);
    NSCAssert(dark>total*.12,@"Missing production pedestrian shadow on sunlit asphalt (%d/%d samples)",dark,total);
}

static void CheckFloorPan(HRenderer *view,HCar *car) {
    NSDictionary *mounted=[view valueForKey:@"vehicles"];
    id vehicle=mounted[car.identifier];
    HVehicleArt *art=[vehicle valueForKey:@"art"];
    HVehicleFloorPan pan=art.floorPan;
    HCheck(vehicle && art && isfinite(pan.center.x)&&isfinite(pan.center.y)&&isfinite(pan.center.z));
    HCheck(isfinite(pan.extent.x)&&isfinite(pan.extent.y)&&pan.extent.x>0&&pan.extent.y>0);
}

static void CheckVehicleShadow(HWorld *world,HRenderer *view,WorldScene *worldScene,SCNNode *scene,
                               id<HActorShadowStats> district,SCNNode *vehicleRoot,HCar *car) {
    simd_float3 sun=-district.shadowDirection;
    HCheck(sun.y>.05f && simd_length((simd_float2){sun.x,sun.z})>.05f);
    simd_float2 forward=HForward(car.yaw),side={-forward.y,forward.x};
    // Aim midway between the real hull silhouette and its projection onto
    // the road. A diagonal bounding-box corner may itself be outside both.
    NSNumber *ground=[world.city groundSurfaceAt:car.position];
    HCheck(ground);
    NSData *positions=MeshShadowPositions(vehicleRoot),*faces=MeshShadowFaces(vehicleRoot);
    const simd_float3 *points=positions.bytes;
    simd_float3 target=vehicleRoot.simdWorldPosition;
    target.y=ground.floatValue;
    float widest=0;
    for (int axis=0;axis<2;axis++) {
        simd_float2 dir=axis ? forward : side;
        if (simd_dot(dir,sun.xz)>0) dir=-dir;
        float edge=-INFINITY,shadow=-INFINITY;
        simd_float3 tip={0};
        for (NSUInteger i=0;i<positions.length/sizeof(*points);++i) {
            simd_float3 p=simd_mul(vehicleRoot.simdWorldTransform,simd_make_float4(points[i],1)).xyz;
            edge=fmaxf(edge,simd_dot(p.xz,dir));
            p-=sun*((p.y-ground.floatValue)/sun.y);
            float projected=simd_dot(p.xz,dir);
            if(projected>shadow) {shadow=projected;tip=p;}
        }
        if(shadow-edge>widest) {
            widest=shadow-edge;
            target=tip;
            target.xz-=.5f*widest*dir;
        }
    }
    HCheck(widest>.35f);
    SCNNode *camera=view.camera;
    camera.simdPosition=target+(simd_float3){0,10,.01f};
    [camera simdLookAt:target up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
    camera.camera.fieldOfView=47;
    NSMutableArray<NSNumber *> *oldStates=nil;
    NSArray<SCNNode *> *hidden=HideOthers(scene,vehicleRoot,&oldStates);
    MeshSetShadowHull(vehicleRoot,nil,nil);
    NSBitmapImageRep *bare=Frame(worldScene,view,1,CGSizeMake(1170,670));
    NSDictionary *bareStats=MetalStats(view);
    HCheck([bareStats[@"vehicleCasters"] unsignedIntegerValue] == 0);
    MeshSetShadowHull(vehicleRoot,positions,faces);
    NSBitmapImageRep *lit=Frame(worldScene,view,1,CGSizeMake(1170,670));
    NSDictionary *volumeStats=MetalStats(view);
    HCheck([volumeStats[@"vehicleCasters"] unsignedIntegerValue] == 1 && [volumeStats[@"volumeBytes"] unsignedIntegerValue] > 0);
    RestoreOthers(hidden,oldStates);
    NSUInteger total=0,dark=0;
    for(int y=bare.pixelsHigh/2-8;y<=bare.pixelsHigh/2+8;y+=2)
        for(int x=bare.pixelsWide/2-8;x<=bare.pixelsWide/2+8;x+=2) {
            CGFloat road=[bare colorAtX:x y:y].greenComponent;
            if([lit colorAtX:x y:y].greenComponent<road*.65)dark++;
            total++;
        }
    fprintf(stderr,"Vehicle %lu / %lu pavement samples.\n",(unsigned long)dark,(unsigned long)total);
    NSCAssert(dark>total*.12,@"Missing direct vehicle volume shadow on pavement (%lu/%lu samples)",
              (unsigned long)dark,(unsigned long)total);
}

// Isolate the two contributions at the real road texel. The normal city
// pass uses an sRGB attachment. Decode the stored channel before comparing.
static float RoadRadiance(LCMetalCity *city, id<MTLCommandQueue> queue,
                          MTLRenderPassDescriptor *pass, LCMetalView frame) {
    id<MTLCommandBuffer> command=[queue commandBuffer];
    [city render:command pass:pass view:frame];
    [command commit];
    [command waitUntilCompleted];
    HCheck(command.status==MTLCommandBufferStatusCompleted);
    id<MTLTexture> tex=pass.colorAttachments[0].texture;
    uint8_t pixel[4];
    [tex getBytes:pixel bytesPerRow:4 fromRegion:MTLRegionMake2D(tex.width/2,tex.height/2,1,1) mipmapLevel:0];
    float g=pixel[1]/255.f;
    return g<=.04045f ? g/12.92f : powf((g+.055f)/1.055f,2.4f);
}

static void CheckRoad(HWorld *world, HRenderer *view, WorldScene *scene, HCar *sedan, SCNNode *vehicle) {
    // At 60 m, four vehicles are closer than the one over the sampled texel.
    NSMutableArray *cars=[NSMutableArray arrayWithObject:sedan];
    for (int i=1;i<=4;++i)
        [cars addObject:[[HCar alloc] initWithID:[NSString stringWithFormat:@"closer-%d",i]
            position:sedan.position+(simd_float2){6,i*6} yaw:0 style:0 model:HCarModel.sedan]];
    simd_float3 target=vehicle.simdWorldPosition;
    view.camera.simdPosition=target+(simd_float3){0,48,36};
    [view.camera simdLookAt:target up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
    simd_float4x4 pose=view.camera.simdTransform;
    const NSUInteger side=256;
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB
        width:side height:side mipmapped:NO];
    d.usage=MTLTextureUsageRenderTarget;
    d.storageMode=MTLStorageModeShared;
    MTLRenderPassDescriptor *pass=MTLRenderPassDescriptor.renderPassDescriptor;
    pass.colorAttachments[0].texture=[scene.device newTextureWithDescriptor:d];
    pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    d.pixelFormat=MTLPixelFormatDepth32Float;
    d.storageMode=MTLStorageModePrivate;
    pass.depthAttachment.texture=[scene.device newTextureWithDescriptor:d];
    pass.depthAttachment.loadAction=MTLLoadActionClear;
    id<MTLCommandQueue> queue=[scene.device newCommandQueue];
    LCMetalCity *city=[(id)scene.renderer valueForKey:@"metal"];
    HCheck(city && queue && pass.colorAttachments[0].texture && pass.depthAttachment.texture);
    // Reverse-Z, 90 degree field of view, controlled white sky or sun.
    LCMetalView frame={.eye=pose,.projection={.columns={{1,0,0,0},{0,1,0,0},{0,0,0,-1},{0,0,.1f,0}}},
                       .sunDirection={0,1,0},.fillDirection={1,0,0,0},.fog={115,525,2.4f,0},
                       .shadowDistance=84,.viewDistance=525};
    float sky[2],direct[2];
    for (int i=0;i<2;++i) {
        world.cars=cars;
        [view updateWorld:world dt:0 viewport:CGSizeMake(side,side) cameraPose:&pose];
        HCheck([[view valueForKey:@"floorPans"] length]==cars.count*sizeof(LCShadePan));
        frame.ambient=(simd_float4){1,1,1,1}; frame.sun=0;
        sky[i]=RoadRadiance(city,queue,pass,frame);
        frame.ambient=0; frame.sun=(simd_float4){1,1,1,1};
        direct[i]=RoadRadiance(city,queue,pass,frame);
        if (!i) [cars removeObjectAtIndex:0];
    }
    fprintf(stderr,"Distant floor pan, linear green under / clear: sky %.4f/%.4f, direct %.4f/%.4f\n",
            sky[0],sky[1],direct[0],direct[1]);
    HCheck(sky[1]>.01f && sky[0]<sky[1]*.65f);
    HCheck(direct[1]>.01f && fabsf(direct[0]-direct[1])<.001f);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        HCheck(argc > 1);
        NSURL *out = [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        HWorld *world = HTestWorld();
        NSError *error=nil;
        NSURL *directory=[HDataDirectory() URLByAppendingPathComponent:@"vehicles"];
        CheckFleet(directory);
        NSArray<HCarModel *> *buses=[HCarModel busesIn:directory error:&error];
        HCheck(buses.count==2 && !error);
        HCar *sedan=[[HCar alloc] initWithID:@"actor-shadow-sedan" position:(simd_float2){-121.8,60.2}
            yaw:M_PI_2 style:0 model:HCarModel.sedan];
        HCar *bus1=[[HCar alloc] initWithID:@"actor-shadow-bus1" position:(simd_float2){-153,68}
            yaw:M_PI_2 style:0 model:buses[0]];
        HCar *bus2=[[HCar alloc] initWithID:@"actor-shadow-bus2" position:(simd_float2){-86,54}
            yaw:M_PI_2 style:1 model:buses[1]];
        world.cars=@[sedan,bus1,bus2];
        world.player.position=(simd_float2){-120,62};
        HPerson *local=[[HPerson alloc] initWithID:@"actor-shadow-local" position:(simd_float2){-124,64}
            yaw:0 appearance:@"local"];
        HPerson *woman=[[HPerson alloc] initWithID:@"actor-shadow-woman" position:(simd_float2){-117,65}
            yaw:M_PI appearance:@"woman"];
        world.npcs=@[local,woman];
        world.photoMode = NO;

        id<MTLDevice> device=MTLCreateSystemDefaultDevice();
        HCheck(device);
        SCNScene *liveScene=[SCNScene scene];
        SCNNode *camera=[SCNNode node];
        [liveScene.rootNode addChildNode:camera];
        WorldScene *worldScene=[[WorldScene alloc] initWithParent:liveScene.rootNode device:device];
        worldScene.supportsWorldPass=YES;
        HRenderer *view=[[HRenderer alloc] initWithWorld:world scene:liveScene camera:camera
                                                 parent:liveScene.rootNode worldScene:worldScene];
        HCheck(view && worldScene.supportsWorldPass);
        [view updateWorld:world dt:1.f/30 viewport:CGSizeMake(1170,670)];
        view.camera.simdPosition = (simd_float3){-119.8, 3.2, 67.2};
        [view.camera simdLookAt:(simd_float3){-121.5, 1.18, 60.4} up:(simd_float3){0, 1, 0} localFront:(simd_float3){0, 0, -1}];
        view.camera.camera.fieldOfView = 47;
        SCNNode *scene = view.scene.rootNode;
        SCNNode *playerRoot=[scene childNodeWithName:@"Harbor:pedestrian:player" recursively:YES];
        SCNNode *player=PoseNode(playerRoot);
        SCNNode *sedanRoot=VehicleRootAt(scene,sedan);
        HCheck(VehicleRootAt(scene,bus1) && VehicleRootAt(scene,bus2));
        HCheck(VehicleRoots(scene).count>=3);
        HCheck(playerRoot && player);
        CheckLivePose(playerRoot);
        CheckLivePose([scene childNodeWithName:@"Harbor:pedestrian:actor-shadow-local" recursively:YES]);
        CheckLivePose([scene childNodeWithName:@"Harbor:pedestrian:actor-shadow-woman" recursively:YES]);
        HCheck([player.parentNode.name hasPrefix:@"Harbor:pedestrian:"]);
        HCheck(player.parentNode.childNodes.count==1);
        for (SCNNode *child in sedanRoot.childNodes)
            HCheck(![child.name containsString:@"contact"] && ![child.geometry isKindOfClass:SCNPlane.class]);

        CGSize size = CGSizeMake(1170, 670);
        simd_float4x4 near=view.camera.simdTransform;
        view.camera.simdPosition=(simd_float3){-120,42,76};
        [view.camera simdLookAt:(simd_float3){-120,0,62} up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
        NSBitmapImageRep *frame = Frame(worldScene,view,0.65,size);
        CheckActorCounts(view,3,3);
        view.camera.simdTransform=near;
        HCheck(![scene childNodesPassingTest:^BOOL(SCNNode *node,BOOL *stop) {
            return [node.light.type isEqual:SCNLightTypeDirectional] && node.light.castsShadow;
        }].count);
        NSData *data = [frame representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        HCheck([data writeToURL:[out URLByAppendingPathComponent:@"Harbor-Production-Actor-Volumes.png"] atomically:NO]);
        CheckPersonShadow(view,worldScene,scene,player);
        CheckFloorPan(view,sedan); CheckFloorPan(view,bus1); CheckFloorPan(view,bus2);
        id<HActorShadowStats> district=(id<HActorShadowStats>)[view valueForKey:@"district"];
        CheckVehicleShadow(world,view,worldScene,scene,district,sedanRoot,sedan);
        CheckRoad(world,view,worldScene,sedan,sedanRoot);
        puts("PASS: production player and pedestrian pose casters, sedan and both bus hull casters, pedestrian and vehicle shadow pixels, and authored floor pans.");
    }
}
