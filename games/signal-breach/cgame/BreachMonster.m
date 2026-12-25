#import "BreachMonster.h"
#import "Skeletal.h"

void BreachPrepareEnemyArmor(SCNNode *armor) {
    armor.castsShadow = NO;
    SCNMaterial *finish = armor.geometry.firstMaterial;
    finish.lightingModelName = SCNLightingModelBlinn;
    finish.diffuse.magnificationFilter = SCNFilterModeNearest;
    finish.diffuse.minificationFilter = SCNFilterModeLinear;
    finish.diffuse.mipFilter = SCNFilterModeLinear;
}

@implementation BreachMonster {
    BOOL _reacting, _fatal;
    float _elapsed;
}

- (instancetype)initWithName:(NSString *)name radius:(float)radius {
    if ((self = [super init])) {
        _radius = radius;
        _node = [SCNNode node];
        _node.name = name;
        _node.simdScale = (simd_float3){radius, radius, radius};
    }
    return self;
}

- (void)attachRig:(SCNNode *)templateNode bodyNamed:(NSString *)name {
    SCNNode *rig = SkeletalCloneRig(templateNode);
    if (rig) [_node addChildNode:rig];
    _body = [rig childNodeWithName:name recursively:YES];
}

- (void)releaseCast {}

- (SCNNode *)aimNode { return _body; }

- (BOOL)keepsFallPose { return _fatal && _reacting; }

- (void)reactToHit:(BOOL)fatal {
    if (_fatal) return;
    _fatal = fatal;
    _reacting = YES;
    _elapsed = 0;
}

- (void)poseX:(float)x z:(float)z angle:(float)angle moving:(BOOL)moving attack:(BOOL)attack dt:(float)dt {
    if (_reacting) {
        _elapsed += fmaxf(0, dt);
        // A sharp kick followed by a slower recovery. A killing hit also starts the fall.
        _recoil = simd_smoothstep(0.f, .065f, _elapsed) * (1 - simd_smoothstep(.065f, .34f, _elapsed));
        if (_fatal) {
            _collapse = simd_smoothstep(.08f, .62f, _elapsed);
            _node.opacity = 1 - simd_smoothstep(.84f, 1.16f, _elapsed);
            _reacting = _node.opacity > 0;
        } else {
            _reacting = _elapsed < .34f;
        }
    }
    _node.simdPosition = (simd_float3){x, 0, z};
    _node.simdEulerAngles = (simd_float3){0, angle, 0};
}
@end
