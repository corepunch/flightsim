#import "Harbor.h"
#import "HAction.h"
#include <math.h>

static HCharacterAction Invalid(void) {
    return (HCharacterAction){HCharacterActionInvalid,HCharacterClockTime,HCharacterAnchorGround,0,0,NSNotFound};
}
static HCharacterAction Action(HCharacterActionKind kind,HCharacterActionClock clock,
                               HCharacterActionAnchor anchor,float progress,float speed,NSUInteger profile) {
    if (!isfinite(progress)||!isfinite(speed)) return Invalid();
    return (HCharacterAction){kind,clock,anchor,HClamp(progress,0,1),fabsf(speed),profile};
}
static NSUInteger ProfileIndex(NSArray<NSString *> *profiles,NSString *profile) {
    return [profiles indexOfObject:profile.length?profile:@"normal"];
}

HCharacterAction HCharacterActionForActor(HPerson *actor) {
    if (actor.benchProgress)
        return Action(HCharacterActionBench,HCharacterClockNormalized,HCharacterAnchorGround,actor.benchProgress.floatValue,0,NSNotFound);
    if (actor.swingAge)
        return Action(HCharacterActionPunch,HCharacterClockNormalized,HCharacterAnchorGround,actor.swingAge.floatValue/HSwingDuration,0,NSNotFound);
    if (actor.jumpElapsed)
        return Action(actor.jumpRunning ? HCharacterActionJumpRunning : HCharacterActionJump,
                      HCharacterClockNormalized,HCharacterAnchorGround,actor.jumpProgress,0,NSNotFound);
    HCharacterAction action;
    if (actor.gait==HGaitWalk || actor.gait==HGaitRun)
        action = Action(actor.gait==HGaitRun?HCharacterActionRun:HCharacterActionWalk,
                      HCharacterClockDistance,HCharacterAnchorGround,0,actor.speed,NSNotFound);
    else action = Action(HCharacterActionIdle,HCharacterClockTime,HCharacterAnchorGround,0,0,NSNotFound);
    action.position = actor.position;
    action.yaw = actor.yaw;
    action.turn = actor.turnIntent;
    return action;
}

static HCharacterAction Door(HCarSide side,HCarDirection direction,NSUInteger profile,float progress) {
    if (profile>=HVehicleEntryProfiles().count ||
        (side!=HCarSideLeft&&side!=HCarSideRight) ||
        (direction!=HCarEntry&&direction!=HCarExit) || !isfinite(progress)) return Invalid();
    HCharacterActionAnchor anchor=side==HCarSideLeft?HCharacterAnchorDoorLeft:HCharacterAnchorDoorRight;
    BOOL exit=direction==HCarExit;
    // Exit is the exact source-forward entry sampled backwards. Its root
    // path and doorway transform remain owned by HCarTransition.
    return Action(exit?HCharacterActionExit:HCharacterActionEnter,HCharacterClockNormalized,anchor,
                  exit?1-progress:progress,0,profile);
}
HCharacterAction HCharacterActionForSeat(NSString *profile,BOOL passenger) {
    NSUInteger index=ProfileIndex(HVehicleSeatProfiles(),profile);
    if (index==NSNotFound) return Invalid();
    return Action(passenger?HCharacterActionSeatPassenger:HCharacterActionSeatDriver,
                  HCharacterClockHold,HCharacterAnchorSeat,1,0,index);
}
HCharacterAction HCharacterActionForVehiclePose(HCarPose *pose,HCarModel *model) {
    if (!pose||!model) return Invalid();
    if (pose.seated) {
        if (pose.direction!=HCarEntry || pose.progress!=1) return Invalid();
        return HCharacterActionForSeat(model.seatProfile,NO);
    }
    return Door(pose.side,pose.direction,ProfileIndex(HVehicleEntryProfiles(),model.entryProfile),pose.progress);
}
HCharacterAction HCharacterActionForTake(NSString *take,float progress) {
    if (!take.length||!isfinite(progress)) return Invalid();
    NSArray *profiles=HVehicleEntryProfiles();
    for (NSUInteger i=0;i<profiles.count;i++) {
        NSString *profile=profiles[i];
        for (HCarSide side=HCarSideLeft;side<=HCarSideRight;side++) {
            if ([take isEqualToString:HVehicleTake(HCarEntryTake(side),profile)]) return Door(side,HCarEntry,i,progress);
            if ([take isEqualToString:HVehicleTake(HCarExitTake(side),profile)]) return Door(side,HCarExit,i,progress);
        }
    }
    for (NSString *profile in HVehicleSeatProfiles()) {
        if ([take isEqualToString:HVehicleTake(@"seat-driver",profile)]) return HCharacterActionForSeat(profile,NO);
        if ([take isEqualToString:HVehicleTake(@"seat-passenger",profile)]) return HCharacterActionForSeat(profile,YES);
    }
    return Invalid();
}
NSString *HCharacterActionSemantic(HCharacterAction a) {
    switch (a.kind) {
        case HCharacterActionIdle: return @"idle";
        case HCharacterActionWalk: return @"walk";
        case HCharacterActionRun: return @"run";
        case HCharacterActionJump: return @"jump";
        case HCharacterActionJumpRunning: return @"jump-running";
        case HCharacterActionPunch: return @"punch";
        case HCharacterActionBench: return @"bench";
        case HCharacterActionEnter: case HCharacterActionExit: {
            NSArray *profiles=HVehicleEntryProfiles();
            if (a.profileIndex>=profiles.count || (a.anchor!=HCharacterAnchorDoorLeft&&a.anchor!=HCharacterAnchorDoorRight)) return nil;
            return HVehicleTake(HCarEntryTake(a.anchor==HCharacterAnchorDoorLeft?HCarSideLeft:HCarSideRight),profiles[a.profileIndex]);
        }
        case HCharacterActionSeatDriver: case HCharacterActionSeatPassenger: {
            NSArray *profiles=HVehicleSeatProfiles();
            if (a.profileIndex>=profiles.count || a.anchor!=HCharacterAnchorSeat) return nil;
            return HVehicleTake(a.kind==HCharacterActionSeatDriver?@"seat-driver":@"seat-passenger",profiles[a.profileIndex]);
        }
        case HCharacterActionInvalid: return nil;
    }
    return nil;
}
