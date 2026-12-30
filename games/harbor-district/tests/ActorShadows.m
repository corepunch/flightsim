#import "Checks.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import "../../../plugins/mesh/Mesh.h"
#import "../../../plugins/city/metal/CityMetal.h"
#import "../../../plugins/character-pack/SkeletalLocalCharacterPack.h"
#import "../cgame/HCharacterVisual.h"

@protocol HActorShadowStats <NSObject>
@property(nonatomic,readonly) simd_float3 shadowDirection;
- (NSDictionary *)metalGeometryStats;
@end

@protocol HActorShadowPerson <NSObject>
@property(nonatomic,readonly) simd_float4x4 anchor;
@property(nonatomic,readonly) BOOL hidden;
@property(nonatomic,readonly) id root;
- (void)submit:(LCActorBatch *)batch shadows:(LCActorVolumes *)shadows;
@end

@protocol HActorShadowVehicle <NSObject>
@property(nonatomic,readonly) HVehicleMetalState *metalState;
@property(nonatomic,readonly) simd_float4x4 bodyPose;
@property(nonatomic,readonly) id root, mounted;
- (void)submit:(LCActorBatch *)batch shadows:(LCActorVolumes *)shadows eye:(simd_float3)eye;
@end

@interface HVehicleArtLibrary (ActorShadowFleet)
- (HVehicleArt *)loadDirectory:(NSURL *)directory profile:(HCarModel *)model metal:(BOOL)metal error:(NSError **)error;
@end

// Draw a selected production actor in isolation, using the same mesh and
// shader in both renders. Only submission to the volume builder changes.
@interface HIsolatedActor : NSObject <LCActorSource>
@property id<HActorShadowPerson> person;
@property id<HActorShadowVehicle> vehicle;
@property simd_float3 eye;
@property BOOL castsShadow;
@end

@implementation HIsolatedActor
- (void)submitActors:(LCActorBatch *)batch shadows:(LCActorVolumes *)shadows {
    LCActorVolumes *casters = _castsShadow ? shadows : nil;
    [_person submit:batch shadows:casters];
    [_vehicle submit:batch shadows:casters eye:_eye];
}
@end

static LCMetalCity *MetalCity(WorldScene *scene) {
    LCMetalCity *city=[(id)scene.renderer valueForKey:@"metal"];
    HCheck(scene.rendersCompleteFrame && city);
    return city;
}

static NSBitmapImageRep *Frame(WorldScene *worldScene, double time, CGSize size) {
    HCheck(worldScene.rendersCompleteFrame);
    CGImageRef image=[worldScene newWorldImageAtTime:time size:size];
    HCheck(image);
    NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithCGImage:image];
    CGImageRelease(image);
    HCheck(bitmap);
    return bitmap;
}

static void PublishCamera(HRenderer *view, HWorld *world, CGSize size, simd_float4x4 pose) {
    [view publishWorld:world dt:0 viewport:size cameraPose:&pose];
}

static NSDictionary *MetalStats(HRenderer *renderer) {
    id district=[renderer valueForKey:@"district"];
    HCheck([district respondsToSelector:@selector(metalGeometryStats)]);
    NSDictionary *stats=[(id<HActorShadowStats>)district metalGeometryStats];
    HCheck([stats[@"shadowTechnique"] isEqual:@"stencilVolumes"]);
    HCheck([stats[@"actorRenderer"] isEqual:@"metal"] && [stats[@"actorDraws"] unsignedIntegerValue]>0);
    return stats;
}

static void CheckLivePose(id<HActorShadowPerson> person, NSString *identity) {
    id<HCharacterVisual> visual=[(id)person valueForKey:@"visual"];
    SkeletalLocalDirectDrawData *draw=visual.directDrawData;
    id<MeshShadowPose> pose=draw.shadowPose;
    HCheck(person && !person.hidden && !person.root && !visual.node);
    HCheck(draw.vertexBuffer && draw.staticVertexData.length && draw.elements.count);
    HCheck(isfinite(person.anchor.columns[3].y) && pose.posedJointNames.count>24);
    NSMutableData *points=[NSMutableData dataWithLength:pose.posedJointNames.count*sizeof(simd_float3)];
    BOOL valid=[pose copyPosedJointPositions:points.mutableBytes capacity:pose.posedJointNames.count];
    HCheck(valid);
    const simd_float3 *joints=points.bytes;
    float low=INFINITY,high=-INFINITY;
    for (NSUInteger i=0;i<pose.posedJointNames.count;++i) {
        HCheck(isfinite(joints[i].x)&&isfinite(joints[i].y)&&isfinite(joints[i].z));
        low=fminf(low,joints[i].y); high=fmaxf(high,joints[i].y);
    }
    fprintf(stderr,"%s joint height %.3f to %.3f m\n",identity.UTF8String,low,high);
    HCheck(high-low>1.2f && high-low<2.8f);
}

static void CheckActorCounts(HRenderer *view, NSUInteger people, NSUInteger vehicles) {
    NSDictionary *stats=MetalStats(view);
    fprintf(stderr,"Visible cast: %u walking, %u vehicles.\n",[stats[@"personCasters"] unsignedIntValue],[stats[@"vehicleCasters"] unsignedIntValue]);
    HCheck([stats[@"personCasters"] unsignedIntegerValue]>=people);
    HCheck([stats[@"vehicleCasters"] unsignedIntegerValue]>=vehicles);
}

static void CheckHull(HVehicleArt *art, simd_float4x4 pose) {
    NSData *positions=art.shadowHullPositions, *faces=art.shadowHullFaces;
    HCheck(positions.length>=4*sizeof(simd_float3) && faces.length>=4*sizeof(RCFace));
    RCShadowMesh *mesh=[RCShadowMesh points:positions.bytes count:positions.length/sizeof(simd_float3)
                                       faces:faces.bytes count:faces.length/sizeof(RCFace) closed:YES];
    RCShadowBatch *batch=[[RCShadowBatch alloc] initWithSun:simd_normalize((simd_float3){1,2,-1})];
    [batch add:mesh transform:pose];
    HCheck(batch.vertexCount && batch.isClosed);
}

static void CheckFleet(NSURL *directory) {
    NSError *error=nil;
    NSArray<HCarModel *> *profiles=[HCarModel lineupIn:directory error:&error];
    HCheck(profiles.count && !error);
    HVehicleArtLibrary *library=[HVehicleArtLibrary new];
    for (HCarModel *profile in profiles) @autoreleasepool {
        HVehicleArt *art=[library loadDirectory:directory profile:profile metal:YES error:&error];
        HCheck(art && !error && art.metalParts.count && art.metalDistantParts.count);
        CheckHull(art,matrix_identity_float4x4);
    }
    fprintf(stderr,"Closed shadow hulls for %lu car profiles.\n",(unsigned long)profiles.count);
}

static id<HActorShadowVehicle> VehicleAt(NSDictionary *vehicles, HCar *car) {
    id<HActorShadowVehicle> vehicle=vehicles[car.identifier];
    HVehicleMetalState *state=vehicle.metalState;
    HCheck(vehicle && state && !vehicle.root && !vehicle.mounted && state.art.metalParts.count);
    simd_float3 target={car.position.x,0,car.position.y};
    HCheck(simd_distance_squared(vehicle.bodyPose.columns[3].xyz,target)<4.f);
    CheckHull(state.art,vehicle.bodyPose);
    return vehicle;
}

static void CheckPersonShadow(HRenderer *view, WorldScene *worldScene, id<HActorShadowPerson> person) {
    LCMetalCity *city=MetalCity(worldScene);
    id<LCActorSource> source=city.actorSource;
    HIsolatedActor *isolated=[HIsolatedActor new];
    isolated.person=person;
    isolated.castsShadow=YES;
    city.actorSource=isolated;
    CGSize size=CGSizeMake(1170,670);
    NSBitmapImageRep *lit=Frame(worldScene,.65,size);
    NSDictionary *litStats=MetalStats(view);
    HCheck([litStats[@"personCasters"] unsignedIntegerValue] == 1);
    isolated.castsShadow=NO;
    NSBitmapImageRep *bare=Frame(worldScene,.65,size);
    NSDictionary *bareStats=MetalStats(view);
    HCheck([bareStats[@"personCasters"] unsignedIntegerValue] == 0);
    HCheck([litStats[@"actorDraws"] isEqual:bareStats[@"actorDraws"]]);
    city.actorSource=source;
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
    NSDictionary *actors=[view valueForKey:@"vehicles"];
    id<HActorShadowVehicle> vehicle=actors[car.identifier];
    HVehicleArt *art=vehicle.metalState.art;
    HVehicleFloorPan pan=art.floorPan;
    HCheck(vehicle && art && isfinite(pan.center.x)&&isfinite(pan.center.y)&&isfinite(pan.center.z));
    HCheck(isfinite(pan.extent.x)&&isfinite(pan.extent.y)&&pan.extent.x>0&&pan.extent.y>0);
}

static void CheckVehicleShadow(HWorld *world,HRenderer *view,WorldScene *worldScene,
                               id<HActorShadowStats> district,id<HActorShadowVehicle> vehicle,HCar *car) {
    simd_float3 sun=-district.shadowDirection;
    HCheck(sun.y>.05f && simd_length((simd_float2){sun.x,sun.z})>.05f);
    simd_float2 forward=HForward(car.yaw),side={-forward.y,forward.x};
    // Aim midway between the real hull silhouette and its projection onto
    // the road. A diagonal bounding-box corner may itself be outside both.
    NSNumber *ground=[world.city groundSurfaceAt:car.position];
    HCheck(ground);
    NSData *positions=vehicle.metalState.art.shadowHullPositions;
    const simd_float3 *points=positions.bytes;
    simd_float4x4 pose=vehicle.bodyPose;
    simd_float3 target=pose.columns[3].xyz;
    target.y=ground.floatValue;
    float widest=0;
    for (int axis=0;axis<2;axis++) {
        simd_float2 dir=axis ? forward : side;
        if (simd_dot(dir,sun.xz)>0) dir=-dir;
        float edge=-INFINITY,shadow=-INFINITY;
        simd_float3 tip={0};
        for (NSUInteger i=0;i<positions.length/sizeof(*points);++i) {
            simd_float3 p=simd_mul(pose,simd_make_float4(points[i],1)).xyz;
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
    CGSize size=CGSizeMake(1170,670);
    PublishCamera(view,world,size,camera.simdTransform);
    LCMetalCity *city=MetalCity(worldScene);
    id<LCActorSource> source=city.actorSource;
    HIsolatedActor *isolated=[HIsolatedActor new];
    isolated.vehicle=vehicle;
    isolated.eye=camera.simdPosition;
    city.actorSource=isolated;
    NSBitmapImageRep *bare=Frame(worldScene,1,size);
    NSDictionary *bareStats=MetalStats(view);
    HCheck([bareStats[@"vehicleCasters"] unsignedIntegerValue] == 0);
    isolated.castsShadow=YES;
    NSBitmapImageRep *lit=Frame(worldScene,1,size);
    NSDictionary *volumeStats=MetalStats(view);
    HCheck([volumeStats[@"vehicleCasters"] unsignedIntegerValue] == 1 && [volumeStats[@"volumeBytes"] unsignedIntegerValue] > 0);
    HCheck([volumeStats[@"actorDraws"] isEqual:bareStats[@"actorDraws"]]);
    city.actorSource=source;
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

static void CheckRoad(HWorld *world, HRenderer *view, WorldScene *scene, HCar *sedan, id<HActorShadowVehicle> vehicle) {
    // At 60 m, four vehicles are closer than the one over the sampled texel.
    NSMutableArray *cars=[NSMutableArray arrayWithObject:sedan];
    for (int i=1;i<=4;++i)
        [cars addObject:[[HCar alloc] initWithID:[NSString stringWithFormat:@"closer-%d",i]
            position:sedan.position+(simd_float2){6,i*6} yaw:0 style:0 model:HCarModel.sedan]];
    simd_float3 target=vehicle.bodyPose.columns[3].xyz;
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
    LCMetalCity *city=MetalCity(scene);
    HCheck(queue && pass.colorAttachments[0].texture && pass.depthAttachment.texture);
    id<LCActorSource> source=city.actorSource;
    city.actorSource=nil; // Measure the road under the body, including its floor pan.
    // Reverse-Z, 90 degree field of view, controlled white sky or sun.
    LCMetalView frame={.eye=pose,.projection={.columns={{1,0,0,0},{0,1,0,0},{0,0,0,-1},{0,0,.1f,0}}},
                       .sunDirection={0,1,0},.fillDirection={1,0,0,0},.fog={115,525,2.4f,0},
                       .shadowDistance=84,.viewDistance=525};
    float sky[2],direct[2];
    for (int i=0;i<2;++i) {
        world.cars=cars;
        PublishCamera(view,world,CGSizeMake(side,side),pose);
        HCheck([[view valueForKey:@"floorPans"] length]==cars.count*sizeof(LCShadePan));
        frame.ambient=(simd_float4){1,1,1,1}; frame.sun=0;
        sky[i]=RoadRadiance(city,queue,pass,frame);
        frame.ambient=0; frame.sun=(simd_float4){1,1,1,1};
        direct[i]=RoadRadiance(city,queue,pass,frame);
        if (!i) [cars removeObjectAtIndex:0];
    }
    city.actorSource=source;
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
        // A freestanding camera authors the same fixture poses. The live
        // renderer and capture use the published matrices without a scene.
        SCNNode *camera=[SCNNode node];
        camera.camera=[SCNCamera camera];
        camera.camera.fieldOfView=47;
        WorldScene *worldScene=[[WorldScene alloc] initWithParent:nil device:device];
        worldScene.commandQueue=[device newCommandQueue];
        HCheck(worldScene.commandQueue);
        worldScene.supportsWorldPass=YES;
        HRenderer *view=[[HRenderer alloc] initWithWorld:world scene:nil camera:camera
                                                 parent:nil worldScene:worldScene];
        HCheck(view && !view.scene && worldScene.rendersCompleteFrame);
        HCheck(MetalCity(worldScene).actorSource==(id<LCActorSource>)view);
        CGSize size = CGSizeMake(1170, 670);
        camera.simdPosition = (simd_float3){-119.8, 3.2, 67.2};
        [camera simdLookAt:(simd_float3){-121.5, 1.18, 60.4} up:(simd_float3){0, 1, 0} localFront:(simd_float3){0, 0, -1}];
        simd_float4x4 near=camera.simdTransform;
        [view publishWorld:world dt:1.f/30 viewport:size cameraPose:&near];
        NSDictionary *vehicles=[view valueForKey:@"vehicles"];
        id<HActorShadowVehicle> sedanActor=VehicleAt(vehicles,sedan);
        HCheck(VehicleAt(vehicles,bus1) && VehicleAt(vehicles,bus2));
        HCheck(vehicles.count>=3);
        id<HActorShadowPerson> player=[view valueForKey:@"player"];
        NSDictionary *people=[view valueForKey:@"people"];
        CheckLivePose(player,@"player");
        CheckLivePose(people[local.identifier],local.identifier);
        CheckLivePose(people[woman.identifier],woman.identifier);
        camera.simdPosition=(simd_float3){-120,42,76};
        [camera simdLookAt:(simd_float3){-120,0,62} up:(simd_float3){0,0,-1} localFront:(simd_float3){0,0,-1}];
        PublishCamera(view,world,size,camera.simdTransform);
        NSBitmapImageRep *frame = Frame(worldScene,0.65,size);
        CheckActorCounts(view,3,3);
        PublishCamera(view,world,size,near);
        NSData *data = [frame representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        HCheck([data writeToURL:[out URLByAppendingPathComponent:@"Harbor-Production-Actor-Volumes.png"] atomically:NO]);
        CheckPersonShadow(view,worldScene,player);
        CheckFloorPan(view,sedan); CheckFloorPan(view,bus1); CheckFloorPan(view,bus2);
        id<HActorShadowStats> district=(id<HActorShadowStats>)[view valueForKey:@"district"];
        CheckVehicleShadow(world,view,worldScene,district,sedanActor,sedan);
        CheckRoad(world,view,worldScene,sedan,sedanActor);
        puts("PASS: native player and pedestrian pose casters, sedan and both bus hull casters, pedestrian and vehicle shadow pixels, and authored floor pans.");
    }
}
