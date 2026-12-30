#pragma once

#import <SceneKit/SceneKit.h>
#import <simd/simd.h>

// MARK: - Deformation

typedef struct { int middle, left, right; } VehicleDamageImpact;

typedef struct {
    VehicleDamageImpact front, rear;
    int frontLeftDoor, frontRightDoor, rearLeftDoor, rearRightDoor, roof;
    float halfWidth, halfLength, lift, hinge, pillar, crown;
} VehicleDentProfile;

@interface VehicleDent : NSObject
- (instancetype)initWithProfile:(VehicleDentProfile)profile;
- (simd_float3)point:(simd_float3)point;
// Deform the actual intact geometry. Its authored vertex and normal buffers
// are the source of truth; no duplicate boxed vertex archive is needed.
- (SCNGeometry *)bend:(SCNGeometry *)source;
@end

// MARK: - Marks

SCNGeometrySource *VehicleDamageGlassCoordinates(const SCNVector3 *positions, const SCNVector3 *normals, NSUInteger count);
CGContextRef VehicleDamageCanvas(size_t width, size_t height) CF_RETURNS_RETAINED;
void VehicleDamageStamp(CGImageRef image, CGContextRef canvas, CGRect rect, CGFloat opacity, CGRect clip, BOOL reverse);

@interface VehicleImpactStamps : NSObject
- (instancetype)initWithMask:(CGImageRef)mask;
@property(nonatomic, readonly) CGImageRef scrape, crack;
@end

// MARK: - Debris

@interface VehiclePanelDebris : NSObject
// Velocity and spin axis are given in the chassis frame.
- (void)launchNode:(SCNNode *)node chassis:(SCNNode *)chassis parent:(SCNNode *)parent
          velocity:(simd_float3)velocity spinAxis:(simd_float3)axis spinAngle:(double)angle;
- (void)launchPayload:(id)payload pivot:(simd_float3)pivot chassis:(simd_float4x4)chassis
             velocity:(simd_float3)velocity spinAxis:(simd_float3)axis spinAngle:(double)angle;
- (void)enumeratePayloads:(void (^)(id payload, simd_float4x4 transform, float opacity))block;
- (void)update:(float)dt;
@end
