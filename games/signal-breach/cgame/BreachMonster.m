#import "BreachMonster.h"

@implementation BreachMonster

- (instancetype)initWithName:(NSString *)name radius:(float)radius {
    if ((self = [super init])) {
        _radius = radius;
        _node = [SCNNode node];
        _node.name = name;
        _node.simdScale = (simd_float3){radius, radius, radius};
    }
    return self;
}

- (SCNNode *)attachRig:(SCNNode *)templateNode {
    SCNNode *rig = BreachCloneRig(templateNode);
    [_node addChildNode:rig];
    return rig;
}

- (void)poseX:(float)x z:(float)z angle:(float)angle moving:(BOOL)moving attack:(BOOL)attack dt:(float)dt {
    _node.simdPosition = (simd_float3){x, 0, z};
    _node.simdEulerAngles = (simd_float3){0, angle, 0};
}
@end
