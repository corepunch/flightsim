#import "../Racing.h"
#import "../../../../plugins/mesh/Mesh.h"
#import "../../../../plugins/vehicle/Vehicle.h"
#import <math.h>
#include "SteeringModel.h"

const NSInteger PhysicsCategoryCar = 1, PhysicsCategoryTrack = 2;
const CGFloat CarMass = 1900;
const float CarBoostTime = 2.2f;
CarInput CarInputMake(float steer, float brake, float throttle, BOOL handbrake) {
    return (CarInput){steer, brake, throttle, handbrake};
}
CarInput CarInputDefault(void) {
    return CarInputMake(0, 0, 1, NO);
}
BOOL RacePhysicsDiagnosticsEnabled(void) {
    static BOOL enabled;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ enabled = [NSUserDefaults.standardUserDefaults boolForKey:@"racePhysics"]; });
    return enabled;
}
static float Clamp(float x, float a, float b) {
    return fmaxf(a, fminf(b, x));
}
static float Wrap(float x, float length) {
    float r = fmodf(x, length);
    return r < 0 ? r + length : r;
}
static simd_float3 V3(SCNVector3 v) {
    return (simd_float3){v.x, v.y, v.z};
}
static SCNVector3 SCNV(simd_float3 v) {
    return SCNVector3Make(v.x, v.y, v.z);
}
static simd_float3 Col(simd_float4 v) {
    return (simd_float3){v.x, v.y, v.z};
}
static float Landing(BOOL *airborne, float *previous, float height, float normalSpeed) {
    float descent = fmaxf(0, -normalSpeed), impact = fmaxf(*previous, descent);
    *previous = descent;
    if (height > CarMeshAxleHeight + 0.5f) *airborne = YES;
    if (!*airborne || height > CarMeshAxleHeight + 0.12f) return 0;
    *airborne = NO;
    return impact >= 4 ? impact : 0;
}

// MARK: - Shadow hull

static void AppendShadowLoft(const CarShadowSection *sections, NSUInteger count, simd_float3 *points,
                             uint16_t *pointCount, MeshShadowFace *faces, NSUInteger *faceCount) {
    uint16_t first = *pointCount;
    for (NSUInteger i = 0; i < count; i++) {
        CarShadowSection section = sections[i];
        uint16_t ring = *pointCount;
        points[ring] = (simd_float3){-section.floorWidth, section.bottom, section.z};
        points[ring+1] = (simd_float3){section.floorWidth, section.bottom, section.z};
        points[ring+2] = (simd_float3){section.roofWidth, section.top, section.z};
        points[ring+3] = (simd_float3){-section.roofWidth, section.top, section.z};
        *pointCount += 4;
        if (i == 0) continue;
        for (uint16_t side = 0; side < 4; side++) {
            uint16_t nextSide = (side + 1) % 4;
            uint16_t a = ring - 4 + side, b = ring - 4 + nextSide;
            uint16_t c = ring + nextSide, d = ring + side;
            faces[(*faceCount)++] = (MeshShadowFace){a, b, c};
            faces[(*faceCount)++] = (MeshShadowFace){a, c, d};
        }
    }
    uint16_t last = *pointCount - 4;
    faces[(*faceCount)++] = (MeshShadowFace){first, first+2, first+1};
    faces[(*faceCount)++] = (MeshShadowFace){first, first+3, first+2};
    faces[(*faceCount)++] = (MeshShadowFace){last, last+1, last+2};
    faces[(*faceCount)++] = (MeshShadowFace){last, last+2, last+3};
}

@implementation Car {
    CarModel *_model;
    MeshShadowHull *_shadowHull;
    SCNPhysicsVehicle *_vehicle;
    __weak SCNPhysicsWorld *_world;
    BOOL _isDemo, _reversing, _airborne;
    NSInteger _sampleIndex;
    float _wheelbase, _frontWheelOffset[2];
    float _rearSlip, _smoothSteer, _exhaust, _stuckTime, _flippedTime, _wrongWayTime, _stallTime, _stallMark,
        _wallImpactSeverity, _previousDescent;
}
- (instancetype)initWithDesign:(CarDesign *)design {
    if ((self = [super init])) {
        _design = [design copy];
        _model = [CarMesh build:_design];
        _node = _model.node;
        _worldForward = (simd_float3){0, 0, -1};
        _upright = 1;
        _pace = 1;
        _skill = 1;
    }
    return self;
}
- (MeshShadowHull *)shadowHull {
    if (_shadowHull) return _shadowHull;
    CarShadowProfile profile = [GarageMesh shadowProfileForBuild:_design.build model:_model];
    enum {
        bodySections = sizeof(profile.body) / sizeof(*profile.body),
        cabinSections = sizeof(profile.cabin) / sizeof(*profile.cabin),
        wingCount = sizeof(profile.wings) / sizeof(*profile.wings),
        wingSections = sizeof(*profile.wings) / sizeof(**profile.wings),
        maxSections = bodySections + cabinSections + wingCount * wingSections,
        maxFaces = 8 * maxSections - 4 * (2 + wingCount)
    };
    simd_float3 points[4 * maxSections];
    MeshShadowFace faces[maxFaces];
    uint16_t pointCount = 0;
    NSUInteger faceCount = 0;
    AppendShadowLoft(profile.body, bodySections, points, &pointCount, faces, &faceCount);
    AppendShadowLoft(profile.cabin, cabinSections, points, &pointCount, faces, &faceCount);
    for (NSUInteger i = 0; i < profile.wingCount; i++)
        AppendShadowLoft(profile.wings[i], wingSections, points, &pointCount, faces, &faceCount);
    _shadowHull = [MeshShadowHull points:points count:pointCount faces:faces count:faceCount closed:YES];
    return _shadowHull;
}
- (float)collisionHalfWidth {
    return _design.halfWidth + 0.15f;
}
- (void)installHeadlights {
    if (!_model.headlightMounts.count) return;
    static SCNMaterial *lens;
    static UIImage *pattern;
    static UIColor *color;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        color = [UIColor colorWithRed:0.84 green:0.93 blue:1 alpha:1];
        lens = [SCNMaterial material];
        lens.lightingModelName = SCNLightingModelConstant;
        lens.diffuse.contents = UIColor.blackColor;
        lens.emission.contents = color;
        lens.emission.intensity = 2;
        pattern = [ProceduralTextures
            imageWidth:128
                height:128
                 shade:^simd_float3(float u, float v) {
                     float spread = 1 - smoothstep(0.14f, 0.29f, fabsf(u - 0.5f)),
                           elevation = fabsf(v - 0.5f), cutoff = 1 - smoothstep(0.31f, 0.49f, elevation),
                           transmission = cutoff / (1 + powf(elevation / 0.026f, 2.55f)),
                           value = powf(spread * transmission, 1 / 2.2f);
                     return (simd_float3){value, value, value};
                 }];
    });
    simd_float3 origin = {0, 0, 0};
    for (NSValue *value in _model.headlightMounts) {
        CarMeshHeadlightMount mount;
        [value getValue:&mount size:sizeof(mount)];
        SCNBox *box = [SCNBox boxWithWidth:mount.size.x * 0.88f
                                    height:mount.size.y * 0.76f
                                    length:0.015
                             chamferRadius:0.006];
        box.firstMaterial = lens;
        SCNNode *fixture = [SCNNode nodeWithGeometry:box];
        fixture.simdPosition = mount.centre - (simd_float3){0, 0, mount.size.z / 2 + 0.009f};
        fixture.castsShadow = NO;
        [_node addChildNode:fixture];
        origin += fixture.simdPosition;
    }
    SCNLight *light = [SCNLight light];
    light.type = SCNLightTypeSpot;
    light.color = color;
    light.intensity = 13200;
    light.spotInnerAngle = 66;
    light.spotOuterAngle = 86;
    light.attenuationStartDistance = 3;
    light.attenuationEndDistance = 95;
    light.attenuationFalloffExponent = 0.85;
    light.categoryBitMask = TrackMeshBuilderHeadlightReceiverMask;
    light.gobo.contents = pattern;
    SCNNode *projector = [SCNNode node];
    projector.light = light;
    projector.simdPosition = origin / (float)_model.headlightMounts.count;
    [_node addChildNode:projector];
}
- (void)installIn:(SCNPhysicsWorld *)world {
    _world = world;
    float midpoint = (_design.rearCollisionExtent - _design.frontCollisionExtent) / 2;
    VehicleChassisProfile chassis = {
        .width = self.collisionHalfWidth * 2,
        .height = 0.6,
        .length = _design.frontCollisionExtent + _design.rearCollisionExtent,
        .chamferRadius = 0.12,
        .shapeOffset = SCNVector3Make(0, 0.5, midpoint),
        // Allow room for static sag and wheel travel under the generated arches.
        .centerOfMassOffset = SCNVector3Make(0, -0.14, 0),
        .mass = CarMass,
        .categoryBitMask = PhysicsCategoryCar,
        .collisionBitMask = PhysicsCategoryTrack | PhysicsCategoryCar,
        .friction = 0.35 - 0.27 * _design.spec.armor,
        .restitution = 0,
        .damping = 0.02,
        .angularDamping = 0.7,
    };
    SCNPhysicsBody *body = VehicleMakeChassis(chassis);
    body.continuousCollisionDetectionThreshold = 0.4;
    _node.physicsBody = body;
    const VehicleWheelAxes axes = {
        .axle = SCNVector3Make(-1, 0, 0),
        .steeringAxis = SCNVector3Make(0, -1, 0),
    };
    VehicleSuspensionProfile suspension = {
        .restLength = 0.28,
        .travel = 20,
        // Short wheelbases need firmer springs for the same axle load transfer.
        .stiffness = 50 / _design.axle,
        .compression = 2.8,
        .damping = 3.8,
        .force = 40000,
        .grip = _design.spec.grip,
    };
    NSMutableArray<SCNPhysicsVehicleWheel *> *wheels = [NSMutableArray array];
    for (NSUInteger i = 0; i < _model.wheels.count; i++) {
        SCNNode *wheel = _model.wheels[i];
        SCNVector3 p = wheel.position;
        SCNVector3 connection = SCNVector3Make(p.x, p.y + suspension.restLength, p.z);
        [wheels addObject:VehicleMakeWheel(wheel, connection, _model.radii[i].floatValue, suspension, &axes)];
    }
    SCNPhysicsVehicleWheel *fl = wheels[WheelPositionFrontLeft], *fr = wheels[WheelPositionFrontRight],
                           *rl = wheels[WheelPositionRearLeft], *rr = wheels[WheelPositionRearRight];
    float rearCenter = (rl.connectionPosition.x + rr.connectionPosition.x) * .5f;
    _wheelbase = fabsf((rl.connectionPosition.z + rr.connectionPosition.z -
                        fl.connectionPosition.z - fr.connectionPosition.z) * .5f);
    _frontWheelOffset[WheelPositionFrontLeft] = fl.connectionPosition.x - rearCenter;
    _frontWheelOffset[WheelPositionFrontRight] = fr.connectionPosition.x - rearCenter;
    _vehicle = [SCNPhysicsVehicle vehicleWithChassisBody:body wheels:wheels];
    [world addBehavior:_vehicle];
}
- (void)setDemo:(BOOL)enabled {
    SCNPhysicsWorld *world = _world;
    SCNPhysicsBody *body = _node.physicsBody;
    if (_isDemo == enabled || !_vehicle || !body || !world) return;
    _isDemo = enabled;
    if (enabled) {
        [world removeBehavior:_vehicle];
        body.type = SCNPhysicsBodyTypeKinematic;
    } else {
        body.type = SCNPhysicsBodyTypeDynamic;
        [body resetTransform];
        [world addBehavior:_vehicle];
    }
}
- (void)setRemoteCollision:(BOOL)enabled {
    SCNPhysicsBody *body = _node.physicsBody;
    NSInteger category = enabled ? PhysicsCategoryCar : 0,
              mask = enabled ? PhysicsCategoryTrack | PhysicsCategoryCar : 0;
    if (body && (body.categoryBitMask != category || body.collisionBitMask != mask)) {
        body.categoryBitMask = category;
        body.collisionBitMask = mask;
    }
}
- (void)setRemote {
    [self setDemo:YES];
    _node.hidden = YES;
    [self setRemoteCollision:NO];
}
- (BOOL)groundCorrection:(simd_float3)position
             orientation:(simd_quatf)orientation
                   track:(TrackPath *)track
                    lift:(float *)lift
                  normal:(simd_float3 *)normal {
    float clearance;
    simd_float3 n;
    if (![track groundAt:position near:_s clearance:&clearance normal:&n]) return NO;
    simd_float3 up = simd_act(simd_inverse(orientation), n);
    float box = fabsf(up.x) * self.collisionHalfWidth +
                fmaxf(up.z * _design.frontCollisionExtent, -up.z * _design.rearCollisionExtent) +
                fabsf(up.y) * 0.3f - up.y * 0.5f;
    float minimum = fmaxf(CarMeshAxleHeight - 0.2f, box);
    if (clearance >= minimum) return NO;
    if (lift) *lift = (minimum - clearance) / n.y;
    if (normal) *normal = n;
    return YES;
}
- (void)applyRemote:(RemoteCarSample)sample track:(TrackPath *)track dt:(float)dt {
    NetCarState state = sample.state;
    _progress = state.progress;
    _s = Wrap(state.progress, track.totalLength);
    _worldPosition = state.position;
    float lift;
    if ([self groundCorrection:_worldPosition
                   orientation:state.orientation
                         track:track
                          lift:&lift
                        normal:NULL])
        _worldPosition.y += lift;
    _node.simdPosition = _worldPosition;
    _node.simdOrientation = state.orientation;
    [self setRemoteCollision:sample.allowsCollision];
    _node.hidden = NO;
    _speed = simd_length(state.velocity);
    simd_float3 forward = simd_act(state.orientation, (simd_float3){0, 0, -1});
    _worldForward = _speed > 6 ? state.velocity / _speed : forward;
    _yaw = atan2f(forward.x, -forward.z);
    _boost = state.boosting ? CarBoostTime : 0;
    float roll = simd_dot(state.velocity, forward) * dt;
    for (NSUInteger i = 0; i < _model.wheels.count; i++) {
        SCNNode *wheel = _model.wheels[i];
        simd_float3 angles = wheel.simdEulerAngles;
        angles.x -= roll / _model.radii[i].floatValue;
        wheel.simdEulerAngles = angles;
    }
    float target = fminf(1, _speed / _design.spec.topSpeed) + (state.boosting ? 0.6f : 0);
    _exhaust += (target - _exhaust) * fminf(1, 2.5f * dt);
    [CarMesh setThrust:_exhaust on:_node];
}
- (NetCarState)netState {
    return (NetCarState){.position = _worldPosition,
                         .orientation = _node.presentationNode.simdWorldOrientation,
                         .velocity = V3(_node.physicsBody.velocity),
                         .progress = _progress,
                         .steer = _smoothSteer,
                         .boosting = _boost > 0};
}
- (void)setPose:(PathSample)frame lateral:(float)lateral lift:(float)lift {
    _worldPosition = frame.position + frame.right * lateral + frame.up * lift;
    _worldForward = frame.forward;
    _yaw = atan2f(frame.forward.x, -frame.forward.z);
    _node.simdPosition = _worldPosition;
    _node.simdOrientation = simd_quaternion((simd_float3x3){frame.right, frame.up, -frame.forward});
}
- (void)teleport:(float)distance lateral:(float)lateral track:(TrackPath *)track {
    _s = distance;
    _d = lateral;
    _sampleIndex = (NSInteger)(distance / track.step) % track.stepCount;
    PathSample frame = [track frameAt:distance];
    _speed = 0;
    _heading = 0;
    _lateralSpeed = 0;
    _reversing = NO;
    _scraping = NO;
    _smoothSteer = 0;
    _yawRate = 0;
    _rearSlip = 0;
    _lockedWheelSkid = 0;
    for (NSUInteger i = 2; i < _vehicle.wheels.count; i++)
        _vehicle.wheels[i].frictionSlip = _design.spec.grip;
    _wallImpactSeverity = 0;
    _airborne = NO;
    _previousDescent = 0;
    _landingSpeed = 0;
    _pendingHit = 0;
    _stuckTime = 0;
    _flippedTime = 0;
    _wrongWayTime = 0;
    _stallTime = 0;
    _stallMark = _progress;
    [self setPose:frame lateral:lateral lift:0.6f];
    _node.physicsBody.velocity = SCNVector3Zero;
    _node.physicsBody.angularVelocity = SCNVector4Zero;
    [_node.physicsBody resetTransform];
}
- (void)placeProgress:(float)progress lateral:(float)lateral on:(TrackPath *)track {
    _progress = progress;
    _boost = 0;
    _pendingBoost = NO;
    _finishTime = nil;
    _lapStart = 0;
    _bestLap = nil;
    _lastLap = nil;
    _avoid = 0;
    [self teleport:Wrap(progress, track.totalLength) lateral:lateral track:track];
}
- (void)glideTo:(float)distance speed:(float)speed track:(TrackPath *)track {
    _s = Wrap(distance, track.totalLength);
    _speed = speed;
    [self setPose:[track frameAt:_s] lateral:0 lift:CarMeshAxleHeight - 0.1f];
    for (SCNNode *wheel in _model.wheels) {
        simd_float3 a = wheel.simdEulerAngles;
        a.x -= speed / 0.45f / 60;
        wheel.simdEulerAngles = a;
    }
    [CarMesh setThrust:speed / _design.spec.topSpeed on:_node];
}
- (void)giveBoostMultiplier:(float)multiplier {
    float duration = CarBoostTime * multiplier;
    if (_boost < duration * 0.5f) _pendingBoost = YES;
    _boost = duration;
}
- (float)enforceGroundOn:(TrackPath *)track {
    SCNPhysicsBody *body = _node.physicsBody;
    if (!body || body.type != SCNPhysicsBodyTypeDynamic) return 0;
    SCNNode *pose = _node.presentationNode;
    float lift;
    simd_float3 normal;
    if (![self groundCorrection:pose.simdWorldPosition
                    orientation:pose.simdWorldOrientation
                          track:track
                           lift:&lift
                         normal:&normal])
        return 0;
    simd_float4x4 transform = pose.simdWorldTransform;
    transform.columns[3].y += lift;
    simd_float3 v = V3(body.velocity), sliding = v - normal * fminf(0, simd_dot(v, normal));
    SCNVector4 spin = body.angularVelocity;
    _node.simdWorldTransform = transform;
    [body resetTransform];
    body.velocity = SCNV(sliding);
    body.angularVelocity = spin;
    return lift;
}
- (float)wallLimit:(PathSample)frame side:(float)side {
    float toward = sinf(_heading) * side,
          overhang = toward >= 0 ? _design.frontCollisionExtent : _design.rearCollisionExtent;
    float reach = self.collisionHalfWidth * fabsf(cosf(_heading)) + overhang * fabsf(toward);
    return frame.halfWidth + TrackMeshBuilderBarrierOffset - reach - 0.05f;
}
- (PathSample)sense:(TrackPath *)track body:(SCNPhysicsBody *)body {
    simd_float4x4 transform = _node.presentationNode.simdWorldTransform;
    _worldPosition = Col(transform.columns[3]);
    simd_float3 forward = -Col(transform.columns[2]), up = Col(transform.columns[1]),
                velocity = V3(body.velocity);
    _speed = simd_length(velocity);
    _yaw = atan2f(forward.x, -forward.z);
    SCNVector4 spin = body.angularVelocity;
    _yawRate = simd_dot((simd_float3){spin.x, spin.y, spin.z} * spin.w, up);
    _worldForward = _speed > 6 && simd_dot(velocity, forward) > 0 ? velocity / _speed : forward;
    NSInteger best = _sampleIndex;
    float bestDistance = FLT_MAX;
    for (NSInteger offset = -24; offset <= 64; offset++) {
        NSInteger i = ((_sampleIndex + offset) % track.stepCount + track.stepCount) % track.stepCount;
        simd_float3 p = track.samples[i].position;
        simd_float2 delta = {_worldPosition.x - p.x, _worldPosition.z - p.z};
        float distance = simd_length_squared(delta);
        if (distance < bestDistance) {
            bestDistance = distance;
            best = i;
        }
    }
    _sampleIndex = best;
    PathSample nearest = track.samples[best];
    float along = simd_dot(_worldPosition - nearest.position, nearest.forward),
          distance = Wrap(best * track.step + along, track.totalLength), delta = distance - _s;
    if (delta > track.totalLength / 2) delta -= track.totalLength;
    if (delta < -track.totalLength / 2) delta += track.totalLength;
    _progress += delta;
    _s = distance;
    PathSample frame = [track frameAt:_s];
    _d = simd_dot(_worldPosition - frame.position, frame.right);
    _heading = atan2f(simd_dot(forward, frame.right), simd_dot(forward, frame.forward));
    _upright = simd_dot(up, frame.up);
    _lateralSpeed = simd_dot(velocity, frame.right);
    return frame;
}
- (BOOL)recover:(float)dt input:(CarInput)input frame:(PathSample)frame track:(TrackPath *)track {
    _flippedTime = _upright < 0.3f ? _flippedTime + dt : 0;
    BOOL trying = input.throttle > 0.5f && input.brake < 0.05f && !input.handbrake;
    _stuckTime = _speed < 1.5f && trying ? _stuckTime + dt : 0;
    _wrongWayTime = fabsf(_heading) > 2 ? _wrongWayTime + dt : 0;
    BOOL stalled = NO;
    if (trying) {
        _stallTime += dt;
        if (_stallTime > 2.5f) {
            stalled = _progress - _stallMark < 12;
            _stallTime = 0;
            _stallMark = _progress;
        }
    } else {
        _stallTime = 0;
        _stallMark = _progress;
    }
    BOOL fallen = simd_dot(_worldPosition - frame.position, frame.up) < -0.5f;
    if (!fallen && !stalled && _flippedTime <= 1 && _stuckTime <= 1.5f && _wrongWayTime <= 2) return NO;
    if (fallen && RacePhysicsDiagnosticsEnabled()) {
        float clearance;
        simd_float3 normal;
        BOOL deck = [track groundAt:_worldPosition near:_s clearance:&clearance normal:&normal];
        SCNVector3 velocity = _node.physicsBody.velocity;
        NSLog(@"[race-physics] fallen pos=(%g,%g,%g) s=%g lateral=%g deck=%d velocity=(%g,%g,%g)",
              _worldPosition.x, _worldPosition.y, _worldPosition.z, _s, _d, deck, velocity.x, velocity.y,
              velocity.z);
    }
    float room = frame.halfWidth - _design.halfWidth - 1.5f;
    [self teleport:_s lateral:Clamp(_d, -room, room) track:track];
    return YES;
}
- (float)guardSteer:(PathSample)frame {
    if (fabsf(_lateralSpeed) <= 1.5f || fabsf(_heading) >= 1.2f) return 0;
    float side = _lateralSpeed > 0 ? 1 : -1, room = fmaxf(0, [self wallLimit:frame side:side] - _d * side),
          time = room / fabsf(_lateralSpeed);
    return time < 0.55f ? -side * (1 - time / 0.55f) * 0.34f : 0;
}
// Arcade chassis stability: resist excess yaw and slip; never drive yaw
// toward the player's command. The wheels generate the turn.
- (void)applyChassisStability:(SCNPhysicsBody *)body
                           up:(simd_float3)up
                    transform:(simd_float4x4)transform
                    curvature:(float)curvature {
    if (_upright <= 0.5f) return;
    SCNVector4 av = body.angularVelocity;
    simd_float3 omega = (simd_float3){av.x, av.y, av.z} * av.w;
    float yaw = simd_dot(omega, up);
    simd_float3 tumble = omega - up * yaw;
    float rate = simd_length(tumble);
    if (rate > 1e-3f) {
        simd_float3 axis = -tumble / rate;
        [body applyTorque:SCNVector4Make(axis.x, axis.y, axis.z, rate * 9000) impulse:NO];
    }
    float expected = _speed * fabsf(curvature), excess = fabsf(yaw) - expected - 0.15f;
    if (excess > 0) {
        simd_float3 axis = up * (yaw > 0 ? -1 : 1);
        [body applyTorque:SCNVector4Make(axis.x, axis.y, axis.z, excess * 7000 * (1 - 0.8f * _rearSlip))
                  impulse:NO];
    }
    if (_speed <= 3) return;
    simd_float3 right = Col(transform.columns[0]);
    float sideways = simd_dot(V3(body.velocity), right);
    simd_float3 grip = -right * sideways * (float)CarMass * (1.6f - 1.4f * _rearSlip);
    [body applyForce:SCNV(grip) impulse:NO];
}
- (void)stepDt:(float)dt
         input:(CarInput)input
         track:(TrackPath *)track
          hold:(BOOL)hold
     wallGuard:(float)wallGuard {
    SCNPhysicsVehicle *vehicle = _vehicle;
    SCNPhysicsWorld *world = _world;
    SCNPhysicsBody *body = _node.physicsBody;
    if (!vehicle || !world || !body) return;
    float previous = _lateralSpeed;
    PathSample frame = [self sense:track body:body];
    _boost = fmaxf(0, _boost - dt);
    _wallImpactSeverity = fmaxf(0, _wallImpactSeverity - dt * 3);
    float side = _d > 0 ? 1 : -1, gap = [self wallLimit:frame side:side] - fabsf(_d),
          impact = fmaxf(previous * side, _lateralSpeed * side);
    BOOL glancing = fabsf(sinf(_heading)) < 0.22f && impact < 8 && _wallImpactSeverity < 0.15f;
    float contact = glancing ? 0.26f : 0.08f;
    BOOL touching = gap <= contact + (_scraping ? 0.10f : 0);
    if (!hold && touching && !_scraping && impact > 2) _pendingHit = fmaxf(_pendingHit, impact);
    _scraping = touching;
    if (!hold && [self recover:dt input:input frame:frame track:track]) return;
    float height = simd_dot(_worldPosition - frame.position, frame.up);
    SCNVector3 v = body.velocity;
    if (!hold && fabsf(_d) < frame.halfWidth + TrackMeshBuilderBarrierOffset)
        _landingSpeed = Landing(&_airborne, &_previousDescent, height, simd_dot(V3(v), frame.up));
    else {
        _airborne = NO;
        _previousDescent = 0;
        _landingSpeed = 0;
    }
    CarSpec *spec = _design.spec;
    BOOL boosting = _boost > 0;
    float top = spec.topSpeed * _pace * (boosting ? 1.22f : 1), fade = fmaxf(0, 1 - powf(_speed / top, 2));
    BOOL handbrake = input.handbrake && !hold, wantsReverse = input.brake > 0.9f && !hold && !handbrake;
    if (_speed < 0.5f) _reversing = wantsReverse;
    float drive, braking;
    if (hold) {
        drive = 0;
        braking = 1;
    } else if (_reversing && !handbrake) {
        drive = wantsReverse ? input.brake * 0.25f : 0;
        braking = wantsReverse ? 0 : 1;
    } else {
        drive = input.brake > 0 || handbrake ? 0 : -input.throttle * fade * (boosting ? 1.9f : 1);
        braking = input.brake;
    }
    float target = handbrake ? smoothstep(1, 6, _speed) : 0, oldSlip = _rearSlip;
    _rearSlip += Clamp(target - _rearSlip, -2.5f * dt, 8 * dt);
    if (_rearSlip != oldSlip) {
        float locked = mix(0.40f, 0.275f, smoothstep(1, 1.8f, _design.axle)),
              grip = mix(spec.grip, locked, _rearSlip);
        for (NSUInteger i = 2; i < vehicle.wheels.count; i++) vehicle.wheels[i].frictionSlip = grip;
    }
    _lockedWheelSkid = handbrake && height < CarMeshAxleHeight + 0.35f && _upright > 0.5f
                           ? _rearSlip * smoothstep(1, 14, _speed)
                           : 0;
    float steer = Clamp(input.steer, -1, 1);
    if (wallGuard > 0) steer = Clamp(steer + [self guardSteer:frame] * wallGuard, -1, 1);
    _smoothSteer = RaceSteeringAdvance(_smoothSteer, steer, dt);
    float rack = RaceSteeringRackAngle(_smoothSteer, spec.steeringLock, _speed);
    float curvature = RaceSteeringCurvature(rack, _wheelbase);
    simd_float4x4 transform = _node.presentationNode.simdWorldTransform;
    simd_float3 up = Col(transform.columns[1]), push = -up * (3.2f * _speed * _speed);
    [body applyForce:SCNV(push) impulse:NO];
    const float brakeDeceleration = 11;
    // The low racing chassis has little leverage on the springs. Transfer
    // load through the rigid body, keeping the wheel contacts in SceneKit.
    if (!hold && !_airborne && !_scraping && _upright > 0.9f && height < CarMeshAxleHeight + 0.25f) {
        simd_float3 right = Col(transform.columns[0]), back = Col(transform.columns[2]);
        float speed = -simd_dot(V3(v), back);
        float lateral = Clamp(-_yawRate * speed, -20, 20);
        float deceleration = braking * brakeDeceleration * Clamp(speed / 3, -1, 1);
        simd_float3 moment = (back * (lateral * 0.24f) - right * (deceleration * 0.34f)) * (float)CarMass;
        float magnitude = simd_length(moment);
        if (magnitude > 1e-4f) {
            simd_float3 axis = moment / magnitude;
            [body applyTorque:SCNVector4Make(axis.x, axis.y, axis.z, magnitude) impulse:NO];
        }
    }
    simd_float3 tilt = simd_cross(up, frame.up);
    float amount = simd_length(tilt);
    if (amount > 1e-4f) {
        simd_float3 axis = tilt / amount;
        [body applyTorque:SCNVector4Make(axis.x, axis.y, axis.z, amount * (_scraping ? 105000 : 42000))
                  impulse:NO];
    }
    [self applyChassisStability:body up:up transform:transform curvature:curvature];
    if (_scraping && !hold) {
        float into = Clamp(_heading * side, 0, 0.7f);
        if (into > 0.01f) {
            simd_float3 axis = up * side;
            [body applyTorque:SCNVector4Make(axis.x, axis.y, axis.z, into * 60000) impulse:NO];
        }
        simd_float3 original = V3(v), velocity = original;
        if (glancing) {
            float outwardLimit = fmaxf(-0.9f, (gap - 0.18f) * 8),
                  outward = simd_dot(velocity, frame.right) * side;
            velocity -= frame.right * (fmaxf(0, outward - outwardLimit) * side);
        }
        float lift = simd_dot(velocity, frame.up), liftLimit = fmaxf(0, (0.9f - height) * 6);
        if (lift > liftLimit) velocity -= frame.up * (lift - liftLimit);
        if (simd_any(velocity != original)) body.velocity = SCNV(velocity);
        _wallImpactSeverity = fmaxf(_wallImpactSeverity, smoothstep(3.5f, 19, impact));
        float drag = (float)CarMass * mix(0.8f, 1.4f, _wallImpactSeverity) * (1 - 0.2f * spec.armor);
        simd_float3 friction = -frame.forward * (simd_dot(velocity, frame.forward) * drag);
        [body applyForce:SCNV(friction) impulse:NO];
    }
    CGFloat engine = CarMass * spec.thrust, brakeImpulse = CarMass * brakeDeceleration * world.timeStep;
    for (NSInteger i = 0; i < 4; i++) {
        BOOL front = WheelPositionIsFront(i);
        float service = braking * (front ? 0.3f : 0.2f), rear = handbrake && !front ? 0.35f : 0;
        // SceneKit's sign is inverted relative to driver intent for this wheel axis.
        float wheelAngle = front ? RaceSteeringWheelAngle(curvature, _wheelbase, _frontWheelOffset[i]) : 0;
        VehicleApplyWheelControls(vehicle, i, -wheelAngle, engine * drive / 4,
                                  brakeImpulse * fmaxf(service, rear));
    }
    float exhaustTarget = fminf(1, _speed / spec.topSpeed) + (boosting ? 0.6f : 0);
    _exhaust += (exhaustTarget - _exhaust) * fminf(1, 2.5f * dt);
    [CarMesh setThrust:_exhaust on:_node];
    [CarMesh setBrake:handbrake ? 1 : braking on:_node];
}
@end
@implementation RivalDriver
+ (float)cornerSpeedFor:(Car *)car track:(TrackPath *)track grip:(float)grip {
    float tightest = 0, reach = 30 + car.speed * 2.2f;
    for (float distance = 0; distance < reach; distance += 4)
        tightest = fmaxf(tightest, fabsf([track frameAt:car.s + distance].curvature));
    return sqrtf(grip / fmaxf(tightest, 1e-4f));
}
+ (CarInput)inputFor:(Car *)car track:(TrackPath *)track {
    CarSpec *spec = car.design.spec;
    float look = 14 + car.speed * 0.45f;
    PathSample ahead = [track frameAt:car.s + look];
    float limit = ahead.halfWidth - car.design.halfWidth - 2.2f,
          apex = [track frameAt:car.s + look * 2].curvature,
          targetD = Clamp(car.lane + car.avoid + Clamp(apex * 300, -2.5f, 2.5f), -limit, limit);
    simd_float3 to = ahead.position + ahead.right * targetD - car.worldPosition;
    float bearing = atan2f(to.x, -to.z),
          steer = Clamp(remainderf(bearing - car.yaw, 2 * (float)M_PI) * 3, -1, 1),
          target = fminf(spec.topSpeed * car.pace * 1.3f,
                         [self cornerSpeedFor:car
                                        track:track
                                         grip:(72 + 16 * spec.ratings[2].floatValue) * car.skill]);
    return CarInputMake(steer, car.speed > target + 4 ? 0.8f : 0, car.speed < target ? 1 : 0, NO);
}
+ (CarInput)filmingInputFor:(Car *)car track:(TrackPath *)track {
    float look = 13 + car.speed * .48f;
    PathSample ahead = [track frameAt:car.s + look];
    float room = fmaxf(0, ahead.halfWidth - car.design.halfWidth - 2.4f);
    float apex = Clamp(ahead.curvature * 110, -.65f, .65f);
    float lane = Clamp(car.lane + apex, -room, room);
    simd_float3 to = ahead.position + ahead.right * lane - car.worldPosition;
    float bearing = atan2f(to.x, -to.z);
    float error = remainderf(bearing - car.yaw, 2 * (float)M_PI);
    // The bearing increases to the right while positive rotation about up turns left.
    float steer = Clamp(error * 3.1f + car.yawRate * .16f, -1, 1);
    float target = fminf(66 * car.pace, [self cornerSpeedFor:car track:track grip:42 * car.skill]);
    float throttle = Clamp((target - car.speed + 1) * .17f, 0, 1);
    float brake = Clamp((car.speed - target - 1) * .08f, 0, .74f);
    return CarInputMake(steer, brake, throttle, NO);
}
@end
