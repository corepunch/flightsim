// End-to-end stock session. The witness chooses only a player viewpoint. It
// does not spawn a rider, change an agenda, move a coach or extend a door window.
#import "Checks.h"
#import "Common.h"

@interface HWalkAgenda (OrdinaryJourneyAudit)
@property(nonatomic,readonly) NSInteger home,work,current,goal;
@property(nonatomic,readonly) NSNumber *commuteAddress;
@end

int main(int argc,char **argv){@autoreleasepool {
    HCheck(argc==4);
    FSSetGame(@"HarborDistrict");
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    simd_float2 stance={atof(argv[2]),atof(argv[3])};
    SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;[scene.rootNode addChildNode:cam];
    WorldScene *gallery=[[WorldScene alloc]initWithParent:scene.rootNode];
    __attribute__((objc_precise_lifetime)) HSession *session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:cam parent:scene.rootNode worldScene:gallery];
    HWorld *w=[session valueForKey:@"game"];HWalkNetwork *net=[w valueForKey:@"walkNetwork"];
    HCheck(net&&w.ambientPopulationEnabled&&w.transitSchedulePilotEnabled&&[w.serviceResponseReview[@"enabled"] boolValue]);
    NSNumber *g=[w.city groundSurfaceAt:stance];HCheck(g&&![w.city blocks:stance radius:.38f altitude:g.floatValue travelHeight:nil]);
    w.checkpointingEnabled=NO;[w.player enter:HActivityOnFoot vehicle:nil at:stance];
    HPerson *rider=nil;HCar *bus=nil;HWalkAgenda *agenda=nil;NSString *look=nil;NSUInteger cloth=0;
    NSNumber *origin=nil,*destination=nil,*job=nil;NSInteger home=-1,work=-1;
    BOOL foot=NO;float odo=0;simd_float2 prior={0},rear={0},curb={0};
    NSUInteger boards=w.transitBoardedCount,lands=w.transitAlightedCount;HPerson *off=nil;
    for(int tick=0;tick<600*60;tick++) @autoreleasepool {
        [w tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];HCheck(!w.transitPilotFault);
        if(w.transitPilotResident&&!rider){
            // Observe the actual selected pilot; never select a model or ID in the test.
            id motion=[w valueForKey:@"transitPassenger"];
            rider=[motion valueForKey:@"person"];bus=[motion valueForKey:@"car"];
            origin=[motion valueForKey:@"origin"];destination=[motion valueForKey:@"destination"];
            HCheck(rider.agenda&&bus.bus&&origin&&destination&&![origin isEqual:destination]);
            HCheck([rider.identifier hasPrefix:@"resident-"]&&[w.npcs containsObject:rider]&&[w.cars containsObject:bus]);
            HCheck(fabsf(bus.speed)<.051f&&bus.bus.dwell>0&&bus.bus.opening>=.89f);
            agenda=rider.agenda;look=rider.appearance;cloth=rider.clothVariant;home=agenda.home;work=agenda.work;job=agenda.commuteAddress;
            prior=rider.position;rear=bus.position;foot=rider.activity==HActivityOnFoot;odo=0;
        }
        if(rider){
            HCheck(rider.agenda==agenda&&[rider.appearance isEqual:look]&&rider.clothVariant==cloth&&agenda.home==home&&agenda.work==work);
            BOOL now=rider.activity==HActivityOnFoot;float m=simd_distance(prior,rider.position);
            HCheck(m<(now||foot?.091f:1.10f));if(!now)HCheck([rider.vehicleIdentifier isEqual:bus.identifier]);
            odo+=simd_distance(rear,bus.position);prior=rider.position;rear=bus.position;foot=now;
            if(w.transitBoardedCount>boards){HCheck(!now&&bus.bus.opening>=.89f&&fabsf(bus.speed)<.051f);
                printf("ACTUAL BOARD %.3f %s %s route%s physical %ld -> %ld social=%ld\n",w.elapsed,rider.identifier.UTF8String,bus.identifier.UTF8String,bus.bus.serviceNumber.UTF8String,(long)origin.integerValue,(long)destination.integerValue,job?(long)job.integerValue:-1L);}
            if(!w.transitPilotResident){
                if(w.transitAlightedCount>lands){
                    NSNumber *actual=@(agenda.current);
                    HCheck([actual isEqual:destination]||[actual isEqual:[net reservePadAtStop:destination]]||[actual isEqual:[net exitPadAtStop:destination]]);
                    HCheck(now&&!rider.transitPilot&&!rider.vehicleIdentifier&&!rider.transitLanding&&odo>40);
                    HCheck(simd_distance(rider.position,[net transitAnchorPosition:actual])<.07f);
                    if(job)HCheck(agenda.goal==job.integerValue&&[agenda.commuteAddress isEqual:job]);
                    off=rider;curb=rider.position;
                    printf("ACTUAL ALIGHT %.3f %s %s route%s sign%ld %.2fm goal%ld social=%ld\n",w.elapsed,rider.identifier.UTF8String,bus.identifier.UTF8String,bus.bus.serviceNumber.UTF8String,(long)destination.integerValue,odo,(long)agenda.goal,job?(long)job.integerValue:-1L);
                }
                rider=nil;bus=nil;
            }
        }
        boards=w.transitBoardedCount;lands=w.transitAlightedCount;
        if(off&&[w.npcs containsObject:off]&&off.activity==HActivityOnFoot&&off.agenda&&off.patrol&&simd_distance(curb,off.position)>.75f){
            printf("PASS physical ride and ordinary footway resumption %.3f %s goal%ld registered-addresses %ld/%ld\n",w.elapsed,off.identifier.UTF8String,(long)off.agenda.goal,(long)off.agenda.home,(long)off.agenda.work);return 0;
        }
    }
    fprintf(stderr,"No complete witnessed ride and resumed foot journey at %.2f,%.2f; observed %lu boarded/%lu alighted\n",stance.x,stance.y,(unsigned long)boards,(unsigned long)lands);return 1;
}}
