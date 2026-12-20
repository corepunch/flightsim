#import "BreachActorShadow.h"
#import <SpriteKit/SpriteKit.h>

// Project the posed vertices in world space. Keep the node's own transform
// invertible so SceneKit can skin the mesh and animate its parent normally.
static NSString *const ShadowVertex =
    @"#pragma arguments\n"
     "float4x4 shadowMatrix;\n"
     "#pragma body\n"
     "float4 worldPoint = scn_node.modelTransform * _geometry.position;\n"
     "_geometry.position = scn_node.inverseModelTransform * (shadowMatrix * worldPoint);\n";

static void AttachSilhouettes(SCNNode *source, SCNNode *marker, SCNMaterial *material) {
    if (source == marker) return;
    for (SCNNode *child in source.childNodes) AttachSilhouettes(child, marker, material);
    SCNSkinner *skin = source.skinner;
    SCNGeometry *mesh = [skin.baseGeometry ?: source.geometry copy];
    if (!mesh) return;
    mesh.materials = @[material];
    SCNNode *shadow = [SCNNode nodeWithGeometry:mesh];
    shadow.name = @"Deck silhouette";
    shadow.castsShadow = NO;
    shadow.renderingOrder = 1;
    if (skin) {
        // Share the live bones, weights and indices. Only the material differs.
        SCNSkinner *pose = [SCNSkinner skinnerWithBaseGeometry:mesh bones:skin.bones
            boneInverseBindTransforms:skin.boneInverseBindTransforms
            boneWeights:skin.boneWeights boneIndices:skin.boneIndices];
        pose.baseGeometryBindTransform = skin.baseGeometryBindTransform;
        pose.skeleton = skin.skeleton;
        shadow.skinner = pose;
    }
    [source addChildNode:shadow];
}

@implementation BreachActorShadow {
    SCNMaterial *_material;
}

- (instancetype)initWithActor:(SCNNode *)actor excluding:(SCNNode *)marker enemy:(BOOL)enemy {
    if ((self = [super init])) {
        _material = [SCNMaterial material];
        _material.lightingModelName = SCNLightingModelConstant;
        _material.diffuse.contents = [SKColor blackColor];
        _material.transparency = enemy ? .86 : .68;
        _material.transparencyMode = SCNTransparencyModeSingleLayer;
        _material.doubleSided = YES;
        _material.writesToDepthBuffer = NO;
        _material.shaderModifiers = @{SCNShaderModifierEntryPointGeometry: ShadowVertex};
        AttachSilhouettes(actor, marker, _material);
        [self addChildNode:actor];
        [self setDeckHeight:0];
    }
    return self;
}

- (void)setDeckHeight:(float)height {
    self.simdPosition = (simd_float3){0, height, 0};
    // Orthographic projection along -Y. Clear the deck without covering markers.
    SCNMatrix4 projection = SCNMatrix4Identity;
    projection.m22 = 0;
    projection.m42 = height + .013f;
    [_material setValue:[NSValue valueWithSCNMatrix4:projection] forKey:@"shadowMatrix"];
}
@end
