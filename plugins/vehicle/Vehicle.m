#import "Vehicle.h"

// MARK: - Chassis

SCNPhysicsBody *VehicleMakeChassis(VehicleChassisProfile profile) {
    SCNBox *box = [SCNBox boxWithWidth:profile.width height:profile.height length:profile.length
                         chamferRadius:profile.chamferRadius];
    SCNPhysicsShape *shape = [SCNPhysicsShape shapeWithGeometry:box options:nil];
    SCNVector3 offset = profile.shapeOffset;
    if (offset.x != 0 || offset.y != 0 || offset.z != 0) {
        SCNMatrix4 translation = SCNMatrix4MakeTranslation(offset.x, offset.y, offset.z);
        shape = [SCNPhysicsShape shapeWithShapes:@[shape]
                                     transforms:@[[NSValue valueWithSCNMatrix4:translation]]];
    }
    SCNPhysicsBody *body = [SCNPhysicsBody bodyWithType:SCNPhysicsBodyTypeDynamic shape:shape];
    body.mass = profile.mass;
    body.centerOfMassOffset = profile.centerOfMassOffset;
    body.categoryBitMask = profile.categoryBitMask;
    body.collisionBitMask = profile.collisionBitMask;
    body.friction = profile.friction;
    body.restitution = profile.restitution;
    body.damping = profile.damping;
    body.angularDamping = profile.angularDamping;
    return body;
}

// MARK: - Wheels

SCNPhysicsVehicleWheel *VehicleMakeWheel(SCNNode *node, SCNVector3 connection, CGFloat radius,
                                        VehicleSuspensionProfile suspension, const VehicleWheelAxes *axes) {
    SCNPhysicsVehicleWheel *wheel = [SCNPhysicsVehicleWheel wheelWithNode:node];
    wheel.connectionPosition = connection;
    if (axes) {
        wheel.axle = axes->axle;
        wheel.steeringAxis = axes->steeringAxis;
    }
    wheel.radius = radius;
    wheel.suspensionRestLength = suspension.restLength;
    wheel.maximumSuspensionTravel = suspension.travel;
    wheel.suspensionStiffness = suspension.stiffness;
    wheel.suspensionCompression = suspension.compression;
    wheel.suspensionDamping = suspension.damping;
    wheel.maximumSuspensionForce = suspension.force;
    wheel.frictionSlip = suspension.grip;
    return wheel;
}

// MARK: - Controls

void VehicleApplyWheelControls(SCNPhysicsVehicle *vehicle, NSInteger index,
                               CGFloat angle, CGFloat drive, CGFloat brake) {
    [vehicle setSteeringAngle:angle forWheelAtIndex:index];
    [vehicle applyEngineForce:drive forWheelAtIndex:index];
    [vehicle applyBrakingForce:brake forWheelAtIndex:index];
}
