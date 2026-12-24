#import "Checks.h"
#import "LocalPreviewStorage.h"

static const float StepTime=1.f/60;
static HCar *NamedCar(HWorld *world,NSString *name) {
    for(HCar *car in world.cars)if([car.identifier isEqual:name])return car;
    return nil;
}
static HPerson *NamedPerson(HWorld *world,NSString *name) {
    for(HPerson *person in world.npcs)if([person.identifier isEqual:name])return person;
    return nil;
}
static NSData *Pack(BOOL deck,simd_float2 point,float elevation) {
    NSMutableArray *rows=[NSMutableArray arrayWithObject:@{
        @"id":@"claim",@"title":@"Checkpoint car",@"steps":@[
            @{@"kind":@"drive",@"target":@"parked-192",@"boardOnComplete":@"walker-125",@"objective":@"Board Cayo with witness"}]
    }];
    if(deck){
        [rows addObject:@{@"id":@"deck",@"title":@"Physical checkpoint",@"steps":@[
            @{@"kind":@"arrive",@"objective":@"Stop on the tunnel floor",@"zone":@[@(point.x),@(point.y)],
              @"radius":@2,@"layer":@"deck",@"elevation":@(elevation),@"heightTolerance":@1.25,
              @"requireCar":@"parked-192",@"requirePassenger":@"walker-125",@"requireVehicle":@YES,@"stop":@YES}]}];
    }else{
        [rows addObject:@{@"id":@"choice",@"title":@"Choose publisher",@"steps":@[
            @{@"kind":@"arrive",@"objective":@"Choose a press",@"radius":@2,@"requireCar":@"parked-192",
              @"requirePassenger":@"walker-125",@"requireVehicle":@YES,@"stop":@YES,@"dropOnComplete":@"walker-125",
              @"options":@[
                  @{@"zone":@[@-413,@207],@"text":@"Union edition"},
                  @{@"zone":@[@-59,@-117],@"text":@"Market edition"}]}]}];
        [rows addObject:@{@"id":@"delivery",@"title":@"Deliver bundles",@"timeLimit":@110,@"steps":@[
            @{@"kind":@"load",@"objective":@"Load bundles",@"radius":@5},
            @{@"kind":@"arrive",@"objective":@"Deliver at three stops",@"radius":@4,@"requireVehicle":@YES,@"stop":@YES,
              @"minimum":@2,@"bonus":@"Two stops complete",@"ending":@"Full delivery",
              @"options":@[
                  @{@"zone":@[@-340,@4],@"name":@"Station",@"text":@"Station served"},
                  @{@"zone":@[@78,@-117],@"name":@"Hotel",@"text":@"Hotel served"},
                  @{@"zone":@[@180,@304],@"name":@"Port",@"text":@"Port served"}]}]}];
    }
    return [NSJSONSerialization dataWithJSONObject:rows options:0 error:nil];
}
static HWorld *NewWorld(NSData *pack,BOOL defer) {
    NSError *error=nil;
    HWorld *world=[[HWorld alloc]initWithDirectory:HTestMapDirectory() content:pack deferTraffic:defer error:&error];
    if(!world)NSLog(@"Checkpoint fixture load: %@",error.localizedDescription);
    HCheck(world&&!error);world.checkpointingEnabled=YES;return world;
}
static void Tick(HWorld *world,HarborInput input) {
    [world tick:input dt:StepTime aspect:16.f/9];
}
static NSDictionary *Boundary(HWorld *world) {
    BOOL complete=NO;NSDictionary *row=[world takeCompletedCheckpoint:&complete];
    HCheck(complete&&row);HCheck([row[@"progress"][@"completed"] integerValue]==world.missions.missionIndex);
    HCheck([row[@"elapsed"] floatValue]<=world.elapsed&&world.elapsed-[row[@"elapsed"] floatValue]<.05f);
    return row;
}
static void NoBoundary(HWorld *world) {
    BOOL complete=YES;HCheck(![world takeCompletedCheckpoint:&complete]&&!complete);
}
static void OwnCayo(HWorld *world) {
    HCar *car=NamedCar(world,@"parked-192");HPerson *rider=NamedPerson(world,@"walker-125");
    HCheck(car&&rider);
    // Keep the real authored Cayo and witness, not a stand-in sedan. The
    // isolated fixture removes incidental traffic during its physical
    // door take, then cold restore below seeds the actual city again.
    world.cars=@[car];world.npcs=@[rider];
    car.damage=HDamageStrike(0,(simd_float2){0,car.model.halfSize.y},(simd_float2){0,-1},4.0f,car.model);
    NSArray *tracks=[HCarTracks entryTracksWithError:nil];BOOL clear=NO;
    for(HCarTracks *track in tracks){
        HCarTracks *fitted=[track fittedTo:car.model];
        simd_float2 stance=[car worldPoint:fitted.stance];
        if(![world clear:stance radius:.38f])continue;
        world.player.position=stance;world.player.yaw=car.yaw;world.cameraYaw=car.yaw;clear=YES;break;
    }
    HCheck(clear);
    Tick(world,(HarborInput){.interact=true});
    HCheck(world.carTransition);
    for(int i=0;i<420&&world.carTransition;i++)Tick(world,(HarborInput){0});
    HCheck(!world.carTransition&&[world.occupiedCar isEqual:@"parked-192"]);
    HCheck(world.missions.missionIndex==1&&[world.ridersInCurrentCar containsObject:@"walker-125"]);
}
static void PlaceCar(HWorld *world,simd_float2 point,float yaw,NSNumber *level) {
    HCar *car=world.currentCar;HCheck(car);
    HPerson *rider=NamedPerson(world,@"walker-125");
    world.cars=@[car];world.npcs=rider?@[rider]:@[];
    // Place a fixture at a real authored checkpoint; actual HWorld events,
    // layer contact, rider transfer and clock still run through the native
    // physics tick. Continuous highway driving has its own verified test.
    car.position=point;car.yaw=yaw;car.travelHeight=level;car.speed=car.steering=0;
    world.player.position=point;world.player.yaw=yaw;world.cameraYaw=yaw;
    Tick(world,(HarborInput){0});
}
static void UniqueFleet(HWorld *world) {
    NSArray *ids=[world.cars valueForKey:@"identifier"],*people=[world.npcs valueForKey:@"identifier"];
    HCheck([NSSet setWithArray:ids].count==ids.count&&[NSSet setWithArray:people].count==people.count);
    if([world.city respondsToSelector:@selector(busServices)]){
        NSUInteger expected=0,actual=0;
        for(NSDictionary *service in world.city.busServices)expected+=[service[@"models"] count];
        for(HCar *car in world.cars)if(car.bus)++actual;
        HCheck(expected==actual);
    }
}
static HWorld *Cold(NSData *pack,NSDictionary *row) {
    HWorld *world=NewWorld(pack,YES);NSError *error=nil;
    BOOL restored=[world restoreCompletedCheckpoint:row error:&error];
    if(!restored)NSLog(@"Checkpoint cold world rejected: %@",error.localizedDescription);
    HCheck(restored&&!error);
    HCheck(fabsf(world.elapsed-[row[@"elapsed"] floatValue])<.001f);
    HCheck([world startTraffic:&error]&&!error);UniqueFleet(world);
    HCheck(!world.carTransition&&!world.photoMode);
    return world;
}
static NSDictionary *Change(NSDictionary *row,NSString *key,id value){
    NSMutableDictionary *copy=[row mutableCopy];if(value)copy[key]=value;else [copy removeObjectForKey:key];return copy;
}
static void Reject(HWorld *world,NSDictionary *row) {
    simd_float2 position=world.player.position;NSArray *cars=[world.cars valueForKey:@"identifier"];
    NSUInteger mission=world.missions.missionIndex;float elapsed=world.elapsed;
    NSError *error=nil;
    HCheck(![world restoreCompletedCheckpoint:row error:&error]&&error);
    HCheck(simd_equal(position,world.player.position)&&world.elapsed==elapsed&&world.missions.missionIndex==mission);
    HCheck([[world.cars valueForKey:@"identifier"] isEqual:cars]);
}
static void CheckLiveCold(void) {
    NSData *pack=Pack(NO,0,0);HWorld *world=NewWorld(pack,NO);
    OwnCayo(world);NSDictionary *claim=Boundary(world);
    HCheck([claim[@"current"] isEqual:@"parked-192"]&&[claim[@"last"] isEqual:@"parked-192"]);
    HCheck([claim[@"contacts"] count]==1&&[claim[@"contacts"][0][@"vehicle"] isEqual:@"parked-192"]);
    HCheck([claim[@"cars"] count]==1&&[claim[@"cars"][0][@"model"] isEqual:world.currentCar.model.identifier]);
    uint32_t damage=[claim[@"cars"][0][@"damage"] unsignedIntValue];HCheck(damage!=0);
    simd_float2 savedPosition=world.player.position;float savedYaw=world.currentCar.yaw;
    float savedHour=[world.city respondsToSelector:@selector(hourAtSimulationTime:)]?[world.city hourAtSimulationTime:world.elapsed]:NAN;
    NSURL *tmp=[[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
        URLByAppendingPathComponent:[@"HarborColdWorld-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSFileManager *files=NSFileManager.defaultManager;
    @try {
        HCheckpointStore *store=[[HCheckpointStore alloc]initWithIdentity:HCheckpointIdentity(world.missions.definitions,@"test-map") directory:tmp];
        NSError *error=nil;HCheck([store write:claim error:&error]&&!error);
        HCheckpointStore *reopened=[[HCheckpointStore alloc]initWithIdentity:store.identity directory:tmp];
        // Replay the same actual world boundary through the explicit local
        // namespace as well as the pre-existing ordinary checkpoint path.
        NSURL *preview=LocalPreviewDirectory(tmp,@"HarborDistrict",@"com.corepunch.harbor.qa-cold");
        HCheckpointStore *local=[[HCheckpointStore alloc]initWithIdentity:store.identity directory:preview strictDirectory:YES];
        HCheck(local&&[local write:claim error:&error]&&!error);
        HCheckpointStore *localCold=[[HCheckpointStore alloc]initWithIdentity:store.identity directory:preview strictDirectory:YES];
        HCheck([[localCold read:&error] isEqual:claim]&&!error);
        HWorld *localWorld=Cold(pack,[localCold read:&error]);
        HCheck([localWorld.occupiedCar isEqual:@"parked-192"]&&localWorld.currentCar.damage==damage);
        HCheck(simd_distance(localWorld.player.position,savedPosition)<.05f&&[localWorld.ridersInCurrentCar containsObject:@"walker-125"]);
        HWorld *cold=Cold(pack,[reopened read:&error]);
        HCheck([cold.occupiedCar isEqual:@"parked-192"]&&[cold.lastCar isEqual:@"parked-192"]);
        HCheck(simd_distance(cold.player.position,savedPosition)<.05f&&fabsf(HShortAngle(cold.currentCar.yaw-savedYaw))<.05f);
        HCheck(cold.currentCar.damage==damage&&[cold.ridersInCurrentCar containsObject:@"walker-125"]);
        if(isfinite(savedHour))HCheck(fabsf([cold.city hourAtSimulationTime:cold.elapsed]-savedHour)<.0001f);
        HCheck([cold.missions.mission[@"id"] isEqual:@"choice"]&&cold.targetZone);
        HCheck(cold.currentCar.speed==0&&cold.followCamera.blend>0.9f);
        HWorld *invalid=NewWorld(pack,YES);
        Reject(invalid,Change(claim,@"current",@"missing"));
        Reject(invalid,Change(claim,@"elapsed",@(1e30)));
        Reject(invalid,Change(claim,@"cars",@[]));
        Reject(invalid,Change(claim,@"cars",@[claim[@"cars"][0],claim[@"cars"][0]]));
        Reject(invalid,Change(claim,@"cars",@[Change(claim[@"cars"][0],@"model",@"not-a-model")]));
        Reject(invalid,Change(claim,@"contacts",@[]));
        Reject(invalid,Change(claim,@"player",Change(claim[@"player"],@"level",@99999)));
        Reject(invalid,Change(claim,@"contacts",@[Change(claim[@"contacts"][0],@"id",@"forged")]));
        PlaceCar(cold,(simd_float2){-59,-117},M_PI_2,nil);
        HCheck(cold.missions.missionIndex==2&&!cold.ridersInCurrentCar.count);
        NSDictionary *choice=Boundary(cold);HCheck([choice[@"progress"][@"press"][@"option"] intValue]==1);
        HCheck([store write:choice error:&error]&&!error);
        Tick(cold,(HarborInput){.shutter=true});
        HCheck(cold.missions.stepIndex==1&&[cold.missions.loadedCar isEqual:@"parked-192"]);NoBoundary(cold);
        PlaceCar(cold,(simd_float2){78,-117},M_PI_2,nil);
        HCheck(cold.missions.pending.count==2);NoBoundary(cold);
        HWorld *retry=Cold(pack,[reopened read:&error]);
        HCheck(retry.missions.stepIndex==0&&!retry.missions.loadedCar&&[retry.missions.press[@"text"] isEqual:@"Market edition"]);
        HCheck([retry.occupiedCar isEqual:@"parked-192"]&&simd_distance(retry.player.position,(simd_float2){-59,-117})<.1f);
        Tick(retry,(HarborInput){.shutter=true});HCheck(retry.missions.stepIndex==1);
        PlaceCar(retry,(simd_float2){78,-117},M_PI_2,nil);
        PlaceCar(retry,(simd_float2){-340,4},M_PI_2,nil);
        PlaceCar(retry,(simd_float2){180,304},M_PI_2,nil);
        HCheck(retry.missions.fullDelivery&&!retry.missions.step);
        NSDictionary *complete=Boundary(retry);HCheck([store write:complete error:&error]);
        HWorld *free=Cold(pack,[reopened read:&error]);
        HCheck(!free.missions.step&&free.missions.fullDelivery&&[free.occupiedCar isEqual:@"parked-192"]);
        HCheck([[free.missions promptAt:free.elapsed] containsString:@"Full delivery"]);
        HCheck([store clear:&error]&&![reopened read:&error]&&!error);
        printf("PASS: actual Cayo damage %u, named passenger, unique ambient/bus identities, press choice, cold timed retry and completed free roam.\n",damage);
    } @finally {[files removeItemAtURL:tmp error:nil];}
}
static void CheckLayerCold(void) {
    HWorld *probe=NewWorld(Pack(NO,0,0),YES);
    simd_float2 tunnel={-120,-968};
    NSNumber *deck=[probe.city deckSurfaceAt:tunnel elevation:15 tolerance:2],*ground=[probe.city groundSurfaceAt:tunnel];
    HCheck(deck&&ground&&fabsf(deck.floatValue-ground.floatValue)>10);
    NSData *pack=Pack(YES,tunnel,deck.floatValue);HWorld *world=NewWorld(pack,NO);
    OwnCayo(world);(void)Boundary(world);
    PlaceCar(world,tunnel,M_PI_2,deck);
    HCheck(!world.missions.step);
    NSDictionary *boundary=Boundary(world);
    HCheck([boundary[@"player"][@"deck"] boolValue]&&[boundary[@"cars"][0][@"pose"][@"deck"] boolValue]);
    HWorld *cold=Cold(pack,boundary);
    HCheck(fabsf(cold.playerBase-deck.floatValue)<.5f&&[cold.ridersInCurrentCar containsObject:@"walker-125"]);
    HWorld *invalid=NewWorld(pack,YES);
    Reject(invalid,Change(boundary,@"player",Change(boundary[@"player"],@"deck",@NO)));
    NSDictionary *car=boundary[@"cars"][0];
    Reject(invalid,Change(boundary,@"cars",@[Change(car,@"pose",Change(car[@"pose"],@"deck",@NO))]));
    printf("PASS: actual tunnel checkpoint restored at %.2fm, not ground %.2fm.\n",cold.playerBase,ground.floatValue);
}
void HCheckCheckpointWorld(void) {
    @autoreleasepool {CheckLiveCold();CheckLayerCold();}
}
