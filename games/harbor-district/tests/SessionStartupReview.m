// Same real stock startup and fixed world ticks with/without presentation.
// This review writes only a bounded per-frame numerical trace; actual visual
// evidence remains the responsibility of the stage-specific reviews.
#import "Checks.h"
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
static void Trace(HWorld *w,NSFileHandle *file) {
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
    [file writeData:out];
}

// The display trial assembles the ordinary presentation but never submits
// a GPU frame. The matched numerical trial does not open a Metal device.
static void Sample(const char *mode,const char *stage) {
    HReviewMemory bytes=HReviewProcessMemory();
    printf("SESSION_MEMORY %s %s physical_B=%llu malloc_live_B=%llu malloc_allocated_B=%llu\n",
           mode,stage,(unsigned long long)bytes.physical,(unsigned long long)bytes.live,
           (unsigned long long)bytes.allocated);
    fflush(stdout);
}

int main(int argc,char **argv){@autoreleasepool{
    // A tiny interprocess permit witness, deliberately without a world.
    if(argc==2&&!strcmp(argv[1],"--permit-check")){
        HTestAcquireReviewSlot();return 0;
    }
    HCheck(argc==4);HTestAcquireReviewSlot();FSSetGame(@"HarborDistrict");
    BOOL full=!strcmp(argv[2],"display");HCheck(full||!strcmp(argv[2],"simulation"));
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    NSString *path=@(argv[3]);HCheck([NSFileManager.defaultManager createFileAtPath:path contents:nil attributes:nil]);
    NSFileHandle *file=[NSFileHandle fileHandleForWritingAtPath:path];HCheck(file);
    __weak HSession *releasedSession=nil;__weak HWorld *releasedWorld=nil;__weak HRenderer *releasedRenderer=nil;
    Sample(argv[2],"empty");
    @autoreleasepool {
        __attribute__((objc_precise_lifetime)) HSession *session;
        @autoreleasepool {
            if(full){
                HCheck(MTLCreateSystemDefaultDevice());
                SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;[scene.rootNode addChildNode:cam];
                WorldScene *presentation=[[WorldScene alloc]initWithParent:scene.rootNode];
                session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:cam parent:scene.rootNode worldScene:presentation];
            }else session=[[HSession alloc]initSimulationWithMapDirectory:map];
            HCheck(session);
            Sample(argv[2],"created");
        }
        Sample(argv[2],"drained");
        HWorld *world=session.world;HRenderer *view=[session valueForKey:@"renderer"];
        HCheck(session&&world&&world.ambientPopulationEnabled&&world.transitPassengerPilotEnabled&&world.transitSchedulePilotEnabled&&world.transitBendConnectorsEnabled);
        HCheck((view!=nil)==full&&(session.hud!=nil)==full&&[world.serviceResponseReview[@"enabled"] boolValue]&&![world startScheduledPassengers]);
        releasedSession=session;releasedWorld=world;releasedRenderer=view;
        @autoreleasepool { Trace(world,file); }
        for(int frame=0;frame<120;frame++)@autoreleasepool {
            if(full)[session tick:1.f/30 input:(HarborInput){0} viewport:CGSizeMake(960,540)];
            else for(int step=0;step<2;step++)[world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
            HCheck(!world.transitPilotFault);Trace(world,file);
        }
        Sample(argv[2],"ticks240");
        HCheck(fabsf(world.elapsed-4)<.002f);
        printf("REVIEW SESSION %s: 240 real fixed physics ticks, %lu cars and %lu residents, %.3fs.\n",argv[2],(unsigned long)world.cars.count,(unsigned long)world.npcs.count,world.elapsed);
        if(full)[SCNTransaction flush];
    }
    HCheck(!releasedSession&&!releasedWorld&&!releasedRenderer);
    Sample(argv[2],"unloaded");
    [file closeFile];puts("PASS: review session, world and optional renderer released.");return 0;
}}
