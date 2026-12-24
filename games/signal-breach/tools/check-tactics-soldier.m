#import "ModelChecks.h"

static NSURL *SoldierURL(NSURL *directory, NSString *pose) {
    NSString *file = [NSString stringWithFormat:@"tactics-soldier-%@.usdz", pose];
    return [directory URLByAppendingPathComponent:file];
}

static void CheckMotion(SCNNode *rig, NSString *pose) {
    NSString *key = rig.animationKeys.firstObject;
    SCNAnimation *animation = key ? [rig animationPlayerForKey:key].animation : nil;
    Require(animation.duration > 0.2, @"Invalid motion in %@", pose);
    if ([pose isEqualToString:@"move"]) {
        Require(fabs(animation.duration - 22.0 / 30.0) < 0.001, @"Expected the Standard Run cycle");
    }
    printf("%s: %ss\n", pose.UTF8String, @(animation.duration).stringValue.UTF8String);
}

static void CheckBody(SCNNode *root, NSString *pose) {
    for (SCNNode *body in @[root, SkeletalCloneRig(root)]) {
        NSString *label = body == root ? pose : [pose stringByAppendingString:@" clone"];
        CheckArmor(body, 65, label);
        for (NSString *joint in @[@"Shoulder_R", @"RightHand"]) {
            Require([body childNodeWithName:joint recursively:YES] != nil, @"Missing %@ in %@", joint, label);
        }
    }
    printf("%s armor and clone passed\n", pose.UTF8String);
}

static void CheckSample(SCNNode *rig, double expected) {
    Require(rig.animationKeys.count == 1, @"Expected a single active clip");
    SCNAnimationPlayer *player = [rig animationPlayerForKey:rig.animationKeys.firstObject];
    Require(player.speed == 0 && fabs(player.animation.timeOffset - expected) < 1e-6,
            @"Expected a frozen sample at %g, got %g", expected, player.animation.timeOffset);
}

static void CheckPlayback(SCNNode *root, SkeletalClip *move, SkeletalClip *attack) {
    Require(move && attack, @"Missing playback clips");
    NSDictionary *clips = @{@0:move, @1:attack};
    SCNNode *first = [root childNodeWithName:@"Armature" recursively:YES];
    SCNNode *second = [SkeletalCloneRig(root) childNodeWithName:@"Armature" recursively:YES];
    SkeletalPlayer *a = [[SkeletalPlayer alloc] initWithNode:first clips:clips];
    SkeletalPlayer *b = [[SkeletalPlayer alloc] initWithNode:second clips:clips];
    [a applyFrame:(SkeletalFrame){0, move.duration * 3 + .15}];
    [b applyFrame:(SkeletalFrame){0, .35}];
    CheckSample(first, .15);
    CheckSample(second, .35);
    [a applyFrame:(SkeletalFrame){1, .05}];
    Require(first.animationKeys.count == 2, @"Missing crossfade");
    for (NSString *key in first.animationKeys) {
        Require(fabs([first animationPlayerForKey:key].blendFactor - .5) < 1e-6, @"Invalid blend weight");
    }
    [a applyFrame:(SkeletalFrame){1, attack.duration + 1}];
    CheckSample(first, attack.duration);
    [a applyFrame:(SkeletalFrame){1, 0}];
    CheckSample(first, 0);
    CheckSample(second, .35);
}

static void CheckHitRecovery(SCNNode *root, SkeletalClip *hit, SkeletalClip *ready) {
    SCNNode *rig = [root childNodeWithName:@"Armature" recursively:YES];
    NSDictionary *clips = @{@(BreachPoseHit):hit, @(BreachPoseReady):ready};
    SkeletalPlayer *player = [[SkeletalPlayer alloc] initWithNode:rig clips:clips];
    SkeletalFrame readyFrame = {BreachPoseReady, .25};
    const double dt = 1.0 / 60;
    SkeletalFrame frame = BreachPoseAdvance(readyFrame, BreachPoseReady, YES, hit.duration, dt);
    Require(frame.clip == BreachPoseHit && frame.elapsed == 0, @"Hit must start on its first sample");
    [player applyFrame:frame];
    frame = BreachPoseAdvance(frame, BreachPoseReady, NO, hit.duration, hit.duration - dt / 2);
    [player applyFrame:frame];
    SkeletalFrame restart = BreachPoseAdvance(frame, BreachPoseReady, YES, hit.duration, dt);
    Require(restart.clip == BreachPoseHit && restart.elapsed == 0, @"A second hit must restart the reaction");
    for (NSNumber *action in @[@(BreachPoseMove), @(BreachPoseAttack)]) {
        SkeletalFrame interrupted = BreachPoseAdvance(frame, action.integerValue, NO, hit.duration, dt);
        Require(interrupted.clip == action.integerValue &&
                BreachPoseAdvance(interrupted, BreachPoseReady, NO, hit.duration, dt).clip == BreachPoseReady,
                @"An interrupted hit must not resume");
    }
    frame = BreachPoseAdvance(frame, BreachPoseReady, NO, hit.duration, dt);
    [player applyFrame:frame];
    CheckSample(rig, hit.duration);
    SCNAnimationPlayer *outgoing = [rig animationPlayerForKey:rig.animationKeys.firstObject];
    frame = BreachPoseAdvance(frame, BreachPoseReady, NO, hit.duration, dt);
    Require(frame.clip == BreachPoseReady && frame.elapsed == 0, @"Expected immediate recovery to ready");
    [player applyFrame:frame];
    Require(rig.animationKeys.count == 2 && outgoing.blendFactor == 1,
            @"Recovery must begin on the final hit pose");
    frame = BreachPoseAdvance(frame, BreachPoseReady, NO, hit.duration, .055);
    [player applyFrame:frame];
    Require(fabs(outgoing.blendFactor - .5) < 1e-6 &&
            fabs(outgoing.animation.timeOffset - hit.duration) < 1e-6,
            @"Recovery must fade from the held hit pose");
    frame = BreachPoseAdvance(frame, BreachPoseReady, NO, hit.duration, .055);
    [player applyFrame:frame];
    CheckSample(rig, .11);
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
        SCNNode *playbackRoot = nil;
        SkeletalClip *move = nil, *attack = nil, *hit = nil, *ready = nil;
        for (NSString *pose in [poses arrayByAddingObjectsFromArray:variants]) {
            SCNNode *root = LoadScene(SoldierURL(directory, pose), options).rootNode;
            SCNNode *rig = [root childNodeWithName:@"Armature" recursively:YES];
            Require(rig != nil, @"Missing Armature in %@", pose);
            NSArray *names = [Hierarchy(rig) valueForKey:@"name"];
            Require(names.count == 66, @"Inconsistent clip hierarchy in %@", pose);
            if (!armatureNames) armatureNames = names;
            Require([names isEqualToArray:armatureNames], @"Clip joint names or order do not match the armor in %@", pose);
            if ([poses containsObject:pose]) CheckMotion(rig, pose);
            if ([pose isEqualToString:@"idle"]) playbackRoot = root;
            if ([pose isEqualToString:@"move"]) move = [SkeletalClip clipFromNode:rig looping:YES blendDuration:.1];
            if ([pose isEqualToString:@"attack"]) attack = [SkeletalClip clipFromNode:rig looping:NO blendDuration:.1];
            if ([pose isEqualToString:@"hit"]) hit = [SkeletalClip clipFromNode:rig looping:NO blendDuration:.045];
            if ([pose isEqualToString:@"ready"]) ready = [SkeletalClip clipFromNode:rig looping:YES blendDuration:.11];
            if ([pose isEqualToString:@"idle"] || [variants containsObject:pose]) CheckBody(root, pose);
        }
        CheckPlayback(playbackRoot, move, attack);
        if (hit && ready) CheckHitRecovery(playbackRoot, hit, ready);
    }
    return 0;
}
