#import "LocomotionReview.h"
#import <AppKit/AppKit.h>

// MARK: - One repeating square metre

static NSImage *Grid(void) {
    // Texel centres straddle the metre seam. The two boundary half-lines
    // form a single major line when the sampler repeats the tile.
    const int size = 200;
    NSBitmapImageRep *tile = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:size pixelsHigh:size bitsPerSample:8 samplesPerPixel:1 hasAlpha:NO isPlanar:NO
        colorSpaceName:NSCalibratedWhiteColorSpace bytesPerRow:size bitsPerPixel:8];
    for (int y=0; y<size; ++y) for (int x=0; x<size; ++x) {
        BOOL major = x==0 || y==0 || x==size-1 || y==size-1;
        tile.bitmapData[y*size+x] = major ? 118 : (x%20==0 || y%20==0 ? 161 : 184);
    }
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(size,size)];
    [image addRepresentation:tile];
    return image;
}

static SCNNode *Light(SCNNode *parent, SCNLightType type, CGFloat intensity) {
    SCNNode *node = SCNNode.node;
    node.light = SCNLight.light;
    node.light.type = type;
    node.light.intensity = intensity;
    [parent addChildNode:node];
    return node;
}

// MARK: - Inspection markers

static SCNNode *ReviewMarker(SCNNode *parent, SCNGeometry *shape, NSColor *color) {
    SCNMaterial *material = SCNMaterial.material;
    material.lightingModelName = SCNLightingModelConstant;
    material.diffuse.contents = color;
    material.readsFromDepthBuffer = NO;
    material.writesToDepthBuffer = NO;
    shape.materials = @[material];
    SCNNode *node = [SCNNode nodeWithGeometry:shape];
    node.castsShadow = NO;
    node.renderingOrder = 100;
    [parent addChildNode:node];
    return node;
}

@implementation LocomotionReviewStage {
    SCNNode *_sun, *_links[2][2], *_shoe[2], *_target;
}
- (instancetype)init {
    if (!(self=[super init])) return nil;
    _scene = SCNScene.scene;
    NSColor *grey = [NSColor colorWithWhite:.71 alpha:1];
    _scene.background.contents = grey;
    _scene.fogColor = grey;
    _scene.fogStartDistance = 7;
    _scene.fogEndDistance = 20;
    SCNNode *parent = _scene.rootNode;
    SCNPlane *plane = [SCNPlane planeWithWidth:50 height:50];
    SCNMaterial *floor = SCNMaterial.material;
    floor.lightingModelName = SCNLightingModelLambert;
    floor.diffuse.contents = Grid();
    floor.diffuse.wrapS = floor.diffuse.wrapT = SCNWrapModeRepeat;
    floor.diffuse.contentsTransform = SCNMatrix4MakeScale(50,50,1);
    floor.diffuse.mipFilter = SCNFilterModeLinear;
    floor.diffuse.maxAnisotropy = 8;
    plane.materials = @[floor];
    SCNNode *ground = [SCNNode nodeWithGeometry:plane];
    ground.name = @"50m grid";
    ground.castsShadow = NO;
    ground.simdEulerAngles = (simd_float3){-M_PI_2,0,0};
    [parent addChildNode:ground];
    Light(parent,SCNLightTypeAmbient,560);
    _sun = Light(parent,SCNLightTypeDirectional,970);
    _sun.light.castsShadow = YES;
    _sun.light.shadowColor = [NSColor colorWithWhite:0 alpha:.54];
    _sun.light.shadowMapSize = CGSizeMake(1024,1024);
    _sun.light.orthographicScale = 3;
    _sun.light.zNear = .1;
    _sun.light.zFar = 15;
    _sun.light.shadowBias = .002;
    _sun.light.shadowRadius = 2;
    _sun.light.shadowSampleCount = 8;
    _sun.light.automaticallyAdjustsShadowProjection = NO;
    _root = SCNNode.node;
    [parent addChildNode:_root];
    _camera = SCNNode.node;
    _camera.camera = SCNCamera.camera;
    _camera.camera.zNear = .05;
    _camera.camera.zFar = 50;
    _camera.camera.projectionDirection = SCNCameraProjectionDirectionVertical;
    [parent addChildNode:_camera];
    [self observe:@"side"];
    return self;
}
+ (NSArray<NSString *> *)views {
    return @[@"front",@"three-quarter",@"side",@"rear",@"feet",@"overhead"];
}
- (void)observe:(NSString *)view {
    simd_float3 origin = _root.simdPosition;
    // The light follows the subject to preserve shadow resolution on the long course.
    _sun.simdPosition = origin + (simd_float3){3,6,2};
    [_sun simdLookAt:origin];
    BOOL close = [view isEqual:@"feet"], top = [view isEqual:@"overhead"];
    float angle = [view isEqual:@"front"] ? 0 : [view isEqual:@"rear"] ? M_PI :
                  [view isEqual:@"three-quarter"] ? .68f : close ? 1.94f : M_PI_2;
    simd_float3 aim = origin + (simd_float3){0,close ? .64f : .91f,0};
    float distance = close ? 2.45f : 4;
    _camera.camera.fieldOfView = close ? 43 : 32;
    _camera.simdPosition = aim + (top ? (simd_float3){0,5,0} :
        (simd_float3){cosf(angle)*distance,close ? .24f : .32f,sinf(angle)*distance});
    [_camera simdLookAt:aim up:top ? (simd_float3){0,0,-1} : (simd_float3){0,1,0}
              localFront:(simd_float3){0,0,-1}];
}
- (void)showBiped:(LocomotionBipedPose)pose landing:(simd_float3)landing {
    if (!_target) {
        SCNNode *parent = _scene.rootNode;
        _target = ReviewMarker(parent,[SCNTorus torusWithRingRadius:.058 pipeRadius:.006],NSColor.systemOrangeColor);
        for (int i=0; i<2; ++i) {
            _shoe[i] = ReviewMarker(parent,[SCNSphere sphereWithRadius:.026],NSColor.systemGreenColor);
            for (int j=0; j<2; ++j)
                _links[i][j] = ReviewMarker(parent,[SCNCylinder cylinderWithRadius:.006 height:1],NSColor.cyanColor);
        }
    }
    _target.hidden = pose.soles[0].planted && pose.soles[1].planted;
    _target.simdPosition = landing;
    for (int i=0; i<2; ++i) {
        _shoe[i].simdPosition = pose.soles[i].position;
        _shoe[i].geometry.firstMaterial.diffuse.contents = pose.soles[i].planted ?
            NSColor.systemGreenColor : NSColor.systemYellowColor;
        simd_float3 joints[] = {pose.legs[i].hip,pose.legs[i].knee,pose.legs[i].foot};
        for (int j=0; j<2; ++j) {
            SCNNode *link = _links[i][j];
            simd_float3 axis = joints[j+1]-joints[j];
            link.simdPosition = (joints[j]+joints[j+1])*.5f;
            link.simdScale = (simd_float3){1,simd_length(axis),1};
            link.simdOrientation = simd_quaternion((simd_float3){0,1,0},simd_normalize(axis));
        }
    }
}
@end
