#import "ModelChecks.h"

static NSURL *SoldierURL(NSURL *directory, NSString *pose) {
    NSString *file = [NSString stringWithFormat:@"tactics-soldier-%@.usdz", pose];
    return [directory URLByAppendingPathComponent:file];
}

static void CheckHitRecovery(NSTimeInterval duration) {
    BreachPoseFrame readyFrame = {BreachPoseReady, .25};
    const double dt = 1.0 / 60;
    BreachPoseFrame frame = BreachPoseAdvance(readyFrame, BreachPoseReady, YES, duration, dt);
    Require(frame.clip == BreachPoseHit && frame.elapsed == 0, @"Hit must start on its first sample");
    frame = BreachPoseAdvance(frame, BreachPoseReady, NO, duration, duration - dt / 2);
    BreachPoseFrame restart = BreachPoseAdvance(frame, BreachPoseReady, YES, duration, dt);
    Require(restart.clip == BreachPoseHit && restart.elapsed == 0, @"A second hit must restart the reaction");
    for (NSNumber *action in @[@(BreachPoseMove), @(BreachPoseAttack)]) {
        BreachPoseFrame interrupted = BreachPoseAdvance(frame, action.integerValue, NO, duration, dt);
        Require(interrupted.clip == action.integerValue &&
                BreachPoseAdvance(interrupted, BreachPoseReady, NO, duration, dt).clip == BreachPoseReady,
                @"An interrupted hit must not resume");
    }
    frame = BreachPoseAdvance(frame, BreachPoseReady, NO, duration, dt);
    Require(frame.clip == BreachPoseHit && frame.elapsed == duration, @"Hit must reach its last sample");
    frame = BreachPoseAdvance(frame, BreachPoseReady, NO, duration, dt);
    Require(frame.clip == BreachPoseReady && frame.elapsed == 0, @"Expected immediate recovery to ready");
}

static void CheckMotion(SCNNode *rig, NSString *pose) {
    NSString *key = rig.animationKeys.firstObject;
    SCNAnimation *animation = key ? [rig animationPlayerForKey:key].animation : nil;
    Require(animation.duration > 0.2, @"Invalid motion in %@", pose);
    if ([pose isEqualToString:@"hit"]) CheckHitRecovery(animation.duration);
    if ([pose isEqualToString:@"move"]) {
        Require(fabs(animation.duration - 22.0 / 30.0) < 0.001, @"Expected the Standard Run cycle");
    }
    printf("%s: %ss\n", pose.UTF8String, @(animation.duration).stringValue.UTF8String);
}

static void CheckBody(SCNNode *root, NSString *pose) {
    for (SCNNode *body in @[root, BreachCloneRig(root)]) {
        NSString *label = body == root ? pose : [pose stringByAppendingString:@" clone"];
        CheckArmor(body, 65, label);
        for (NSString *joint in @[@"Shoulder_R", @"RightHand"]) {
            Require([body childNodeWithName:joint recursively:YES] != nil, @"Missing %@ in %@", joint, label);
        }
    }
    printf("%s armor and clone passed\n", pose.UTF8String);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        Require(argc == 2 || (argc == 3 && !strcmp(argv[2], "--require-combat")),
                @"Usage: check-tactics-soldier MODEL_DIRECTORY [--require-combat]");
        NSURL *directory = [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        BOOL requireCombat = argc == 3;
        NSMutableArray *poses = [@[@"idle", @"move", @"attack"] mutableCopy];
        for (NSString *pose in @[@"ready", @"hit", @"death"]) {
            if (requireCombat || [NSFileManager.defaultManager fileExistsAtPath:SoldierURL(directory, pose).path]) {
                [poses addObject:pose];
            }
        }

        NSArray *variants = @[@"corporal", @"Bulwark", @"Relay", @"Riptide", @"Warden"];
        NSDictionary *options = @{SCNSceneSourceAnimationImportPolicyKey:
                                      SCNSceneSourceAnimationImportPolicyPlayUsingSceneTimeBase};
        NSArray *armatureNames = nil;
        for (NSString *pose in [poses arrayByAddingObjectsFromArray:variants]) {
            SCNNode *root = LoadScene(SoldierURL(directory, pose), options).rootNode;
            SCNNode *rig = [root childNodeWithName:@"Armature" recursively:YES];
            Require(rig != nil, @"Missing Armature in %@", pose);
            NSArray *names = [Hierarchy(rig) valueForKey:@"name"];
            Require(names.count == 66, @"Inconsistent clip hierarchy in %@", pose);
            if (!armatureNames) armatureNames = names;
            Require([names isEqualToArray:armatureNames], @"Clip joint names or order do not match the armor in %@", pose);
            if ([poses containsObject:pose]) CheckMotion(rig, pose);
            if ([pose isEqualToString:@"idle"] || [variants containsObject:pose]) CheckBody(root, pose);
        }
    }
    return 0;
}
