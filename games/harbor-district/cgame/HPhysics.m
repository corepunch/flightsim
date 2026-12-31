#import "Harbor.h"
#import "../../../plugins/vehicle/Vehicle.h"
#import <Metal/Metal.h>
#import <os/lock.h>

enum { HLayerRoad = 1, HLayerBarrier = 2, HLayerVehicle = 4 };
static const float HCurbMass = 1450;

@implementation HPhysicsDriver
@end
@implementation HPhysicsStrike
@end
@implementation HPhysicsStreet
- (NSNumber *)referenceFor:(HCar *)car {
    return car.travelHeight ?: ([car.identifier isEqualToString:self.driving] ? self.level : nil);
}
@end

@interface HPhysicsStreet (Reference)
- (NSNumber *)referenceFor:(HCar *)car;
@end

@interface HCarRide ()
- (void)setWheel:(simd_float4x4)wheel atIndex:(NSInteger)index;
@end

@implementation HCarRide {
    simd_float4x4 _wheels[4];
}
- (simd_float4x4)wheel:(NSInteger)index { return _wheels[index]; }
- (void)setWheel:(simd_float4x4)wheel atIndex:(NSInteger)index { _wheels[index] = wheel; }
@end

typedef struct { simd_float2 point, normal; } HContactHit;

@interface HChassis : NSObject
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly) SCNPhysicsBody *body;
@property(nonatomic, readonly) BOOL hasDriver, moving;
@property(nonatomic, readonly) NSUInteger contacts,priorContacts;
@property(nonatomic,readonly) float normalLoss;
@property(nonatomic) BOOL colliding;
@property(nonatomic) NSInteger index;
@property(nonatomic) HCarControls controls;
@property(nonatomic) simd_float2 position;
@property(nonatomic) float yaw, speed, settling;
- (instancetype)initWithCar:(HCar *)car scene:(SCNScene *)scene driver:(HPhysicsDriver *)driver replacing:(HChassis *)previous;
- (void)removeFrom:(SCNScene *)scene;
- (void)place:(HCar *)car;
- (void)stop;
- (void)apply:(float)step;
- (void)read;
- (void)update:(HCar *)car;
- (void)beginContacts;
- (void)record:(SCNPhysicsContact *)contact layer:(NSUInteger)layer;
- (void)damage:(HCar *)car fromPosition:(simd_float2)position yaw:(float)yaw;
- (HCarRide *)ride;
@end

static SCNVector3 HSceneVector(simd_float3 v) { return SCNVector3Make(v.x, v.y, v.z); }

@implementation HChassis {
    SCNPhysicsVehicle *_vehicle;
    NSArray<SCNNode *> *_hubs;
    HCarModel *_model;
    simd_float3 _massOffset;
    float _height, _verticalSpeed, _roofImpact;
    simd_float2 _before, _velocity;
    NSMutableData *_hits;
}

- (instancetype)initWithCar:(HCar *)car scene:(SCNScene *)scene driver:(HPhysicsDriver *)driver replacing:(HChassis *)previous {
    if (!(self = [super init])) return nil;
    _index = NSNotFound;
    _hits = [NSMutableData data];
    _controls = HControls(0, 0, 0);
    _hasDriver = driver != nil;
    _model = car.model;
    _height = _model.radius;

    // Contact forces act at bumper height while the mass pitches on the suspension.
    simd_float3 center = {0, 0.61f + _model.lift, 0};
    float mass = HCurbMass + (driver ? 120 : 0);
    simd_float3 driverCenter = driver ? driver.seat + (simd_float3){0, 0.14f, 0} : (simd_float3){0};
    simd_float3 load = driver ? (driverCenter - center) * (120 / mass) : (simd_float3){0};
    _massOffset = center + load - (simd_float3){0, _height, 0};
    VehicleChassisProfile chassis = {
        .width = 2 * _model.halfSize.x,
        .height = 0.42,
        .length = 2 * _model.halfSize.y,
        .chamferRadius = 0.1,
        .mass = mass,
        .centerOfMassOffset = HSceneVector(_massOffset),
        .damping = 0.02,
        .angularDamping = 0.6,
        .friction = 0.1,
        .restitution = 0.25,
        .categoryBitMask = HLayerVehicle,
        .collisionBitMask = HLayerRoad,
    };
    _body = VehicleMakeChassis(chassis);
    _body.allowsResting = NO;
    _node = [SCNNode node];
    _node.name = car.identifier;
    _node.physicsBody = _body;
    [scene.rootNode addChildNode:_node];

    NSMutableArray *hubs = [NSMutableArray arrayWithCapacity:4];
    NSMutableArray<SCNPhysicsVehicleWheel *> *wheels = [NSMutableArray arrayWithCapacity:4];
    const float stiffness = 32;
    // SceneKit normalizes spring and damper rates by chassis mass.
    float rateScale = HCurbMass / mass, sag = 9.81f / (4 * stiffness);
    VehicleSuspensionProfile suspension = {
        .restLength = 0.28,
        .travel = 18,
        .stiffness = stiffness * rateScale,
        .compression = 2.8f * rateScale,
        .damping = 3.8f * rateScale,
        .force = 24000,
        .grip = 3.2,
    };
    for (int i = 0; i < 4; ++i) {
        SCNNode *hub = [SCNNode node];
        hub.simdPosition = [_model center:i] - (simd_float3){0, _height, 0};
        [_node addChildNode:hub];
        [hubs addObject:hub];
        SCNVector3 connection = HSceneVector(hub.simdPosition - _massOffset + (simd_float3){0, 0.28f - sag, 0});
        [wheels addObject:VehicleMakeWheel(hub, connection, _model.radius, suspension, NULL)];
    }
    _hubs = hubs.copy;
    _vehicle = [SCNPhysicsVehicle vehicleWithChassisBody:_body wheels:wheels];
    [scene.physicsWorld addBehavior:_vehicle];
    if (previous) {
        // Preserve the compressed pose when the driver loads or unloads the springs.
        _position = car.position;
        _yaw = car.yaw;
        _speed = car.speed;
        _node.simdTransform = previous.node.presentationNode.simdWorldTransform;
        _node.simdPosition += simd_act(_node.simdOrientation, _massOffset);
        [_body resetTransform];
        _velocity = previous->_velocity;
        _body.velocity = previous.body.velocity;
        _body.angularVelocity = previous.body.angularVelocity;
        [previous removeFrom:scene];
    } else {
        [self place:car];
    }
    if (driver.sittingDown) {
        simd_float3 arm = simd_act(_node.simdOrientation, driverCenter - (simd_float3){0, _height, 0} - _massOffset);
        [_body applyForce:SCNVector3Make(0, -120 * 1.35f, 0) atPosition:HSceneVector(arm) impulse:YES];
    }
    return self;
}

- (void)removeFrom:(SCNScene *)scene {
    [scene.physicsWorld removeBehavior:_vehicle];
    [_node removeFromParentNode];
}
- (void)place:(HCar *)car {
    _position = car.position;
    _yaw = car.yaw;
    _speed = car.speed;
    _node.simdEulerAngles = (simd_float3){0, -_yaw, 0};
    _node.simdPosition = (simd_float3){_position.x, _height, _position.y} + simd_act(_node.simdOrientation, _massOffset);
    [_body resetTransform];
    _verticalSpeed = 0;
    _velocity = HForward(_yaw) * _speed;
    _body.velocity = SCNVector3Make(_velocity.x, 0, _velocity.y);
    _body.angularVelocity = SCNVector4Zero;
}
- (void)stop {
    _speed = 0;
    _velocity = (simd_float2){0};
    _body.velocity = SCNVector3Make(0, _body.velocity.y, 0);
    _body.angularVelocity = SCNVector4Zero;
}
- (void)apply:(float)step {
    for (int i = 0; i < 4; ++i) {
        BOOL front = [_model center:i].z < 0;
        VehicleApplyWheelControls(_vehicle, i, front ? -_controls.steering : 0,
                                  -HCurbMass * _controls.drive / 4,
                                  HCurbMass * _controls.brake * step * (front ? 0.3f : 0.2f));
    }
}
- (void)read {
    simd_float4x4 pose = _node.presentationNode.simdWorldTransform;
    _position = (simd_float2){pose.columns[3].x, pose.columns[3].z};
    simd_float4 nose = -pose.columns[2];
    _yaw = atan2f(nose.x, -nose.z);
    SCNVector3 velocity = _body.velocity;
    // Inverted landings load the roof.
    if (pose.columns[1].y < -0.5f && _verticalSpeed < 0) {
        _roofImpact = fmaxf(_roofImpact, (float)velocity.y - _verticalSpeed);
    }
    _verticalSpeed = velocity.y;
    _velocity = (simd_float2){velocity.x, velocity.z};
    _speed = simd_dot(_velocity, HForward(_yaw));
    if (_colliding) _moving = simd_length(_velocity) > 0.05f || fabs(_body.angularVelocity.w) > 0.05;
}
- (void)update:(HCar *)car {
    // Ignore velocity changes as the brakes settle at rest.
    if (_controls.drive == 0 && fabsf(_speed) < 0.015f && !(_colliding && _moving)) {
        if (car.speed == 0) {
            _position = car.position;
            _yaw = car.yaw;
        }
        _speed = 0;
    }
    if (isfinite(_controls.clearance) && simd_distance(_position, car.position) >= _controls.clearance) {
        car.position += HForward(car.yaw) * _controls.clearance;
        car.speed = 0;
        return;
    }
    car.position = _position;
    car.speed = _speed;
    car.yaw = _yaw;
}
- (void)setColliding:(BOOL)colliding {
    if (_colliding == colliding) return;
    _colliding = colliding;
    _body.contactTestBitMask = colliding ? HLayerRoad | HLayerBarrier | HLayerVehicle : 0;
    _body.collisionBitMask = HLayerRoad | _body.contactTestBitMask;
}
- (void)beginContacts {
    _priorContacts=_contacts;_normalLoss=0;
    _contacts = 0;
    _roofImpact = 0;
    _hits.length = 0;
    if (_colliding) _before = _velocity;
}
- (void)record:(SCNPhysicsContact *)contact layer:(NSUInteger)layer {
    _contacts |= layer;
    if (!_colliding || !(layer & (HLayerBarrier | HLayerVehicle))) return;
    SCNVector3 p = contact.contactPoint, n = contact.contactNormal;
    HContactHit hit = {{p.x, p.z}, {n.x, n.z}};
    [_hits appendBytes:&hit length:sizeof(hit)];
}
- (void)damage:(HCar *)car fromPosition:(simd_float2)position yaw:(float)yaw {
    if (_contacts & HLayerRoad) car.damage = HDamageStrikeRoof(car.damage, _roofImpact);
    NSUInteger count = _hits.length / sizeof(HContactHit);
    if (!count) return;
    // Count each contact manifold once, including lateral impulses against parked cars.
    const HContactHit *hits = _hits.bytes;
    simd_float2 change = _velocity - _before, normal = hits[0].normal;
    float speed = fabsf(simd_dot(change, normal));
    for (NSUInteger i = 1; i < count; ++i) {
        float candidate = fabsf(simd_dot(change, hits[i].normal));
        if (candidate > speed) {
            speed = candidate;
            normal = hits[i].normal;
        }
    }
    simd_float2 center = {0};
    NSUInteger faceCount = 0;
    for (NSUInteger i = 0; i < count; ++i) {
        if (simd_dot(hits[i].normal, normal) > 0.95f) {
            center += hits[i].point;
            ++faceCount;
        }
    }
    if (!faceCount) return;
    _normalLoss=speed;
    simd_float2 nose = HForward(yaw), right = {-nose.y, nose.x};
    simd_float2 delta = center / (float)faceCount - position;
    car.damage = HDamageStrike(car.damage, (simd_float2){simd_dot(delta, right), -simd_dot(delta, nose)},
                               (simd_float2){simd_dot(normal, right), -simd_dot(normal, nose)}, speed, _model);
}
- (HCarRide *)ride {
    simd_float4x4 root = simd_matrix4x4(simd_quaternion(-_yaw, (simd_float3){0, 1, 0}));
    root.columns[3] = (simd_float4){_position.x, 0, _position.y, 1};
    simd_float4x4 inverse = simd_inverse(root);
    simd_float4x4 local = simd_mul(inverse, _node.presentationNode.simdWorldTransform);
    local.columns[3] -= local.columns[1] * _height;
    HCarRide *ride = [HCarRide new];
    ride.body = local;
    for (int i = 0; i < 4; ++i) {
        [ride setWheel:simd_mul(inverse, _hubs[i].presentationNode.simdWorldTransform) atIndex:i];
    }
    return ride;
}
@end

@interface HCarPhysics () <SCNSceneRendererDelegate, SCNPhysicsContactDelegate>
@end

// One compact controller snapshot per traffic participant. Selection uses
// the same positions throughout the tick, before any remote car can move.
typedef struct {
    HCarControls input;
    bool controlled, physical, colliding, candidate;
} HPhysicsStep;
typedef struct { NSUInteger index; float distance; unsigned priority; } HPhysicsCandidate;
enum { HMaximumChassis=32 };

static const float HMaxApproachSpeed=30.f;
static float ActivationDistance(float speed,float halfLength,BOOL resident) {
    // At traffic speed, allow about a second of approach before entering
    // the inner 42 m. The outer 16 m absorb small reversals at the boundary.
    return HCarLocalMetres+fminf(HMaxApproachSpeed,fabsf(speed))*1.05f+halfLength+(resident?16.f:0);
}
static float ActivationRange(HCar *car,BOOL resident) {
    return ActivationDistance(car.speed,car.model.halfSize.y,resident);
}

static float RouteCurvature(HCar *car, HCarControls controls) {
    return tanf(controls.steering) / fmaxf(.5f, car.model.wheelbase);
}

// SCNRenderer setup stores SpriteKit's process-wide Metal device without a lock,
// so two first renderers can crash. One lock covers every preparation, including
// those of different worlds, and each one builds its world only once.
static os_unfair_lock HSolverPreparationLock = OS_UNFAIR_LOCK_INIT;

// The worker owns an empty world until the first suspension tick. It never
// touches a car, a live scene, the simulation clock or the renderer delegates.
@interface HSolverPreparation : NSObject
@property(nonatomic,readonly) SCNScene *scene;
@property(nonatomic,readonly) SCNRenderer *renderer;
- (void)prepare;
@end

@implementation HSolverPreparation
- (void)prepare {
    os_unfair_lock_lock(&HSolverPreparationLock);
    if (!_scene) [self build];
    os_unfair_lock_unlock(&HSolverPreparationLock);
}
- (void)build {
    _scene = [SCNScene scene];
    _renderer = [SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];
    SCNNode *road = [SCNNode nodeWithGeometry:[SCNFloor floor]];
    road.physicsBody = [SCNPhysicsBody staticBody];
    road.physicsBody.categoryBitMask = HLayerRoad;
    [_scene.rootNode addChildNode:road];
    _scene.physicsWorld.timeStep = 1.0 / 60;
    _renderer.scene = _scene;
    [SCNTransaction flush];
}
@end

@implementation HCarPhysics {
    HSolverPreparation *_preparation;
    SCNScene *_scene;
    SCNRenderer *_renderer;
    NSMutableDictionary<NSString *, HChassis *> *_chassis;
    NSMutableDictionary<NSValue *, SCNNode *> *_barriers;
    NSMutableData *_steps;
    double _time;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _chassis = [NSMutableDictionary dictionary];
    _barriers = [NSMutableDictionary dictionary];
    _steps = [NSMutableData data];
    return self;
}

- (void)prepareForEntry {
    if (_scene || _preparation) return;
    HSolverPreparation *task = _preparation = [HSolverPreparation new];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        @autoreleasepool { [task prepare]; }
    });
}

- (void)startSolver {
    // Restored drivers, traffic, or an early request can need a body before the
    // worker has finished. Build here if it has not started. Otherwise wait only
    // for the rest of that build, which is shorter than building a second world.
    if (!_preparation) _preparation = [HSolverPreparation new];
    [_preparation prepare];
    _scene = _preparation.scene;
    _renderer = _preparation.renderer;
    _preparation = nil;
    _time = 1;
    _scene.physicsWorld.contactDelegate = self;
    _renderer.delegate = self;
    _renderer.playing = YES;
    [SCNTransaction flush];
    [_renderer updateAtTime:_time];
}
- (HCarRide *)rideFor:(NSString *)identifier { return [_chassis[identifier] ride]; }

- (void)renderer:(id<SCNSceneRenderer>)renderer updateAtTime:(NSTimeInterval)time {
    for (HChassis *chassis in _chassis.objectEnumerator) [chassis apply:(float)_scene.physicsWorld.timeStep];
}
- (void)renderer:(id<SCNSceneRenderer>)renderer didSimulatePhysicsAtTime:(NSTimeInterval)time {
    for (HChassis *chassis in _chassis.objectEnumerator) [chassis read];
}
- (void)physicsWorld:(SCNPhysicsWorld *)world didBeginContact:(SCNPhysicsContact *)contact {
    [self record:contact];
}
- (void)physicsWorld:(SCNPhysicsWorld *)world didUpdateContact:(SCNPhysicsContact *)contact {
    [self record:contact];
}
- (void)record:(SCNPhysicsContact *)contact {
    SCNNode *a = contact.nodeA, *b = contact.nodeB;
    if (a.name) [_chassis[a.name] record:contact layer:b.physicsBody.categoryBitMask];
    if (b.name) [_chassis[b.name] record:contact layer:a.physicsBody.categoryBitMask];
}

- (void)selectBodies:(NSArray<HCar *> *)cars steps:(HPhysicsStep *)steps street:(HPhysicsStreet *)street {
    // The suspension solver has a flat floor. Only enable barrier/vehicle
    // contact for the driver, nearby service work, impacts and their neighbors.
    HPhysicsCandidate best[HMaximumChassis];
    NSUInteger count=0,limit=MIN(street.maxChassis ?: 12,(NSUInteger)HMaximumChassis);
    const HCarObstacle *fleet=street.obstacles;
    simd_float2 player=street.playerPosition;
    NSString *driving=street.driving, *suspension=street.suspensionVehicle, *service=street.serviceVehicle;
    NSUInteger total=cars.count;
    for(NSUInteger i=0;i<total;i++) {
        HCar *car=fleet ? fleet[i].car : cars[i];
        NSString *identifier=car.identifier;
        BOOL driver=driving && [identifier isEqual:driving];
        BOOL required=driver || (suspension && [identifier isEqual:suspension]);
        // A far car can still be marked by a nearby contact below. Only skip
        // its own activation test, never a required chassis or contact partner.
        if (fleet && !required) {
            float reach=ActivationDistance(HMaxApproachSpeed,fleet[i].halfSize.y,YES);
            if (simd_distance(fleet[i].position,player)>reach) continue;
        }
        HChassis *body=_chassis[identifier];
        BOOL source=driver || (service && [identifier isEqual:service]) || body.settling>0;
        if(!source && !steps[i].controlled)continue;
        simd_float2 position=fleet ? fleet[i].position : car.position;
        BOOL inRange=driver || simd_distance(position,player)<=ActivationRange(car,body!=nil);
        steps[i].candidate=steps[i].controlled && (required || inRange);
        if(!source || !inRange)continue;
        simd_float2 halfSize=car.model.halfSize;
        steps[i].colliding=YES;
        BOOL moving=fabsf(car.speed)>.05f || body.moving;
        for(NSUInteger j=0;j<total;j++){
            if(i==j)continue;
            if(fleet && !HFootprintsInReach(fleet[j].position-position,halfSize,fleet[j].halfSize,1.5f))continue;
            HCar *other=fleet ? fleet[j].car : cars[j];
            if((!moving && fabsf(other.speed)<=.05f) || ![car overlaps:other margin:1.5f])continue;
            float level=[street.city surface:position from:[street referenceFor:car]];
            float otherLevel=[street.city surface:other.position from:[street referenceFor:other]];
            if(fabsf(level-otherLevel)<2)steps[j].colliding=YES;
        }
    }
    for(NSUInteger i=0;i<total;i++) {
        if(!steps[i].candidate && !steps[i].colliding)continue;
        HCar *car=fleet ? fleet[i].car : cars[i];
        NSString *identifier=car.identifier;
        BOOL required=(driving && [identifier isEqual:driving]) || (suspension && [identifier isEqual:suspension]);
        float distance=simd_distance(fleet ? fleet[i].position : car.position,player);
        unsigned priority=required?0:steps[i].colliding?1:2;
        // A small preference for residents limits swaps at the count cap.
        if(_chassis[identifier])distance-=3;
        NSUInteger at=count;
        while(at && (best[at-1].priority>priority ||
                     (best[at-1].priority==priority && best[at-1].distance>distance)))at--;
        if(at>=limit)continue;
        if(count<limit)count++;
        for(NSUInteger k=count-1;k>at;k--)best[k]=best[k-1];
        best[at]=(HPhysicsCandidate){i,distance,priority};
    }
    for(NSUInteger k=0;k<count;k++)steps[best[k].index].physical=true;
}

- (void)advanceLogicalCar:(HCar *)car controls:(HCarControls)controls dt:(float)dt street:(HPhysicsStreet *)street {
    // Remote traffic still consumes the same controller output and advances
    // its route state, but it does not allocate a SceneKit body or four wheels.
    float oldSpeed = car.speed;
    if (oldSpeed == 0 && controls.drive <= 0) return;
    float speed = fmaxf(0, oldSpeed + (controls.drive - controls.brake) * dt);
    float travel = (oldSpeed + speed) * .5f * dt;
    if (isfinite(controls.clearance) && travel >= controls.clearance) {
        travel=fmaxf(0,controls.clearance); speed=0;
    }
    float turn = travel * RouteCurvature(car, controls);
    simd_float2 next = car.position + HForward(car.yaw + turn * .5f) * travel;
    if (street.city && ![street.city contains:next margin:0]) {
        car.speed = 0;
        return;
    }
    car.position = next;
    car.yaw += turn;
    car.speed = speed;
}
- (BOOL)updateBarriers:(NSSet<NSValue *> *)solids {
    BOOL changed = NO;
    for (NSValue *key in _barriers.allKeys) {
        if ([solids containsObject:key]) continue;
        [_barriers[key] removeFromParentNode];
        [_barriers removeObjectForKey:key];
        changed = YES;
    }
    for (NSValue *key in solids) {
        if (_barriers[key]) continue;
        HBarrier solid = HBarrierUnbox(key);
        SCNBox *box = [SCNBox boxWithWidth:2 * solid.half.x height:2 length:2 * solid.half.y chamferRadius:0];
        SCNNode *node = [SCNNode nodeWithGeometry:box];
        node.simdPosition = (simd_float3){solid.center.x, 1, solid.center.y};
        node.simdEulerAngles = (simd_float3){0, solid.yaw, 0};
        SCNPhysicsBody *body = [SCNPhysicsBody staticBody];
        body.categoryBitMask = HLayerBarrier;
        body.collisionBitMask = HLayerVehicle;
        body.friction = 0.1;
        body.restitution = 0.45;
        node.physicsBody = body;
        [_scene.rootNode addChildNode:node];
        _barriers[key] = node;
        changed = YES;
    }
    return changed;
}

- (void)step:(NSArray<HCar *> *)cars dt:(float)dt driver:(HPhysicsDriver *)driver
      street:(HPhysicsStreet *)street gates:(NSArray<HGarageGate *> *)gates
    controls:(BOOL (^)(HCar *, HCarControls *))controls {
    _strike = nil;
    if (dt <= 0) return;
    _steps.length=cars.count*sizeof(HPhysicsStep);
    HPhysicsStep *steps=_steps.mutableBytes;
    for(NSUInteger i=0;i<cars.count;i++){
        steps[i]=(HPhysicsStep){0};
        steps[i].controlled=controls(cars[i],&steps[i].input);
        steps[i].physical=!street && steps[i].controlled;
    }
    if(street)[self selectBodies:cars steps:steps street:street];
    // Retire outgoing bodies before allocating replacements. Even on a
    // teleport the solver never needs both sets of wheels simultaneously.
    BOOL changed=NO,hasBodies=NO;
    for(NSUInteger i=0;i<cars.count;i++) {
        HCar *car=cars[i];
        if(steps[i].physical){
            hasBodies=YES;
            _chassis[car.identifier].index=i;
        } else if(steps[i].controlled){
            [self advanceLogicalCar:car controls:steps[i].input dt:dt street:street];
        }
    }
    for(NSString *identifier in _chassis.allKeys) {
        HChassis *chassis=_chassis[identifier];
        if(chassis.index!=NSNotFound)continue;
        [chassis removeFrom:_scene];
        [_chassis removeObjectForKey:identifier];
        changed=YES;
    }
    if(!hasBodies){
        if(_barriers.count)[self updateBarriers:[NSSet set]];
        if(changed)[SCNTransaction flush];
        return;
    }
    if(!_scene)[self startSolver];
    NSMutableSet<NSValue *> *solids = [NSMutableSet set];
    for (NSUInteger i = 0; i < cars.count; ++i) {
        if(!steps[i].physical)continue;
        HCar *car = cars[i];
        HCarControls input=steps[i].input;
        BOOL hasInput=steps[i].controlled, colliding=steps[i].colliding;
        if (colliding) {
            float ground = [street.city surface:car.position from:[street referenceFor:car]];
            [solids unionSet:[street.city barriersNear:car.position radius:6 level:ground]];
            for (HGarageGate *gate in gates) {
                if (simd_distance(car.position, gate.center) >= 6) continue;
                BOOL outside = simd_dot(car.position - gate.center, gate.inward) < 0;
                if (gate.clearance < car.model.height || (outside && ![gate admits:car.model])) {
                    HBarrier barrier = {gate.center, {gate.width / 2, 0.07f}, atan2f(-gate.across.y, gate.across.x)};
                    [solids addObject:HBarrierValue(barrier)];
                }
            }
        }
        HPhysicsDriver *load = [driver.carID isEqualToString:car.identifier] ? driver : nil;
        HChassis *chassis = _chassis[car.identifier];
        if (chassis && chassis.hasDriver == (load != nil)) {
            BOOL moved = !simd_equal(chassis.position, car.position) || chassis.yaw != car.yaw;
            if (moved || chassis.speed != car.speed) {
                if (!moved && car.speed == 0) [chassis stop];
                else [chassis place:car];
                changed = YES;
            }
        } else {
            BOOL entering = !chassis && street && hasInput && !load && car.patrol;
            chassis = [[HChassis alloc] initWithCar:car scene:_scene driver:load replacing:chassis];
            // The route integrator turns about negative world Y. Carry its
            // yaw rate through the first step, before the tires take load.
            if (entering) {
                float rate = car.speed * RouteCurvature(car, input);
                chassis.body.angularVelocity = SCNVector4Make(0, -1, 0, rate);
            }
            _chassis[car.identifier] = chassis;
            changed = YES;
        }
        chassis.colliding = colliding;
        [chassis beginContacts];
        // The parking brake resists rolling but leaves struck cars free to move.
        chassis.controls = hasInput ? input : HControls(0, 0, fminf(4.5f, fabsf(car.speed) / dt));
        chassis.index = i;
    }
    // Publish new bodies before the wheel rays run.
    if ([self updateBarriers:solids] || changed) [SCNTransaction flush];
    _time += dt;
    [_renderer updateAtTime:_time];
    for (HChassis *chassis in _chassis.objectEnumerator) {
        if (chassis.index == NSNotFound) continue;
        HCar *car = cars[chassis.index];
        chassis.index = NSNotFound;
        simd_float2 position = car.position;
        float speed = car.speed, yaw = car.yaw;
        [chassis update:car];
        if (chassis.colliding && street) {
            [self finish:car position:position speed:speed yaw:yaw chassis:chassis street:street dt:dt];
        }
    }
}

- (void)finish:(HCar *)car position:(simd_float2)position speed:(float)speed yaw:(float)yaw
        chassis:(HChassis *)chassis street:(HPhysicsStreet *)street dt:(float)dt {
    uint32_t previousDamage=car.damage;
    [chassis damage:car fromPosition:position yaw:yaw];
    BOOL driving = [car.identifier isEqualToString:street.driving];
    // Keep displaced cars in contact through suspension rebound.
    if (!driving) {
        if (chassis.moving && (!car.patrol || (chassis.contacts & HLayerVehicle))) chassis.settling = 0.45f;
        else chassis.settling = fmaxf(0, chassis.settling - dt);
    }
    float radius = car.model.halfSize.x - 0.05f, offset = car.model.halfSize.y - radius - 0.07f;
    simd_float2 nose = HForward(car.yaw);
    if (driving && (chassis.contacts & HLayerBarrier) && fabsf(speed - car.speed) >= 4) {
        HPhysicsStrike *strike = [HPhysicsStrike new];
        strike.direction = speed > 0 ? nose : -nose;
        strike.reach = radius + 0.15f + simd_distance(position, car.position);
        strike.origin = position + strike.direction * offset;
        strike.priorSpeed=speed;strike.normalLoss=chassis.normalLoss;
        strike.newBarrier=!(chassis.priorContacts&HLayerBarrier);
        strike.otherVehicle=(chassis.contacts&HLayerVehicle)!=0;strike.damageAdvanced=previousDamage!=car.damage;
        _strike = strike;
    }
    // Map limits have no street colliders.
    float probes[] = {offset, -offset, 0};
    for (int i = 0; i < 3; ++i) {
        float along = probes[i];
        simd_float2 p = car.position + nose * along;
        if (![street.city contains:p margin:along == 0 ? radius + 0.14f : radius] ||
            [street.city surface:p from:[street referenceFor:car]] < 0) {
            car.position = position;
            car.speed = 0;
            break;
        }
    }
}
@end
