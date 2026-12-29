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
// Read the original float3 positions and normals from the mesh's vertex streams.
- (SCNGeometry *)bend:(SCNGeometry *)source;
@end

// MARK: - Marks

// The three channels share one interleaved float buffer. Stride is measured in floats.
void VehicleDamageWriteGlassUVs(const float *positions, const float *normals, float *uv,
                                NSUInteger count, NSUInteger stride);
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
- (void)update:(float)dt;
@end
