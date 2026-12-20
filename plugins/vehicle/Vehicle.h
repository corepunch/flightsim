#import <SceneKit/SceneKit.h>

// MARK: - Chassis

typedef struct {
    CGFloat width, height, length, chamferRadius;
    SCNVector3 shapeOffset, centerOfMassOffset;
    CGFloat mass, friction, restitution, damping, angularDamping;
    NSUInteger categoryBitMask, collisionBitMask;
} VehicleChassisProfile;

SCNPhysicsBody *VehicleMakeChassis(VehicleChassisProfile profile);

// MARK: - Wheels

typedef struct {
    CGFloat restLength, travel, stiffness, compression, damping, force, grip;
} VehicleSuspensionProfile;

typedef struct {
    SCNVector3 axle, steeringAxis;
} VehicleWheelAxes;

// Supply axes to override SceneKit's defaults.
SCNPhysicsVehicleWheel *VehicleMakeWheel(SCNNode *node, SCNVector3 connection, CGFloat radius,
                                        VehicleSuspensionProfile suspension, const VehicleWheelAxes *axes);

// MARK: - Controls

// Angle and forces use SceneKit's sign convention for the configured wheel axes.
void VehicleApplyWheelControls(SCNPhysicsVehicle *vehicle, NSInteger index,
                               CGFloat angle, CGFloat drive, CGFloat brake);

// MARK: - Ground fitting

typedef struct { simd_float4x4 pose; simd_float4 travel; } VehicleGround;

// Wheel centers in local XZ and world heights, ordered front left/right then rear left/right.
// The chassis faces -Z at zero yaw. Travel is measured along its fitted local Y axis.
VehicleGround VehicleFitGround(simd_float2 position, float yaw, const simd_float2 wheels[4],
                               simd_float4 heights, float wheelbase, float rearOffset);
