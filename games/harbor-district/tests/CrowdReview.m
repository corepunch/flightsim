#import "Checks.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <mach/mach.h>

// Native, repeatable population and rendering benchmark. Cameras are real
// gameplay views, not scenes populated by the test. Report separate simulation,
// presentation, synchronized GPU frame timings and resident footprint.
static NSUInteger MemoryMiB(void) {
    task_vm_info_data_t info = {0};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO,(task_info_t)&info,&count) != KERN_SUCCESS) return 0;
    return info.phys_footprint / (1024*1024);
}

static double Milliseconds(double start) { return (CACurrentMediaTime()-start)*1000.0; }
static NSSet<NSString *> *MountedPeople(HRenderer *view) {
    NSMutableSet *ids=[NSMutableSet set];
    [view.scene.rootNode enumerateChildNodesUsingBlock:^(SCNNode *node,BOOL *stop) {
        if ([node.name hasPrefix:@"Harbor:pedestrian:"]) [ids addObject:node.name];
    }];
    return ids;
}

static void Review(NSString *label, HWorld *world, HRenderer *view, SCNRenderer *renderer, NSURL *output,
                   simd_float2 position, float yaw, double *clock, int settleFrames) {
    // Relocate the player only in this test harness to exercise the actual
    // runtime's streaming/promotion rules at several places in the city.
    [world.player enter:HActivityOnFoot vehicle:nil at:position];
    world.cameraYaw = yaw;
    const CGSize size = {1280,720};
    for (int i=0;i<settleFrames;i++) @autoreleasepool {
        [world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
    }
    id<MTLDevice> device = renderer.device;
    id<MTLCommandQueue> queue = [device newCommandQueue];
    MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
        width:size.width height:size.height mipmapped:NO];
    desc.usage = MTLTextureUsageRenderTarget; desc.storageMode=MTLStorageModePrivate;
    id<MTLTexture> tex = [device newTextureWithDescriptor:desc];
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=tex;
    pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    double simulation=0,presentation=0,render=0,gpu=0,peak=0;
    NSUInteger mounts=0,evictions=0,peakRigs=0;
    NSSet<NSString *> *previous=nil;
    const int warmup=12, measure=60;
    for (int i=0;i<warmup+measure;i++) @autoreleasepool {
        double begin = CACurrentMediaTime();
        [world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
        double tick=Milliseconds(begin); begin=CACurrentMediaTime();
        [view updateWorld:world dt:1.f/60 viewport:size];
        [SCNTransaction flush];
        double present=Milliseconds(begin); begin=CACurrentMediaTime();
        id<MTLCommandBuffer> command=[queue commandBuffer];
        [renderer renderAtTime:(*clock+=1.f/60) viewport:(CGRect){CGPointZero,size}
                 commandBuffer:command passDescriptor:pass];
        [command commit]; [command waitUntilCompleted];
        HCheck(command.status==MTLCommandBufferStatusCompleted);
        double frame=Milliseconds(begin);
        if (i>=warmup) {
            simulation+=tick; presentation+=present; render+=frame;
            gpu+=(command.GPUEndTime-command.GPUStartTime)*1000;
            peak=fmax(peak,tick+present+frame);
            // Outside the timed region: distinguish actually mounted rigs
            // from draw eligibility, and count boundary allocation churn.
            NSSet *current=MountedPeople(view);
            if(previous) {
                NSMutableSet *added=[current mutableCopy],*removed=[previous mutableCopy];
                [added minusSet:previous];[removed minusSet:current];
                mounts+=added.count;evictions+=removed.count;
            }
            peakRigs=MAX(peakRigs,current.count);previous=current;
        }
    }
    NSUInteger count[3]={0},carCount[3]={0};
    float radii[]={30,50,80};
    for (HPerson *p in world.npcs) if (p.activity==HActivityOnFoot)
        for (int i=0;i<3;i++) if (simd_distance(p.position,world.player.position)<radii[i]) ++count[i];
    for (HCar *car in world.cars)
        for (int i=0;i<3;i++) if (simd_distance(car.position,world.player.position)<radii[i]) ++carCount[i];
    NSArray<SCNNode *> *people=[view.scene.rootNode childNodesPassingTest:^BOOL(SCNNode *node,BOOL *stop) {
        return [node.name hasPrefix:@"Harbor:pedestrian:"] && !node.hidden;
    }];
    NSUInteger visible=0;
    for (SCNNode *p in people) if ([renderer isNodeInsideFrustum:p withPointOfView:view.camera]) ++visible;
    printf("%s population=%lu nearby30/50/80=%lu/%lu/%lu cars=%lu nearby=%lu/%lu/%lu drawnEligible=%lu inFrustum=%lu peakRigs=%lu mounts=%lu evictions=%lu tick_ms=%.2f presentation_ms=%.2f frame_ms=%.2f GPU_ms=%.2f peak_total_ms=%.2f footprint_MiB=%lu\n",
           label.UTF8String,world.npcs.count,count[0],count[1],count[2],world.cars.count,carCount[0],carCount[1],carCount[2],people.count,visible,
           peakRigs,mounts,evictions,simulation/measure,presentation/measure,render/measure,gpu/measure,peak,MemoryMiB());
    fflush(stdout);
    NSImage *image=[renderer snapshotAtTime:*clock withSize:size antialiasingMode:SCNAntialiasingModeNone];
    if(getenv("HARBOR_FACADE_AUDIT")) HAuditFacadeIdentity(label,(LCCityMap *)world.city,renderer,output,size);
    NSBitmapImageRep *bitmap=[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
    NSData *png=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    HCheck([png writeToURL:[output URLByAppendingPathComponent:[label stringByAppendingPathExtension:@"png"]] atomically:YES]);
}

// Old-town review uses a measured public pedestrian node, not an arbitrary
// teleport into the map. Assert both views of the neutral follow boom using
// real runtime collision/terrain (including low projections and rail fit).
static void ValidateOldTownObserver(HWorld *world, HRenderer *view, simd_float2 position, float yaw) {
    NSNumber *ground=[world.city groundSurfaceAt:position];
    HCheck(ground && [world.city contains:position margin:.38f]);
    HCheck(![world.city blocks:position radius:.38f altitude:-INFINITY travelHeight:ground]);
    for (int i=0;i<2;++i) {
        float heading=yaw+i*(float)M_PI;
        simd_float3 forward={sinf(heading),0,-cosf(heading)};
        simd_float3 base={position.x,ground.floatValue,position.y};
        HarborCameraFrame frame=HarborFollowCameraFrame(HarborFollowCameraMake(),base,forward,0);
        simd_float3 desired=frame.focus+frame.boom;
        HCheck(simd_distance([view followEye:frame world:world],desired)<.02f);
    }
    printf("PASS old-town public observer (%.3f,%.3f), both full follow booms clear\n",position.x,position.y);
}

// Exercise the real playback and city sun with a stationary actor. Rotate
// the camera without moving the actor or advancing the simulation clock.
static void CheckCharacterVisibility(HWorld *world, HRenderer *view) {
    SCNNode *root = [view.scene.rootNode childNodeWithName:@"Harbor:pedestrian:player" recursively:YES];
    SCNNode *mesh = root.childNodes.firstObject;
    SCNNode *sun = [view.scene.rootNode childNodeWithName:@"CityMap:sun" recursively:YES];
    HCheck(mesh && sun.light.castsShadow);
    simd_float3 center = root.simdWorldPosition + (simd_float3){0,.9f,0};
    simd_float3 ray = sun.simdWorldFront;
    simd_float3 forward = simd_normalize((simd_float3){ray.x,0,ray.z});
    simd_float3 across = {forward.z,0,-forward.x};
    SCNNode *camera = view.camera;
    camera.camera.fieldOfView = 50;
    void (^look)(simd_float3,simd_float3,CGSize,float) = ^(simd_float3 eye,simd_float3 target,CGSize size,float dt) {
        camera.simdPosition = eye;
        [camera simdLookAt:target up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
        simd_float4x4 pose = camera.simdTransform;
        [view publishWorld:world dt:dt viewport:size cameraPose:&pose];
    };
    CGSize narrow = CGSizeMake(400,1000), wide = CGSizeMake(1000,400);
    simd_float3 eye = center - 8*forward;
    look(eye,center,narrow,1.f/60);
    HCheck(!root.hidden);
    SCNGeometry *retained = mesh.geometry;
    NSDictionary *first = [view characterReceiptForIdentity:@"player"];
    for (int i=0;i<8;i++) {
        look(eye,eye-forward,narrow,1.f/60);
        HCheck(root.hidden && mesh.geometry == retained);
    }
    NSDictionary *hidden = [view characterReceiptForIdentity:@"player"];
    HCheck(![hidden[@"phase"] isEqual:first[@"phase"]]);
    look(eye,center,narrow,0);
    NSDictionary *revealed = [view characterReceiptForIdentity:@"player"];
    HCheck(!root.hidden && [hidden[@"phase"] isEqual:revealed[@"phase"]]);
    if ([hidden[@"provider"] isEqual:@"external"]) {
        HCheck([hidden[@"worldPose"] isEqual:revealed[@"worldPose"]]);
        HCheck(retained && mesh.geometry != retained);
    }

    // From the side, the body misses the narrow frame but rays from it
    // enter the view. Turning away from the shadow must reject the same body.
    simd_float3 target = center + 8*ray;
    look(target - 8*across,target,narrow,1.f/60);
    HCheck(!root.hidden);
    target = center - 5*forward;
    look(target - 8*across,target,narrow,1.f/60);
    HCheck(root.hidden);
    look(target - 8*across,target,wide,1.f/60);
    HCheck(!root.hidden);
    puts("PASS offscreen mesh reuse, animation reentry, shadow casters and viewport changes");
}

static void CheckIdleVariation(void) {
    HSkinnedPerson *first = [HSkinnedPerson make:@"street"], *second = [HSkinnedPerson make:@"street"];
    HCheck(first && second);
    HPerson *a = [[HPerson alloc] initWithID:@"idle-crowd-17" position:(simd_float2){0,0} yaw:0 appearance:@"street"];
    HPerson *b = [[HPerson alloc] initWithID:@"idle-crowd-43" position:(simd_float2){0,0} yaw:0 appearance:@"street"];
    [first apply:a driverTake:nil progress:0 dt:1.f/60];
    [second apply:b driverTake:nil progress:0 dt:1.f/60];
    SCNAnimationPlayer *pa = [first.skeleton animationPlayerForKey:@"Harbor:locomotion:idle"];
    SCNAnimationPlayer *pb = [second.skeleton animationPlayerForKey:@"Harbor:locomotion:idle"];
    HCheck(pa && pb && pa != pb && pa.speed == 0 && pb.speed == 0);
    double offset = pa.animation.timeOffset;
    HCheck(fabs(offset-pb.animation.timeOffset) > .001);
    [first apply:a driverTake:nil progress:0 dt:1.f/60];
    HCheck(fabs(remainder(pa.animation.timeOffset-offset,pa.animation.duration)-1.0/60)<1e-6);
    SCNScene *scene=SCNScene.scene;
    [scene.rootNode addChildNode:first.node]; [scene.rootNode addChildNode:second.node];
    SCNNode *camera=[SCNNode node]; camera.camera=[SCNCamera camera];
    camera.simdPosition=(simd_float3){0,1.3,4};[scene.rootNode addChildNode:camera];
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];
    renderer.scene=scene;renderer.pointOfView=camera;renderer.playing=YES;
    [renderer snapshotAtTime:0 withSize:CGSizeMake(32,32) antialiasingMode:SCNAntialiasingModeNone];
    [renderer snapshotAtTime:.15 withSize:CGSizeMake(32,32) antialiasingMode:SCNAntialiasingModeNone];
    SCNNode *ha=[first.skeleton childNodeWithName:@"L_Hand" recursively:YES];
    SCNNode *hb=[second.skeleton childNodeWithName:@"L_Hand" recursively:YES];
    HCheck(ha && hb);
    float difference=simd_distance(ha.presentationNode.simdWorldPosition,hb.presentationNode.simdWorldPosition);
    HCheck(difference>.001f);
    printf("PASS independent looping idle phases %.4f, %.4f s (hand poses differ %.3f m)\n",offset,pb.animation.timeOffset,difference);
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        HCheck(argc>=2);
        CheckIdleVariation();
        if (argc>2 && [@(argv[2]) isEqualToString:@"--idle-only"]) return 0;
        NSURL *output=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        HWorld *world=HTestWorld();
        HRenderer *view=HTestRenderer(world);
        if (argc>2 && [@(argv[2]) isEqualToString:@"--visibility-only"]) {
            CheckCharacterVisibility(world,view);
            return 0;
        }
        SCNRenderer *renderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];
        HCheck(renderer.device);
        renderer.scene=view.scene; renderer.pointOfView=view.camera; renderer.playing=YES;
        double clock=0;
        Review(@"start",world,view,renderer,output,world.player.position,world.cameraYaw,&clock,180);
        Review(@"downtown",world,view,renderer,output,(simd_float2){0,-12},M_PI_2,&clock,180);
        // Packed pedestrian node 24587 on the public N/S footway; both
        // 5.2m follow arms clear all original native furniture and buildings.
        const simd_float2 oldTown={-465.f,61.f};
        const float oldTownYaw=0;
        ValidateOldTownObserver(world,view,oldTown,oldTownYaw);
        Review(@"old-town",world,view,renderer,output,oldTown,oldTownYaw,&clock,180);
        // A stress teleport is intentionally different from normal streaming;
        // also review the population after a longer quiet period at the site.
        if (argc>2 && [@(argv[2]) isEqualToString:@"--settled"]) {
            Review(@"old-town-settled",world,view,renderer,output,oldTown,oldTownYaw,&clock,2400);
            Review(@"downtown-settled",world,view,renderer,output,(simd_float2){0,-12},M_PI_2,&clock,2400);
        }
    }
    return 0;
}
