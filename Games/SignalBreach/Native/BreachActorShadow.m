#import "BreachActorShadow.h"

static NSString *const ShadowVertex =
    @"#pragma varyings\n"
     "float2 shadowPoint;\n"
     "#pragma arguments\n"
     "float4 shadowBounds;\n"
     "#pragma body\n"
     "out.shadowPoint = _geometry.position.xy * shadowBounds.xy + shadowBounds.zw;\n";

static NSString *const ShadowFragment =
    @"#pragma arguments\n"
     "float4 link0;\n"
     "float4 link1;\n"
     "float4 link2;\n"
     "float4 link3;\n"
     "float4 link4;\n"
     "float4 link5;\n"
     "float4 link6;\n"
     "float4 link7;\n"
     "float4 link8;\n"
     "float4 widths0;\n"
     "float4 widths1;\n"
     "float4 widths2;\n"
     "float shadowOpacity;\n"
     "#pragma declaration\n"
     "float coverage(float2 p, float4 ends, float radius) {\n"
     "    float2 axis = ends.zw - ends.xy;\n"
     "    float2 rel = p - ends.xy;\n"
     "    float t = clamp(dot(rel, axis) / max(dot(axis, axis), .00001), 0.0, 1.0);\n"
     "    return 1.0 - smoothstep(radius - .04, radius + .07, length(rel - axis * t));\n"
     "}\n"
     "#pragma transparent\n"
     "#pragma body\n"
     "float2 p = in.shadowPoint;\n"
     "float opacity = coverage(p, link0, widths0.x);\n"
     "opacity = max(opacity, coverage(p, link1, widths0.y));\n"
     "opacity = max(opacity, coverage(p, link2, widths0.z));\n"
     "opacity = max(opacity, coverage(p, link3, widths0.w));\n"
     "opacity = max(opacity, coverage(p, link4, widths1.x));\n"
     "opacity = max(opacity, coverage(p, link5, widths1.y));\n"
     "opacity = max(opacity, coverage(p, link6, widths1.z));\n"
     "opacity = max(opacity, coverage(p, link7, widths1.w));\n"
     "opacity = max(opacity, coverage(p, link8, widths2.x));\n"
     "_output.color = float4(0.0, 0.0, 0.0, shadowOpacity * opacity);\n";

static NSValue *ShadowVector(simd_float4 value) {
    return [NSValue valueWithSCNVector4:SCNVector4Make(value.x, value.y, value.z, value.w)];
}

// The unit plane rotates onto X/Z with its local +Y facing -Z.
static simd_float2 Project(simd_float3 point, simd_float3 ray) {
    const simd_float3 ground = point + ray * point.y;
    return (simd_float2){ground.x, -ground.z};
}

@implementation BreachActorShadow {
    SCNNode *_plane;
    SCNMaterial *_material;
    simd_float3 _ray;
}

- (instancetype)initWithParent:(SCNNode *)parent lightDirection:(simd_float3)direction
                      strength:(BreachShadowStrength)strength {
    if ((self = [super init])) {
        _ray = direction / -direction.y;
        _material = [SCNMaterial material];
        _material.lightingModelName = SCNLightingModelConstant;
        _material.writesToDepthBuffer = NO;
        _material.shaderModifiers = @{
            SCNShaderModifierEntryPointGeometry: ShadowVertex,
            SCNShaderModifierEntryPointFragment: ShadowFragment,
        };
        [_material setValue:strength == BreachShadowMonster ? @.675f : @.45f forKey:@"shadowOpacity"];
        SCNPlane *geometry = [SCNPlane planeWithWidth:1 height:1];
        geometry.firstMaterial = _material;
        _plane = [SCNNode nodeWithGeometry:geometry];
        _plane.name = @"Ground shadow";
        _plane.simdEulerAngles = (simd_float3){-(float)M_PI_2, 0, 0};
        _plane.castsShadow = NO;
        _plane.renderingOrder = 1;
        _plane.hidden = YES;
        [parent addChildNode:_plane];
    }
    return self;
}

- (void)drawCapsules:(const BreachShadowCapsule *)capsules count:(int)count yaw:(float)yaw {
    static NSString *const keys[BreachShadowCapsuleCount] = {
        @"link0", @"link1", @"link2", @"link3", @"link4", @"link5", @"link6", @"link7", @"link8",
    };
    static NSString *const widthKeys[] = {@"widths0", @"widths1", @"widths2"};
    const simd_float3 ray = simd_act(simd_quaternion(-yaw, (simd_float3){0, 1, 0}), _ray);
    float radii[12] = {0};
    simd_float2 min = INFINITY, max = -INFINITY;
    for (int i = 0; i < BreachShadowCapsuleCount; ++i) {
        simd_float4 ends = 0;
        radii[i] = -1;
        if (i < count && capsules[i].radius > 0) {
            const simd_float2 a = Project(capsules[i].start, ray), b = Project(capsules[i].end, ray);
            radii[i] = capsules[i].radius;
            const float edge = radii[i] + .08f;
            min = simd_min(min, simd_min(a, b) - edge);
            max = simd_max(max, simd_max(a, b) + edge);
            ends = simd_make_float4(a, b);
        }
        [_material setValue:ShadowVector(ends) forKey:keys[i]];
    }
    for (int i = 0; i < 3; ++i) {
        const float *r = radii + i * 4;
        [_material setValue:ShadowVector((simd_float4){r[0], r[1], r[2], r[3]}) forKey:widthKeys[i]];
    }
    _plane.hidden = !isfinite(min.x);
    if (_plane.hidden) return;
    const simd_float2 size = max - min, center = (max + min) * .5f;
    [_material setValue:ShadowVector(simd_make_float4(size, center)) forKey:@"shadowBounds"];
    _plane.simdPosition = (simd_float3){center.x, .013f, -center.y};
    _plane.simdScale = (simd_float3){size.x, size.y, 1};
}
@end
