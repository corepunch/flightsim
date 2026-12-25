// Same real stock startup and fixed world ticks with/without presentation.
// This review writes only a bounded per-frame numerical trace; actual visual
// evidence remains the responsibility of the stage-specific reviews.
#import "Checks.h"
#import "../cgame/HInterior.h"
#import "../../../plugins/bsp/BSP.h"
#import <mach/mach.h>
#import "Common.h"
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
static uint64_t Footprint(void) {
    task_vm_info_data_t info={0};mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    HCheck(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&info,&count)==KERN_SUCCESS);
    return info.phys_footprint;
}
static void Shot(HSession *session,WorldScene *worldScene,SCNRenderer *renderer,NSURL *out,NSString *name) {
    @autoreleasepool {
        [worldScene updateForCamera:renderer.pointOfView viewport:ReviewSize time:session.world.elapsed];
        // Wait for the ordinary asynchronous exterior cell owner, not a
        // fabricated façade or a screenshot of incomplete streaming.
        if (!session.insideLocalInterior&&[worldScene.renderer respondsToSelector:@selector(buildingsReady)]) {
            for(int i=0;i<200&&![(id)worldScene.renderer buildingsReady];i++) {
                [worldScene updateForCamera:renderer.pointOfView viewport:ReviewSize time:session.world.elapsed];
                [NSThread sleepForTimeInterval:.015];
            }
            HCheck([(id)worldScene.renderer buildingsReady]);
        }
        [SCNTransaction flush];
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
        HCheck(simd_distance(indoor?inside.position.xz:session.world.player.position,destination)<.22f);
    }
}
int main(int argc,char **argv){@autoreleasepool {
    HCheck(argc==3);HTestAcquireReviewSlot();FSSetGame(@"HarborDistrict");BSPRegister(EngineRegistry.shared);
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*out=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    HCheck([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:NULL]);
    SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;[scene.rootNode addChildNode:cam];
    WorldScene *presentation=[[WorldScene alloc]initWithParent:scene.rootNode];
    HSession *session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:cam parent:scene.rootNode worldScene:presentation];
    HWorld *w=session.world;HCheck(w&&!session.insideLocalInterior);
    id device=MTLCreateSystemDefaultDevice();HCheck(device);
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];renderer.scene=scene;renderer.pointOfView=cam;
    HInteriorPortal *portal=[session valueForKey:@"hotelPortal"];HCheck(portal);
    // Real public approach: only test's starting point is selected near the
    // surveyed door. Every subsequent move/threshold uses actual input.
    simd_float2 origin=portal.stance-portal.inward*1.35f;
    HCheck([w clear:origin radius:.38f]);[w.player enter:HActivityOnFoot vehicle:nil at:origin];
    w.player.yaw=w.cameraYaw=HBearing(portal.inward);
    MoveTo(session,portal.stance,NO);HCheck([portal allowsEntry:w]);
    Shot(session,presentation,renderer,out,@"01-actual-public-door");
    NSData *before=Trace(w);uint64_t exteriorRAM=Footprint();
    __weak id<WorldRenderer> outside=nil;__weak HRenderer *outsideView=nil;__weak SCNNode *outsideRoot=nil;
    @autoreleasepool {
        outside=presentation.renderer;outsideView=[session valueForKey:@"renderer"];outsideRoot=[session valueForKey:@"exteriorRoot"];
        [session tick:1.f/60 input:(HarborInput){.interact=true} viewport:ReviewSize];
        HCheck(session.insideLocalInterior&&[Trace(w) isEqual:before]);
        HCheck(![session valueForKey:@"renderer"]&&outside!=presentation.renderer);
    }
    // Snapshot one committed frame before judging SceneKit's retired node
    // owner. No renderer/device flush or teardown masquerading as gameplay.
    Shot(session,presentation,renderer,out,@"02-vestibule");
    HCheck(!outsideView&&!outsideRoot&&!outside);uint64_t interiorRAM=Footprint();
    HInterior *inside=nil;@autoreleasepool {inside=[session valueForKey:@"interior"];}HCheck(inside);
    HCheck(simd_distance(inside.position.xz,(simd_float2){0,-1.15f})<.05f);
    NSMutableArray *route=[NSMutableArray array];BOOL sawFixtureShadow=NO,admittedFixture=NO;
    const simd_float2 goals[]={{0,-5.7f},{-2.7f,-7.8f},{-4.8f,-12.8f},{-5.3f,-15.8f},{-5.8f,-19.0f},{-5.7f,-22.3f}};
    NSArray *names=@[@"03-reception-entry",@"04-reception-desk",@"05-grand-hall",@"06-gallery",@"07-lounge-entry",@"08-lounge"];
    for(NSUInteger i=0;i<sizeof(goals)/sizeof(*goals);i++) {
        MoveTo(session,goals[i],YES);HCheck([Trace(w) isEqual:before]);
        NSDictionary *anim=inside.animationReceipt;sawFixtureShadow|=[anim[@"localDirectShadowActive"] boolValue];
        admittedFixture|=[anim[@"localDirectShadowAvailable"] boolValue];
        [route addObject:@[@(inside.position.x),@(inside.position.y),@(inside.position.z),anim?:@{}]];
        Shot(session,presentation,renderer,out,names[i]);
    }
    // The strict optional channel must actually cast during its route.
    // Ordinary BSP maps explicitly report its absence; no shadow claim.
    HCheck(admittedFixture==sawFixtureShadow);
    // Return through the identical linked spaces with the same input path.
    for(int i=4;i>=0;i--)MoveTo(session,goals[i],YES);
    MoveTo(session,(simd_float2){0,-1.15f},YES);
    HCheck(inside.nearExit&&[Trace(w) isEqual:before]);
    __weak HInterior *retired=inside;__weak SCNNode *lobbyActors=inside.actors;__weak id<WorldRenderer> lobby=presentation.renderer;
    inside=nil;
    @autoreleasepool {
        [session tick:1.f/60 input:(HarborInput){.interact=true} viewport:ReviewSize];
        HCheck(!session.insideLocalInterior&&[Trace(w) isEqual:before]);
        HCheck(lobby!=presentation.renderer);
    }
    Shot(session,presentation,renderer,out,@"09-restored-street");
    HCheck(!retired&&!lobbyActors&&!lobby);uint64_t restoredRAM=Footprint();
    // Outdoor world resumes ordinary simulation on the subsequent tick.
    [session tick:1.f/60 input:(HarborInput){0} viewport:ReviewSize];HCheck(![Trace(w) isEqual:before]);
    NSDictionary *receipt=@{@"route":route,@"exteriorBytes":@(exteriorRAM),@"interiorBytes":@(interiorRAM),@"restoredBytes":@(restoredRAM),@"frozenStateBytes":@(before.length),@"directFixtureAdmitted":@(admittedFixture),@"directFixtureActive":@(sawFixtureShadow)};
    NSData *report=[NSPropertyListSerialization dataWithPropertyList:receipt format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    HCheck([report writeToURL:[out URLByAppendingPathComponent:@"receipt.plist"] atomically:YES]);
    printf("PASS Grand Meridian public entry, native BSP rooms, return and exact %luB frozen exterior-state trace\n",(unsigned long)before.length);
    renderer.scene=nil;renderer.pointOfView=nil;[SCNTransaction flush];return 0;
}}
