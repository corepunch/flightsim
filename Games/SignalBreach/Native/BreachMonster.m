#import "BreachMonster.h"

@implementation BreachMonster {
    BreachActorShadow *_shadow;
    SCNNode *_armor;
}

- (instancetype)initWithName:(NSString *)name radius:(float)radius lightDirection:(simd_float3)direction {
    if ((self = [super init])) {
        _radius = radius;
        _node = [SCNNode node];
        _node.name = name;
        _node.simdScale = (simd_float3){radius, radius, radius};
        _shadow = [[BreachActorShadow alloc] initWithParent:_node lightDirection:direction strength:BreachShadowMonster];
    }
    return self;
}

- (SCNNode *)attachRig:(SCNNode *)templateNode {
    SCNNode *rig = [templateNode clone];
    SCNNode *armor = [rig childNodeWithName:@"Armor" recursively:YES];
    SCNSkinner *source = armor.skinner;
    NSMutableArray<SCNNode *> *bones = [NSMutableArray arrayWithCapacity:source.bones.count];
    for (SCNNode *bone in source.bones)
        [bones addObject:[rig childNodeWithName:bone.name recursively:YES]];
    // SceneKit keeps the template joint references when it clones a USDZ rig.
    // Each actor must bind the mesh to the joints it actually poses.
    SCNSkinner *skin = [SCNSkinner skinnerWithBaseGeometry:source.baseGeometry ?: armor.geometry
                                                   bones:bones boneInverseBindTransforms:source.boneInverseBindTransforms
                                             boneWeights:source.boneWeights boneIndices:source.boneIndices];
    skin.baseGeometryBindTransform = source.baseGeometryBindTransform;
    if (source.skeleton.name) skin.skeleton = [rig childNodeWithName:source.skeleton.name recursively:YES];
    armor.skinner = skin;
    _armor = armor;
    [_node addChildNode:rig];
    return rig;
}

- (void)applyArmorPaint:(SCNMaterial *)paint {
    SCNSkinner *skin = _armor.skinner;
    SCNGeometry *geometry = [skin.baseGeometry copy];
    geometry.firstMaterial = paint;
    _armor.geometry = geometry;
    skin.baseGeometry = geometry;
}

- (void)poseX:(float)x z:(float)z angle:(float)angle moving:(BOOL)moving attack:(BOOL)attack dt:(float)dt {
    _node.simdPosition = (simd_float3){x, 0, z};
    _node.simdEulerAngles = (simd_float3){0, angle, 0};
}

- (void)drawShadow:(const BreachShadowCapsule *)capsules count:(int)count yaw:(float)yaw {
    [_shadow drawCapsules:capsules count:count yaw:yaw];
}
@end
