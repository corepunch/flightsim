#import "../Vehicle.h"
#import <assert.h>

static void CheckScalar(CGFloat actual, CGFloat expected) {
    assert(fabs(actual - expected) < 1e-5);
}

static void CheckVector(SCNVector3 actual, SCNVector3 expected) {
    CheckScalar(actual.x, expected.x);
    CheckScalar(actual.y, expected.y);
    CheckScalar(actual.z, expected.z);
}

@interface WheelControlRecorder : NSObject
@property(nonatomic) NSUInteger calls;
@end

@implementation WheelControlRecorder
- (void)setSteeringAngle:(CGFloat)angle forWheelAtIndex:(NSInteger)index {
    assert(_calls == 0 && index == 2);
    ++_calls;
    CheckScalar(angle, -0.3);
}
- (void)applyEngineForce:(CGFloat)force forWheelAtIndex:(NSInteger)index {
    assert(_calls == 1 && index == 2);
    ++_calls;
    CheckScalar(force, -900);
}
- (void)applyBrakingForce:(CGFloat)force forWheelAtIndex:(NSInteger)index {
    assert(_calls == 2 && index == 2);
    ++_calls;
    CheckScalar(force, 12);
}
@end

static void CheckGround(void) {
    const simd_float2 wheels[] = {{-1,-3}, {1,-3}, {-1,1}, {1,1}};
    simd_float2 position = {7, 9};
    VehicleGround flat = VehicleFitGround(position, 0, wheels, (simd_float4){2,2,2,2}, 4, 1);
    assert(simd_equal(flat.pose.columns[3], (simd_float4){7,2,9,1}));
    assert(simd_equal(flat.travel, (simd_float4){0}));
    simd_float4 heights = {3,5,1,1};
    VehicleGround slope = VehicleFitGround(position, .3f, wheels, heights, 4, 1);
    CheckScalar(slope.pose.columns[3].y, 1.75);
    assert(slope.pose.columns[0].y > 0 && slope.pose.columns[2].y < 0);
    for (int i = 0; i < 4; i++) {
        simd_float4 contact = {wheels[i].x, slope.travel[i], wheels[i].y, 1};
        CheckScalar(simd_mul(slope.pose, contact).y, heights[i]);
    }
}

int main(void) {
    CheckGround();
    @autoreleasepool {
        VehicleChassisProfile profile = {
            .width = 2, .height = 0.6, .length = 4, .chamferRadius = 0.1,
            .shapeOffset = SCNVector3Make(0, 0.5, 0.2),
            .centerOfMassOffset = SCNVector3Make(0, -0.14, 0),
            .mass = 1900, .friction = 0.3, .restitution = 0.2,
            .damping = 0.02, .angularDamping = 0.7,
            .categoryBitMask = 1, .collisionBitMask = 3,
        };
        SCNPhysicsBody *body = VehicleMakeChassis(profile);
        assert(body.type == SCNPhysicsBodyTypeDynamic);
        assert(body.categoryBitMask == 1 && body.collisionBitMask == 3);
        CheckScalar(body.mass, 1900);
        CheckScalar(body.friction, 0.3);
        CheckScalar(body.restitution, 0.2);
        CheckScalar(body.damping, 0.02);
        CheckScalar(body.angularDamping, 0.7);
        CheckVector(body.centerOfMassOffset, profile.centerOfMassOffset);
        assert(body.physicsShape.transforms.count == 1);
        SCNMatrix4 transform = body.physicsShape.transforms[0].SCNMatrix4Value;
        CheckVector(SCNVector3Make(transform.m41, transform.m42, transform.m43), profile.shapeOffset);
        profile.shapeOffset = SCNVector3Zero;
        assert(VehicleMakeChassis(profile).physicsShape.transforms.count == 0);

        SCNNode *node = [SCNNode node];
        SCNVector3 connection = SCNVector3Make(1, 0.4, -2);
        VehicleSuspensionProfile suspension = {
            .restLength = 0.28, .travel = 20, .stiffness = 32, .compression = 2.8,
            .damping = 3.8, .force = 40000, .grip = 3.2,
        };
        VehicleWheelAxes axes = {
            .axle = SCNVector3Make(-1, 0, 0), .steeringAxis = SCNVector3Make(0, -1, 0),
        };
        SCNPhysicsVehicleWheel *wheel = VehicleMakeWheel(node, connection, 0.4, suspension, &axes);
        CheckVector(wheel.connectionPosition, connection);
        CheckVector(wheel.axle, axes.axle);
        CheckVector(wheel.steeringAxis, axes.steeringAxis);
        CheckScalar(wheel.radius, 0.4);
        CheckScalar(wheel.suspensionRestLength, 0.28);
        CheckScalar(wheel.maximumSuspensionTravel, 20);
        CheckScalar(wheel.suspensionStiffness, 32);
        CheckScalar(wheel.suspensionCompression, 2.8);
        CheckScalar(wheel.suspensionDamping, 3.8);
        CheckScalar(wheel.maximumSuspensionForce, 40000);
        CheckScalar(wheel.frictionSlip, 3.2);
        SCNPhysicsVehicleWheel *defaults = [SCNPhysicsVehicleWheel wheelWithNode:node];
        SCNPhysicsVehicleWheel *defaultAxes = VehicleMakeWheel(node, connection, 0.4, suspension, NULL);
        CheckVector(defaultAxes.axle, defaults.axle);
        CheckVector(defaultAxes.steeringAxis, defaults.steeringAxis);

        WheelControlRecorder *recorder = [WheelControlRecorder new];
        VehicleApplyWheelControls((SCNPhysicsVehicle *)(id)recorder, 2, -0.3, -900, 12);
        assert(recorder.calls == 3);
    }
    return 0;
}
