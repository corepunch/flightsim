#import "BreachRollingMonster.h"
#import <string.h>

static const simd_float3 Up = {0, 1, 0};

static NSData *ShellVertices(SCNGeometry *geometry) {
    SCNGeometrySource *source = [geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    if (!source.floatComponents || source.bytesPerComponent != sizeof(float) || source.componentsPerVector != 3)
        return nil;
    NSMutableData *vertices = [NSMutableData dataWithLength:source.vectorCount * sizeof(simd_float3)];
    simd_float3 *points = vertices.mutableBytes;
    const uint8_t *bytes = source.data.bytes;
    for (NSInteger i = 0; i < source.vectorCount; ++i)
        memcpy(&points[i], bytes + source.dataOffset + i * source.dataStride, 3 * sizeof(float));
    return vertices;
}

@interface BreachRollingArt ()
@property(nonatomic, readonly) SCNNode *templateNode;
@property(nonatomic, readonly) NSData *shellVertices;
@end

@implementation BreachRollingArt
- (instancetype)initWithURL:(NSURL *)url {
    if (!(self = [super init])) return nil;
    NSError *error = nil;
    SCNScene *scene = url ? [SCNScene sceneWithURL:url options:nil error:&error] : nil;
    SCNNode *armor = [scene.rootNode childNodeWithName:@"Armor" recursively:YES];
    _shellVertices = ShellVertices(armor.geometry);
    if (!_shellVertices.length || armor.skinner.bones.count != 1 ||
        ![armor.skinner.bones.firstObject.name isEqualToString:@"Body"]) {
        NSLog(@"SignalBreach: Roller rig unavailable (%@)", error.localizedDescription ?: @"missing shell");
        return nil;
    }
    BreachPrepareEnemyArmor(armor);
    _templateNode = scene.rootNode;
    return self;
}
@end

@interface BreachRollingMonster ()
- (instancetype)initWithName:(NSString *)name art:(BreachRollingArt *)art radius:(float)radius
               lightDirection:(simd_float3)direction shadowRadius:(float)shadowRadius;
@end

@implementation BreachRollingMonster {
    SCNNode *_shell;
    NSData *_shellVertices;
    float _shadowRadius, _supportHeight;
    simd_float3 _lastPosition;
    simd_quatf _spin;
    BOOL _started;
}

- (instancetype)initWithName:(NSString *)name art:(BreachRollingArt *)art radius:(float)radius
               lightDirection:(simd_float3)direction shadowRadius:(float)shadowRadius {
    if ((self = [super initWithName:name radius:radius lightDirection:direction])) {
        SCNNode *model = [self attachRig:art.templateNode];
        _shell = [model childNodeWithName:@"Body" recursively:YES];
        _shellVertices = art.shellVertices;
        _shadowRadius = shadowRadius;
    }
    return self;
}

- (float)supportHeight {
    const simd_float3 down = simd_act(simd_inverse(_spin), -Up);
    const simd_float3 *points = _shellVertices.bytes;
    const NSUInteger count = _shellVertices.length / sizeof *points;
    float height = 0;
    for (NSUInteger i = 0; i < count; ++i)
        height = fmaxf(height, simd_dot(down, points[i]));
    return height;
}

- (void)poseX:(float)x z:(float)z angle:(float)angle moving:(BOOL)moving attack:(BOOL)attack dt:(float)dt {
    const simd_float3 at = {x, 0, z};
    const simd_float3 travel = (at - _lastPosition) / self.radius;
    const float distance = simd_length(travel);
    const simd_quatf facing = simd_quaternion(angle, Up);
    if (!_started || distance > 2) {
        _started = YES;
        _spin = facing;
    } else if (distance > .0001f) {
        const simd_float3 axis = simd_normalize(simd_cross(Up, travel));
        const simd_quatf step = simd_quaternion(distance / _supportHeight, axis);
        _spin = simd_normalize(simd_mul(step, _spin));
    } else {
        _spin = simd_slerp(_spin, facing, 1 - expf(-dt * (attack ? 18 : 10)));
    }
    _lastPosition = at;
    _supportHeight = [self supportHeight];
    [super poseX:x z:z angle:angle moving:moving attack:attack dt:dt];
    _shell.simdOrientation = simd_mul(simd_inverse(facing), _spin);
    _shell.simdPosition = Up * _supportHeight;
    const BreachShadowCapsule shadow = {_shell.simdPosition, _shell.simdPosition, _shadowRadius};
    [self drawShadow:&shadow count:1 yaw:angle];
}
@end

@implementation BreachRoller
- (instancetype)initWithArt:(BreachRollingArt *)art radius:(float)radius lightDirection:(simd_float3)direction {
    return [super initWithName:@"Roller" art:art radius:radius lightDirection:direction shadowRadius:.71f];
}
@end
