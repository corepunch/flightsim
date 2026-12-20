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
