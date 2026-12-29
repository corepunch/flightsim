#import "BreachArachnid.h"
#import "BreachAttackMotion.h"
#import "BreachSpiderGait.h"

typedef struct {
    SCNNode *upper, *lower, *foot;
    simd_float3x3 upperBindInverse, lowerBindInverse;
} SpiderLeg;

typedef struct { simd_float3x3 upper, lower; } SpiderLegAxes;

static SpiderLegAxes LegAxes(BreachSpiderLegPose leg) {
    const simd_float3 upper = simd_normalize(leg.knee - leg.hip);
    const simd_float3 lower = simd_normalize(leg.foot - leg.knee);
    const simd_float3 hinge = simd_normalize(simd_cross(upper, lower));
    return (SpiderLegAxes){
        simd_matrix(hinge, simd_cross(upper, hinge), upper),
        simd_matrix(hinge, simd_cross(lower, hinge), lower),
    };
}

static SpiderLeg FindLeg(SCNNode *chassis, NSString *suffix) {
    SpiderLeg leg = {
        .upper = [chassis childNodeWithName:[@"Upper_" stringByAppendingString:suffix] recursively:NO],
        .lower = [chassis childNodeWithName:[@"Lower_" stringByAppendingString:suffix] recursively:NO],
        .foot = [chassis childNodeWithName:[@"Foot_" stringByAppendingString:suffix] recursively:NO],
    };
    if (leg.upper && leg.lower && leg.foot) {
        const SpiderLegAxes axes = LegAxes((BreachSpiderLegPose){
            leg.upper.simdPosition, leg.lower.simdPosition, leg.foot.simdPosition,
        });
        leg.upperBindInverse = simd_transpose(axes.upper);
        leg.lowerBindInverse = simd_transpose(axes.lower);
    }
    return leg;
}

static NSArray<NSString *> *LegNames(void) { return @[@"FL", @"RR", @"FR", @"RL"]; }

@interface BreachSpiderArt ()
@property(nonatomic, readonly) SCNNode *templateNode;
@end

@implementation BreachSpiderArt
- (instancetype)initWithURL:(NSURL *)url {
    if (!(self = [super init])) return nil;
    NSError *error = nil;
    SCNScene *scene = url ? [SCNScene sceneWithURL:url options:nil error:&error] : nil;
    SCNNode *armor = [scene.rootNode childNodeWithName:@"Armor" recursively:YES];
    SCNNode *chassis = [scene.rootNode childNodeWithName:@"Chassis" recursively:YES];
    if (armor.skinner.bones.count != 1 + 3 * BreachSpiderLegCount || !chassis) {
        NSLog(@"SignalBreach: Titan rig unavailable (%@)", error.localizedDescription ?: @"missing skeleton");
        return nil;
    }
    for (NSString *name in LegNames()) {
        const SpiderLeg leg = FindLeg(chassis, name);
        if (!leg.upper || !leg.lower || !leg.foot) {
            NSLog(@"SignalBreach: Titan rig is missing the %@ leg", name);
            return nil;
        }
    }
    BreachPrepareEnemyArmor(armor);
    _templateNode = scene.rootNode;
    return self;
}
@end

@interface BreachArachnid ()
- (instancetype)initWithName:(NSString *)name art:(BreachSpiderArt *)art radius:(float)radius;
@end

@implementation BreachArachnid {
    SpiderLeg _legs[BreachSpiderLegCount];
    BreachSpiderGait _gait;
    BreachAttackMotionClock _attackClock;
}

- (instancetype)initWithName:(NSString *)name art:(BreachSpiderArt *)art radius:(float)radius {
    if ((self = [super initWithName:name radius:radius])) {
        [self attachRig:art.templateNode bodyNamed:@"Chassis"];
        NSArray<NSString *> *names = LegNames();
        for (int i = 0; i < BreachSpiderLegCount; ++i)
            _legs[i] = FindLeg(self.body, names[i]);
    }
    return self;
}

- (void)poseX:(float)x z:(float)z angle:(float)angle moving:(BOOL)moving attack:(BOOL)attack dt:(float)dt {
    const simd_float3 position = (simd_float3){x, 0, z} / self.radius;
    [super poseX:x z:z angle:angle moving:moving attack:attack dt:dt];
    const float drop = .14f * self.recoil + .53f * self.collapse;
    const BreachAttackMotionSample cue=BreachSampleContactMotion(&_attackClock,attack,dt);
    const float live=1-self.collapse;
    const simd_float3 bias={0,-.17f*cue.anticipation*live,
                            (.18f*cue.strike-.085f*cue.anticipation)*live};
    const BreachSpiderPose pose = BreachSpiderGaitUpdateBiased(&_gait, position, angle, false, drop, dt,bias);
    self.node.simdEulerAngles = (simd_float3){0, pose.yaw, 0};
    self.body.simdPosition = pose.chassis;
    for (int i = 0; i < BreachSpiderLegCount; ++i) {
        const BreachSpiderLegPose leg = pose.legs[i];
        const SpiderLeg rig = _legs[i];
        const SpiderLegAxes axes = LegAxes(leg);
        // The apex follows the contact joint as the two plates rotate from their bind pose.
        rig.upper.simdPosition = leg.hip - pose.chassis;
        rig.upper.simdOrientation = simd_quaternion(simd_mul(axes.upper, rig.upperBindInverse));
        rig.lower.simdPosition = leg.knee - pose.chassis;
        rig.lower.simdOrientation = simd_quaternion(simd_mul(axes.lower, rig.lowerBindInverse));
        rig.foot.simdPosition = leg.foot - pose.chassis;
    }
}
@end


@implementation BreachTitan
- (instancetype)initWithArt:(BreachSpiderArt *)art radius:(float)radius {
    return [super initWithName:@"Titan" art:art radius:radius];
}
@end
