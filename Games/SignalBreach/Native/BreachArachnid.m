#import "BreachArachnid.h"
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

typedef struct {
    BreachShadowCapsule chassis;
    float upperRadius, lowerRadius;
} ArachnidShadow;

@interface BreachArachnid ()
- (instancetype)initWithName:(NSString *)name art:(BreachSpiderArt *)art radius:(float)radius
               lightDirection:(simd_float3)direction shadow:(ArachnidShadow)shadow;
@end

@implementation BreachArachnid {
    SCNNode *_chassis;
    ArachnidShadow _shadow;
    SpiderLeg _legs[BreachSpiderLegCount];
    BreachSpiderGait _gait;
}

- (instancetype)initWithName:(NSString *)name art:(BreachSpiderArt *)art radius:(float)radius
               lightDirection:(simd_float3)direction shadow:(ArachnidShadow)shadow {
    if ((self = [super initWithName:name radius:radius lightDirection:direction])) {
        _shadow = shadow;
        SCNNode *model = [self attachRig:art.templateNode];
        _chassis = [model childNodeWithName:@"Chassis" recursively:YES];
        NSArray<NSString *> *names = LegNames();
        for (int i = 0; i < BreachSpiderLegCount; ++i)
            _legs[i] = FindLeg(_chassis, names[i]);
    }
    return self;
}

- (void)poseX:(float)x z:(float)z angle:(float)angle moving:(BOOL)moving attack:(BOOL)attack dt:(float)dt {
    const simd_float3 position = (simd_float3){x, 0, z} / self.radius;
    const BreachSpiderPose pose = BreachSpiderGaitUpdate(&_gait, position, angle, attack, dt);
    [super poseX:x z:z angle:pose.yaw moving:moving attack:attack dt:dt];
    _chassis.simdPosition = pose.chassis;
    BreachShadowCapsule shadow[BreachShadowCapsuleCount] = {
        {pose.chassis + _shadow.chassis.start, pose.chassis + _shadow.chassis.end, _shadow.chassis.radius},
    };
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
        shadow[1 + 2 * i] = (BreachShadowCapsule){leg.hip, leg.knee, _shadow.upperRadius};
        shadow[2 + 2 * i] = (BreachShadowCapsule){leg.knee, leg.foot, _shadow.lowerRadius};
    }
    [self drawShadow:shadow count:BreachShadowCapsuleCount yaw:pose.yaw];
}
@end


@implementation BreachTitan
- (instancetype)initWithArt:(BreachSpiderArt *)art radius:(float)radius lightDirection:(simd_float3)direction {
    const ArachnidShadow shadow = {
        .chassis = {{0, .13f, -.34f}, {0, .08f, .35f}, .43f},
        .upperRadius = .135f,
        .lowerRadius = .09f,
    };
    return [super initWithName:@"Titan" art:art radius:radius lightDirection:direction shadow:shadow];
}
@end
