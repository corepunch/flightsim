#import "Harbor.h"
#import "../../../sources/render/ReviewModels.h"
#if TARGET_OS_OSX
#import <AppKit/AppKit.h>
#define HarborPaint NSColor
#else
#import <UIKit/UIKit.h>
#define HarborPaint UIColor
#endif

static SCNNode *HarborMarker(SCNGeometry *geometry, unsigned rgb) {
    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = SCNLightingModelConstant;
    material.diffuse.contents = [HarborPaint colorWithRed:(rgb >> 16) / 255.0 green:((rgb >> 8) & 255) / 255.0
                                                   blue:(rgb & 255) / 255.0 alpha:1];
    material.specular.contents = HarborPaint.blackColor;
    geometry.firstMaterial = material;
    return [SCNNode nodeWithGeometry:geometry];
}

@implementation HGuidance {
    SCNNode *_camera, *_objective, *_zone;
    float _time;
}

- (instancetype)initWithCamera:(SCNNode *)camera parent:(SCNNode *)parent {
    if (!(self = [super init])) return nil;
    _camera = camera;
    SCNCamera *lens = [SCNCamera camera];
    lens.zNear = .1;
    lens.zFar = 900;
    lens.wantsHDR = NO;
    lens.wantsExposureAdaptation = NO;
    lens.bloomIntensity = 0;
    lens.projectionDirection = SCNCameraProjectionDirectionVertical;
    lens.fieldOfView = 57;
    camera.camera = lens;

    if (HReviewSkip(HReviewActors)) {
        _objective=[SCNNode node];_zone=[SCNNode node];
        [parent addChildNode:_objective];[parent addChildNode:_zone];
        return self;
    }
    _objective = HarborMarker([SCNPyramid pyramidWithWidth:.34 height:.37 length:.34], 0xFFE082);
    [parent addChildNode:_objective];
    SCNTorus *ring = [SCNTorus torusWithRingRadius:2.15 pipeRadius:.055];
    ring.ringSegmentCount = 32;
    ring.pipeSegmentCount = 5;
    _zone = HarborMarker(ring, 0x5DFAE3);
    [parent addChildNode:_zone];
    return self;
}

- (void)aimFrom:(simd_float3)eye target:(simd_float3)target floor:(float)floor fieldOfView:(float)fov {
    // Direct pose keeps photo objectives aligned with the camera's view cone.
    _camera.camera.fieldOfView = fov;
    eye.y = fmaxf(floor + .27f, eye.y);
    _camera.simdPosition = eye;
    [_camera simdLookAt:target up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
}

- (void)updateMarkers:(float)dt actor:(simd_float3)actor hasActor:(BOOL)hasActor
                 zone:(simd_float3)zone hasZone:(BOOL)hasZone {
    _time += dt;
    _objective.hidden = !hasActor;
    _zone.hidden = !hasZone;
    if (hasActor) {
        actor.y += 2.48f + .13f * sinf(_time * 4);
        _objective.simdPosition = actor;
        _objective.simdOrientation = simd_mul(simd_quaternion(_time * 1.65f, (simd_float3){0,1,0}),
                                              simd_quaternion((float)M_PI, (simd_float3){1,0,0}));
    }
    if (hasZone) {
        zone.y += .075f;
        _zone.simdPosition = zone;
    }
}
@end
