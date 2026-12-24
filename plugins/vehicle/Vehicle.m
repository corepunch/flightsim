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

// MARK: - Ground fitting

VehicleGround VehicleFitGround(simd_float2 position, float yaw, const simd_float2 wheels[4],
                               simd_float4 heights, float wheelbase, float rearOffset) {
    float front = (heights[0] + heights[1]) / 2;
    float rear = (heights[2] + heights[3]) / 2;
    float track = wheels[1].x - wheels[0].x;
    float rise = (heights[1] - heights[0] + heights[3] - heights[2]) / 2;
    float pitch = atan2f(front - rear, wheelbase);
    float roll = atan2f(rise * cosf(pitch), track);
    simd_quatf heading = simd_quaternion(-yaw, (simd_float3){0,1,0});
    simd_quatf slope = simd_mul(simd_quaternion(pitch, (simd_float3){1,0,0}),
                                simd_quaternion(roll, (simd_float3){0,0,1}));
    simd_float4x4 frame = simd_matrix4x4(simd_mul(heading, slope));
    float height = rear + (front - rear) * rearOffset / wheelbase;
    frame.columns[3] = (simd_float4){position.x, height, position.y, 1};
    simd_float4 residual;
    for (int i = 0; i < 4; i++) {
        simd_float2 wheel = wheels[i];
        simd_float4 ground = simd_mul(frame, (simd_float4){wheel.x,0,wheel.y,1});
        residual[i] = (heights[i] - ground.y) / frame.columns[1].y;
    }
    return (VehicleGround){frame, residual};
}
