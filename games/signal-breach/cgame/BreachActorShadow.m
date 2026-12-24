#import "BreachActorShadow.h"
#import "Skeletal.h"
#import <SpriteKit/SpriteKit.h>

enum { ShadowCategory = 1 << 8 };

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
    SCNNode *shadow = SkeletalCopyMesh(source);
    if (!shadow) return;
    shadow.geometry.materials = @[material];
    shadow.name = @"Deck silhouette";
    shadow.castsShadow = NO;
    shadow.categoryBitMask = ShadowCategory;
    [source addChildNode:shadow];
}

@implementation BreachActorShadow {
    SCNMaterial *_material;
}

// Keep the scene depth so the shadow only reaches visible deck pixels.
// Test against zero, then increment only on a depth pass. All actors and
// both triangle windings share that one stencil for the entire frame.
+ (SCNTechnique *)deckTechnique {
    return [SCNTechnique techniqueWithDictionary:[self deckTechniqueDescription]];
}

+ (NSDictionary *)deckTechniqueDescription {
    NSDictionary *outputs = @{@"color": @"COLOR", @"depth": @"deckDepth"};
    NSDictionary *scene = @{
        @"draw": @"DRAW_SCENE", @"excludeCategoryMask": @(ShadowCategory), @"outputs": outputs,
        @"colorStates": @{@"clear": @YES, @"clearColor": @"sceneBackground"},
        @"depthStates": @{@"clear": @YES},
    };
    NSDictionary *coverage = @{
        @"function": @"equal", @"referenceValue": @0, @"readMask": @1, @"writeMask": @1,
        @"pass": @"increment", @"fail": @"keep", @"depthFail": @"keep",
    };
    NSDictionary *shadows = @{
        @"draw": @"DRAW_SCENE", @"includeCategoryMask": @(ShadowCategory), @"outputs": outputs,
        @"colorStates": @{@"clear": @NO},
        @"depthStates": @{@"clear": @NO, @"enableRead": @YES, @"enableWrite": @NO},
        @"stencilStates": @{
            @"clear": @YES, @"enable": @YES,
            @"behavior": coverage, @"backFaceBehavior": coverage,
        },
    };
    return @{
        @"sequence": @[@"scene", @"shadows"],
        @"passes": @{@"scene": scene, @"shadows": shadows},
        @"targets": @{@"deckDepth": @{@"type": @"depth", @"format": @"depth32Float_stencil8"}},
    };
}

- (instancetype)initWithActor:(SCNNode *)actor excluding:(SCNNode *)marker {
    if ((self = [super init])) {
        _material = [SCNMaterial material];
        _material.lightingModelName = SCNLightingModelConstant;
        _material.diffuse.contents = [SKColor blackColor];
        _material.transparency = .75;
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
