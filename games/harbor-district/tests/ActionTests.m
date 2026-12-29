#import "Checks.h"
#import "../cgame/HAction.h"

static void EqualGround(HPerson *person,HCharacterActionKind kind,HCharacterActionClock clock,NSString *semantic) {
    HCharacterAction a=HCharacterActionForActor(person);
    HCheck(a.kind==kind&&a.clock==clock&&a.anchor==HCharacterAnchorGround);
    HCheck([HCharacterActionSemantic(a) isEqualToString:semantic]);
}
void HCheckCharacterActions(void) {
    HPerson *jumper=[[HPerson alloc] initWithID:@"actor" position:0 yaw:0 appearance:@"player"];
    for (NSNumber *running in @[@YES,@NO]) {
        jumper.speed = running.boolValue ? 4 : 0;
        float duration = running.boolValue ? 42.f / 30 : 70.f / 30;
        [jumper advanceJump:YES dt:duration/4];
        jumper.speed = running.boolValue ? 0 : 4;
        [jumper advanceJump:NO dt:duration/4];
        EqualGround(jumper,running.boolValue ? HCharacterActionJumpRunning : HCharacterActionJump,
                    HCharacterClockNormalized,running.boolValue ? @"jump-running" : @"jump");
        HCheck(fabsf(jumper.jumpProgress-.5f)<.0001f);
        [jumper advanceJump:NO dt:duration/2];
        HCheck(!jumper.jumpElapsed);
    }
    // No action or ordinary gait depends on the old visual appearance key.
    for (NSString *appearance in @[@"player",@"street",@"woman"]) {
        HPerson *p=[[HPerson alloc] initWithID:@"actor" position:0 yaw:0 appearance:appearance];
        EqualGround(p,HCharacterActionIdle,HCharacterClockTime,@"idle");
        p.speed=1.5f;
        EqualGround(p,HCharacterActionWalk,HCharacterClockDistance,@"walk");
        HCheck(HCharacterActionForActor(p).speed==1.5f);
        p.speed=4.0f;
        EqualGround(p,HCharacterActionRun,HCharacterClockDistance,@"run");
        [p advanceJump:YES dt:(42.f/30)/4];
        EqualGround(p,HCharacterActionJumpRunning,HCharacterClockNormalized,@"jump-running");
        HCheck(fabsf(HCharacterActionForActor(p).progress-.25f)<1e-5);
        p.jumpElapsed=nil;p.swingAge=@(HSwingDuration*.5f);
        EqualGround(p,HCharacterActionPunch,HCharacterClockNormalized,@"punch");
        HCheck(fabsf(HCharacterActionForActor(p).progress-.5f)<1e-5);
        p.swingAge=nil;p.benchProgress=@.6f;
        EqualGround(p,HCharacterActionBench,HCharacterClockNormalized,@"bench");
        HCheck(fabsf(HCharacterActionForActor(p).progress-.6f)<1e-5);
        [p enter:HActivityOnFoot vehicle:nil at:p.position];
        EqualGround(p,HCharacterActionIdle,HCharacterClockTime,@"idle");
    }
    NSUInteger paths=0;
    for (NSString *profile in HVehicleEntryProfiles()) {
        for (HCarSide side=HCarSideLeft;side<=HCarSideRight;side++) {
            NSString *entry=HVehicleTake(HCarEntryTake(side),profile),*exit=HVehicleTake(HCarExitTake(side),profile);
            for (float progress=0;progress<=1;progress+=.25f) {
                HCharacterAction a=HCharacterActionForTake(entry,progress),b=HCharacterActionForTake(exit,1-progress);
                HCheck(a.kind==HCharacterActionEnter&&b.kind==HCharacterActionExit);
                HCheck(a.clock==HCharacterClockNormalized&&b.clock==a.clock&&a.progress==b.progress);
                HCheck(a.anchor==b.anchor&&a.anchor==(side==HCarSideLeft?HCharacterAnchorDoorLeft:HCharacterAnchorDoorRight));
                HCheck([HCharacterActionSemantic(a) isEqualToString:entry]&&[HCharacterActionSemantic(b) isEqualToString:entry]);
                paths++;
            }
        }
    }
    for (NSString *profile in HVehicleSeatProfiles()) {
        for (int passenger=0;passenger<2;passenger++) {
            HCharacterAction a=HCharacterActionForSeat(profile,passenger);
            HCheck(a.kind==(passenger?HCharacterActionSeatPassenger:HCharacterActionSeatDriver));
            HCheck(a.clock==HCharacterClockHold&&a.anchor==HCharacterAnchorSeat&&a.progress==1);
            NSString *name=HVehicleTake(passenger?@"seat-passenger":@"seat-driver",profile);
            HCheck([HCharacterActionSemantic(a) isEqualToString:name]);
            HCheck(HCharacterActionForTake(name,.34f).progress==1);
        }
    }
    HCarModel *car=HCarModel.sedan;HCarPose *pose=[HCarPose new];
    pose.direction=HCarEntry;pose.side=HCarSideRight;pose.progress=1;
    HCheck(HCharacterActionForVehiclePose(pose,car).kind==HCharacterActionEnter);
    pose.seated=YES;
    HCharacterAction seat=HCharacterActionForVehiclePose(pose,car);
    HCheck(seat.kind==HCharacterActionSeatDriver&&seat.anchor==HCharacterAnchorSeat);
    pose.progress=.5f;HCheck(HCharacterActionForVehiclePose(pose,car).kind==HCharacterActionInvalid);
    HCheck(HCharacterActionForTake(@"car-entry-missing",.2f).kind==HCharacterActionInvalid);
    HCheck(HCharacterActionForTake(@"car-entry",NAN).kind==HCharacterActionInvalid);
    HCheck(HCharacterActionForSeat(@"unknown",NO).kind==HCharacterActionInvalid);
    HCheck(!HCharacterActionSemantic(HCharacterActionForSeat(@"unknown",NO)));
    printf("PASS: unified player/NPC semantic actions, %lu exact entry/exit source phases, all seated profiles and invalid requests.\n",(unsigned long)paths);
}
