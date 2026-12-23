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
    _parts = kind == BreachSentry
        ? @[@"Wing_L", @"Wing_R", @"Cover_L", @"Cover_R", @"Jaw_L", @"Jaw_R",
            @"Leg0_L", @"Leg0_R", @"Leg1_L", @"Leg1_R", @"Leg2_L", @"Leg2_R"]
        : @[@"Wing_L", @"Wing_R", @"Forewing_L", @"Forewing_R"];
    if (!body || armor.skinner.bones.count != _parts.count + 1) {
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
    if (kind == BreachSentry)
        armor.geometry.firstMaterial.diffuse.magnificationFilter = SCNFilterModeLinear;
    _templateNode = scene.rootNode;
    return self;
}
@end

typedef struct {
    simd_float3 restAngles, strokeAngles, foldedAngles;
} WingMotion;

typedef struct {
    float lift, bobHeight, bobRate, wingHz, restingHeight;
    WingMotion pairs[2];
} InsectFlight;

@interface BreachFlyingInsect ()
- (instancetype)initWithName:(NSString *)name art:(BreachInsectArt *)art radius:(float)radius flight:(InsectFlight)flight;
@end

@implementation BreachFlyingInsect {
    SCNNode *_wings[WingCount];
    InsectFlight _flight;
    @protected InsectMotion _motion;
}

- (instancetype)initWithName:(NSString *)name art:(BreachInsectArt *)art radius:(float)radius flight:(InsectFlight)flight {
    if ((self = [super initWithName:name radius:radius])) {
        _flight = flight;
        [self attachRig:art.templateNode bodyNamed:@"Body"];
        for (int i = 0; i < WingCount; ++i)
            _wings[i] = [self.body childNodeWithName:art.parts[i] recursively:NO];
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
    const float hit = self.recoil, fall = self.collapse;
    const float lift = _flight.lift + sinf(_motion.phase) * _flight.bobHeight;
    const float pitch = (moving ? .14f : 0) - _motion.windup * .09f;
    // Kick back, lose lift, then settle on the belly with the wings folded.
    const float drop = fall * fall;
    const float height = simd_mix(lift + .16f * hit, _flight.restingHeight, drop);
    const float tumble = 4 * fall * (1 - fall);
    self.body.simdPosition = (simd_float3){0, height, -.26f * hit};
    self.body.simdEulerAngles = (simd_float3){
        pitch * (1 - fall) - .36f * hit + .20f * tumble, 0,
        _motion.bank * (1 - fall) + .23f * hit - .32f * tumble
    };

    for (int i = 0; i < WingCount; ++i) {
        const float side = i % 2 ? 1 : -1;
        const WingMotion wingMotion = _flight.pairs[i / 2];
        const float stroke = sinf(_motion.beat + (i >= 2 ? .74f : 0));
        SCNNode *wing = _wings[i];
        simd_float3 angles = wingMotion.restAngles + wingMotion.strokeAngles * stroke;
        angles.z += .40f * hit;
        wing.simdEulerAngles = simd_mix(angles, wingMotion.foldedAngles, fall) * (simd_float3){1, side, side};
    }
}
@end

@implementation BreachDragonfly
- (instancetype)initWithArt:(BreachInsectArt *)art radius:(float)radius {
    const InsectFlight flight = {
        .lift = 1.62f, .bobHeight = .115f, .bobRate = 9, .wingHz = 13, .restingHeight = .32f,
        .pairs = {
            {{0, 0, .15f}, {0, .12f, .72f}, {0, .88f, -.16f}},
            {{0, 0, .15f}, {0, .12f, .72f}, {0, .65f, -.21f}},
        },
    };
    return [super initWithName:@"Skitter" art:art radius:radius flight:flight];
}
@end

@implementation BreachBeetle {
    SCNNode *_jaws[2], *_legs[6];
}
- (instancetype)initWithArt:(BreachInsectArt *)art radius:(float)radius {
    const InsectFlight flight = {
        .lift = 1.45f, .bobHeight = .09f, .bobRate = 6.5f, .wingHz = 9.5f, .restingHeight = .39f,
        .pairs = {
            {{0, 0, .20f}, {0, .07f, .48f}, {0, .35f, -.33f}},
            {{-.035f, -.045f, .105f}, {0, 0, .02f}, {0, 0, 0}},
        },
    };
    if ((self = [super initWithName:@"Sentry" art:art radius:radius flight:flight])) {
        for (int i = 0; i < 2; ++i)
            _jaws[i] = [self.body childNodeWithName:art.parts[WingCount+i] recursively:NO];
        for (int i = 0; i < 6; ++i)
            _legs[i] = [self.body childNodeWithName:art.parts[WingCount+2+i] recursively:NO];
    }
    return self;
}

- (void)poseX:(float)x z:(float)z angle:(float)angle moving:(BOOL)moving attack:(BOOL)attack dt:(float)dt {
    [super poseX:x z:z angle:angle moving:moving attack:attack dt:dt];
    const float fall = self.collapse, hit = self.recoil;
    const float gape = .035f * sinf(_motion.phase) + .43f * _motion.windup + .29f * hit;
    for (int i = 0; i < 2; ++i) {
        const float side = i ? 1 : -1;
        _jaws[i].simdEulerAngles = (simd_float3){-.15f*hit, side*simd_mix(gape, .25f, fall), 0};
    }
    for (int i = 0; i < 6; ++i) {
        const float side = i % 2 ? 1 : -1;
        const float twitch = sinf(_motion.phase * 1.6f + i * 2.4f);
        const float sweep = (moving ? .28f : 0) + .07f*twitch - .19f*hit;
        const float curl = simd_mix(.05f*twitch - .32f*hit, -2.93f, fall);
        _legs[i].simdEulerAngles = (simd_float3){0, side*sweep*(1-fall), side*curl};
    }
}
@end
