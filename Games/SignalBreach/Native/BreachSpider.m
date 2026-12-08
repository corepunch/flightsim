#import "BreachSpider.h"
#import "BreachSpiderGait.h"
#import "BreachActorShadow.h"
#import <SpriteKit/SpriteKit.h>

typedef struct { SCNNode *upper, *lower, *knee, *foot; } SpiderLeg;

static SCNMaterial *SpiderMaterial(uint32_t rgb, BOOL lit) {
    SCNMaterial *material = [SCNMaterial material];
    material.diffuse.contents = [SKColor colorWithRed:(rgb >> 16 & 255) / 255.0
                                               green:(rgb >> 8 & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:1];
    material.lightingModelName = lit ? SCNLightingModelBlinn : SCNLightingModelConstant;
    return material;
}

static SCNNode *Armor(SCNNode *parent, simd_float3 center, simd_float3 size, float bevel, SCNMaterial *material) {
    SCNBox *shape = [SCNBox boxWithWidth:size.x height:size.y length:size.z chamferRadius:bevel];
    shape.chamferSegmentCount = 1;
    shape.firstMaterial = material;
    SCNNode *node = [SCNNode nodeWithGeometry:shape];
    node.castsShadow = NO;
    node.simdPosition = center;
    [parent addChildNode:node];
    return node;
}

static void SetLink(SCNNode *node, simd_float3 start, simd_float3 end) {
    const simd_float3 delta = end - start;
    const float length = simd_length(delta);
    node.simdPosition = (start + end) * .5f;
    node.simdOrientation = simd_quaternion((simd_float3){0, 0, 1}, delta / length);
    node.simdScale = (simd_float3){1, 1, length};
}

@implementation BreachSpider {
    SCNNode *_chassis;
    BreachActorShadow *_shadow;
    SpiderLeg _legs[BreachSpiderLegCount];
    BreachSpiderGait _gait;
    float _radius;
}

- (instancetype)initWithRadius:(float)radius color:(uint32_t)color lightDirection:(simd_float3)direction {
    if ((self = [super init])) {
        _radius = radius;
        _node = [SCNNode node];
        _node.name = @"Titan";
        _node.simdScale = (simd_float3){radius, radius, radius};
        _shadow = [[BreachActorShadow alloc] initWithParent:_node lightDirection:direction];
        _chassis = [SCNNode node];
        [_node addChildNode:_chassis];

        SCNMaterial *frame = SpiderMaterial(0x293449, YES);
        SCNMaterial *shell = SpiderMaterial(0x596d82, YES);
        SCNMaterial *joints = SpiderMaterial(0x9caab5, YES);
        SCNMaterial *signal = SpiderMaterial(color, NO);
        Armor(_chassis, (simd_float3){0, 0, 0}, (simd_float3){.87f, .34f, 1.03f}, .10f, frame);
        Armor(_chassis, (simd_float3){0, .23f, -.10f}, (simd_float3){.82f, .32f, .79f}, .13f, shell);
        Armor(_chassis, (simd_float3){0, .37f, -.15f}, (simd_float3){.25f, .08f, .49f}, .026f, frame);
        Armor(_chassis, (simd_float3){0, .05f, .50f}, (simd_float3){.51f, .25f, .27f}, .065f, shell);
        Armor(_chassis, (simd_float3){0, .075f, .635f}, (simd_float3){.29f, .073f, .028f}, .012f, signal);
        for (int side = -1; side <= 1; side += 2) {
            Armor(_chassis, (simd_float3){side * .33f, -.07f, .52f},
                  (simd_float3){.16f, .16f, .36f}, .045f, frame);
            Armor(_chassis, (simd_float3){side * .25f, .391f, -.12f},
                  (simd_float3){.075f, .031f, .39f}, .012f, signal);
        }

        for (int i = 0; i < BreachSpiderLegCount; ++i) {
            _legs[i] = (SpiderLeg){
                .upper = Armor(_node, 0, (simd_float3){.22f, .19f, 1}, .047f, shell),
                .lower = Armor(_node, 0, (simd_float3){.13f, .14f, 1}, .036f, frame),
                .knee = Armor(_node, 0, (simd_float3){.24f, .23f, .22f}, .065f, joints),
                .foot = Armor(_node, 0, (simd_float3){.19f, .11f, .24f}, .037f, joints),
            };
        }
    }
    return self;
}

- (void)poseX:(float)x z:(float)z angle:(float)angle moving:(BOOL)moving attack:(BOOL)attack dt:(float)dt {
    _node.simdPosition = (simd_float3){x, 0, z};
    const BreachSpiderPose pose = BreachSpiderGaitUpdate(&_gait, _node.simdPosition / _radius, angle, attack, dt);
    _node.simdEulerAngles = (simd_float3){0, pose.yaw, 0};
    _chassis.simdPosition = pose.chassis;
    BreachShadowCapsule shadow[BreachShadowCapsuleCount] = {
        {pose.chassis + (simd_float3){0, .13f, -.26f}, pose.chassis + (simd_float3){0, .08f, .32f}, .38f},
    };
    for (int i = 0; i < BreachSpiderLegCount; ++i) {
        const BreachSpiderLegPose leg = pose.legs[i];
        const SpiderLeg rig = _legs[i];
        SetLink(rig.upper, leg.hip, leg.knee);
        SetLink(rig.lower, leg.knee, leg.foot);
        rig.knee.simdPosition = leg.knee;
        rig.foot.simdPosition = leg.foot + (simd_float3){0, .055f, 0};
        shadow[1 + 2 * i] = (BreachShadowCapsule){leg.hip, leg.knee, .11f};
        shadow[2 + 2 * i] = (BreachShadowCapsule){leg.knee, leg.foot, .075f};
    }
    [_shadow drawCapsules:shadow count:BreachShadowCapsuleCount yaw:pose.yaw];
}
@end
