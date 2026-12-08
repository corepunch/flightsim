#import "BreachFlyingInsect.h"

enum { WingCount = 4 };

typedef struct {
    float yaw, bank, phase, beat, windup;
    BOOL started;
} InsectMotion;

@interface BreachInsectArt ()
@property(nonatomic, readonly) SCNNode *templateNode;
@property(nonatomic, readonly) NSArray<NSString *> *parts;
@end

@implementation BreachInsectArt
- (instancetype)initWithURL:(NSURL *)url kind:(BreachEnemyKind)kind {
    if (!(self = [super init])) return nil;
    NSError *error = nil;
    SCNScene *scene = url ? [SCNScene sceneWithURL:url options:nil error:&error] : nil;
    SCNNode *body = [scene.rootNode childNodeWithName:@"Body" recursively:YES];
    SCNNode *armor = [scene.rootNode childNodeWithName:@"Armor" recursively:YES];
    _parts = kind == BreachSentry ? @[@"Wing_L", @"Wing_R", @"Cover_L", @"Cover_R"]
                                 : @[@"Wing_L", @"Wing_R", @"Forewing_L", @"Forewing_R"];
    if (!body || armor.skinner.bones.count != WingCount + 1) {
        NSLog(@"SignalBreach: %@ rig unavailable (%@)", url.lastPathComponent ?: @"insect",
              error.localizedDescription ?: @"missing skeleton");
        return nil;
    }
    for (NSString *part in _parts)
        if (![body childNodeWithName:part recursively:NO]) {
            NSLog(@"SignalBreach: %@ rig is missing %@", url.lastPathComponent, part);
            return nil;
        }
    BreachPrepareEnemyArmor(armor);
    _templateNode = scene.rootNode;
    return self;
}
@end

typedef struct {
    simd_float3 restAngles, strokeAngles, shadowTip;
    float shadowRadius;
} WingMotion;

typedef struct {
    float lift, bobHeight, bobRate, wingHz;
    BreachShadowCapsule hull;
    WingMotion pairs[2];
} InsectFlight;

@interface BreachFlyingInsect ()
- (instancetype)initWithName:(NSString *)name art:(BreachInsectArt *)art radius:(float)radius
               lightDirection:(simd_float3)direction flight:(InsectFlight)flight;
@end

@implementation BreachFlyingInsect {
    SCNNode *_body, *_wings[WingCount];
    InsectFlight _flight;
    InsectMotion _motion;
}

- (instancetype)initWithName:(NSString *)name art:(BreachInsectArt *)art radius:(float)radius
               lightDirection:(simd_float3)direction flight:(InsectFlight)flight {
    if ((self = [super initWithName:name radius:radius lightDirection:direction])) {
        _flight = flight;
        SCNNode *model = [self attachRig:art.templateNode];
        _body = [model childNodeWithName:@"Body" recursively:YES];
        for (int i = 0; i < WingCount; ++i)
            _wings[i] = [_body childNodeWithName:art.parts[i] recursively:NO];
    }
    return self;
}

- (void)poseX:(float)x z:(float)z angle:(float)angle moving:(BOOL)moving attack:(BOOL)attack dt:(float)dt {
    const float revolution = 2 * (float)M_PI;
    if (!_motion.started)
        _motion = (InsectMotion){.yaw = angle, .phase = remainderf(x + z * 1.7f, revolution), .started = YES};
    const float turn = remainderf(angle - _motion.yaw, revolution);
    const float follow = 1 - expf(-dt * 13);
    _motion.yaw = remainderf(_motion.yaw + turn * follow, revolution);
    _motion.bank = simd_mix(_motion.bank, fmaxf(-.36f, fminf(.36f, turn * .7f)), follow);
    _motion.windup = simd_mix(_motion.windup, attack ? 1.f : 0.f, follow);
    _motion.phase = remainderf(_motion.phase + dt * _flight.bobRate, revolution);
    _motion.beat = remainderf(_motion.beat + dt * revolution * _flight.wingHz, revolution);

    [super poseX:x z:z angle:_motion.yaw moving:moving attack:attack dt:dt];
    const float lift = _flight.lift + sinf(_motion.phase) * _flight.bobHeight;
    const float pitch = (moving ? .14f : 0) - _motion.windup * .09f;
    _body.simdPosition = (simd_float3){0, lift, 0};
    _body.simdEulerAngles = (simd_float3){pitch, 0, _motion.bank};

    SCNNode *root = self.node;
    BreachShadowCapsule shadow[WingCount + 1] = {
        {[root simdConvertPosition:_flight.hull.start fromNode:_body],
         [root simdConvertPosition:_flight.hull.end fromNode:_body], _flight.hull.radius},
    };
    for (int i = 0; i < WingCount; ++i) {
        const float side = i % 2 ? 1 : -1;
        const WingMotion wingMotion = _flight.pairs[i / 2];
        const float stroke = sinf(_motion.beat + (i >= 2 ? .74f : 0));
        SCNNode *wing = _wings[i];
        wing.simdEulerAngles = (wingMotion.restAngles + wingMotion.strokeAngles*stroke) * (simd_float3){1, side, side};
        shadow[i + 1] = (BreachShadowCapsule){
            [root simdConvertPosition:0 fromNode:wing],
            [root simdConvertPosition:wingMotion.shadowTip * (simd_float3){side, 1, 1} fromNode:wing],
            wingMotion.shadowRadius,
        };
    }
    [self drawShadow:shadow count:WingCount + 1 yaw:_motion.yaw];
}
@end

@implementation BreachDragonfly
- (instancetype)initWithArt:(BreachInsectArt *)art radius:(float)radius lightDirection:(simd_float3)direction {
    const InsectFlight flight = {
        .lift = 1.62f, .bobHeight = .115f, .bobRate = 9, .wingHz = 13,
        .hull = {{0, 0, -1.32f}, {0, 0, .60f}, .33f},
        .pairs = {
            {{0, 0, .15f}, {0, .12f, .72f}, {1.59f, 0, -.23f}, .115f},
            {{0, 0, .15f}, {0, .12f, .72f}, {1.37f, 0, -.39f}, .115f},
        },
    };
    return [super initWithName:@"Skitter" art:art radius:radius lightDirection:direction flight:flight];
}
@end

@implementation BreachBeetle
- (instancetype)initWithArt:(BreachInsectArt *)art radius:(float)radius lightDirection:(simd_float3)direction {
    const InsectFlight flight = {
        .lift = 1.28f, .bobHeight = .075f, .bobRate = 6.5f, .wingHz = 8.5f,
        .hull = {{0, 0, -.54f}, {0, 0, .60f}, .49f},
        .pairs = {
            {{0, 0, .15f}, {0, .12f, .56f}, {1.33f, 0, -.50f}, .115f},
            {{-.12f, -.29f, .54f}, {0, 0, .035f}, {.42f, 0, -.82f}, .19f},
        },
    };
    return [super initWithName:@"Sentry" art:art radius:radius lightDirection:direction flight:flight];
}
@end
