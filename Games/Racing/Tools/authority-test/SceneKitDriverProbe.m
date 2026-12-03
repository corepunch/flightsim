#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <SceneKit/SceneKit.h>
#import <simd/simd.h>
#import "../../Sources/Authority/RaceAuthority.h"

@interface Probe : NSObject<SCNSceneRendererDelegate> {
    ArcAuthority _authority;
    ArcControlFrame _frames[ARC_AUTHORITY_MAX_CARS];
    ArcRaceSnapshot _snapshot;
    NSUInteger _before, _after;
    simd_float3 _previous;
    BOOL _hasPrevious;
    SCNNode *_car;
    SCNPhysicsVehicle *_vehicle;
}
@property(nonatomic, readonly) NSUInteger before, after;
@property(nonatomic, readonly) ArcRaceSnapshot snapshot;
@property(nonatomic, readonly) simd_float3 previous;
@property(nonatomic, readonly) BOOL hasPrevious;
- (instancetype)initWithCar:(SCNNode *)car vehicle:(SCNPhysicsVehicle *)vehicle;
@end

@implementation Probe
- (instancetype)initWithCar:(SCNNode *)car vehicle:(SCNPhysicsVehicle *)vehicle {
    if ((self = [super init])) {
        _car = car;
        _vehicle = vehicle;
        ArcRaceSeat seat = {.car_id = 1, .peer_id = 1, .is_bot = false};
        NSCAssert(arc_authority_start(&_authority, 1, 100, 1, &seat, 1), @"authority start failed");
    }
    return self;
}
- (NSUInteger)before {
    return _before;
}
- (NSUInteger)after {
    return _after;
}
- (ArcRaceSnapshot)snapshot {
    return _snapshot;
}
- (simd_float3)previous {
    return _previous;
}
- (BOOL)hasPrevious {
    return _hasPrevious;
}
- (void)renderer:(id<SCNSceneRenderer>)renderer updateAtTime:(NSTimeInterval)time {
    _before++;
    uint8_t packet[ARC_AUTHORITY_INPUT_BYTES] = {0};
    ArcControls input = {.throttle = _before > 60 ? 1 : 0};
    NSCAssert(arc_authority_encode_input(packet, 1, (uint32_t)_before, input), @"encode failed");
    NSCAssert(arc_authority_receive(&_authority, 1, packet, sizeof(packet)), @"receive failed");
    NSCAssert(arc_authority_begin_tick(&_authority, _frames), @"begin tick failed");
    for (NSInteger wheel = 0; wheel < 4; wheel++) {
        [_vehicle applyEngineForce:_frames[0].controls.throttle * 800 forWheelAtIndex:wheel];
    }
}
- (void)renderer:(id<SCNSceneRenderer>)renderer didSimulatePhysicsAtTime:(NSTimeInterval)time {
    _after++;
    simd_float3 p = _car.presentationNode.simdWorldPosition;
    simd_float4 q = _car.presentationNode.simdWorldOrientation.vector;
    if (_after == 60) {
        _previous = p;
        _hasPrevious = YES;
    }
    ArcHostPose pose = {
        .car_id = 1, .position = {p.x, p.y, p.z}, .orientation = {q.x, q.y, q.z, q.w}, .progress = -p.z};
    NSCAssert(arc_authority_end_tick(&_authority, &pose, 1, &_snapshot), @"end tick failed");
}
@end

int main(void) {
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        NSCAssert(device, @"SceneKit driver probe needs an Apple Metal device");
        SCNRenderer *renderer = [SCNRenderer rendererWithDevice:device options:nil];
        SCNScene *scene = [SCNScene scene];
        scene.physicsWorld.timeStep = 1.0 / ARC_AUTHORITY_HZ;
        [SCNTransaction begin];
        SCNNode *ground = [SCNNode nodeWithGeometry:[SCNBox boxWithWidth:80
                                                                  height:1
                                                                  length:100
                                                           chamferRadius:0]];
        ground.simdPosition = (simd_float3){0, -0.5, 0};
        ground.physicsBody = [SCNPhysicsBody bodyWithType:SCNPhysicsBodyTypeStatic shape:nil];
        [scene.rootNode addChildNode:ground];
        SCNNode *car = [SCNNode nodeWithGeometry:[SCNBox boxWithWidth:1.6
                                                               height:0.4
                                                               length:3
                                                        chamferRadius:0]];
        car.simdPosition = (simd_float3){0, 0.85, 0};
        SCNPhysicsBody *body = [SCNPhysicsBody bodyWithType:SCNPhysicsBodyTypeDynamic shape:nil];
        body.mass = 900;
        car.physicsBody = body;
        [scene.rootNode addChildNode:car];
        NSMutableArray<SCNPhysicsVehicleWheel *> *wheels = [NSMutableArray array];
        simd_float2 positions[] = {{-0.85, -1}, {0.85, -1}, {-0.85, 1}, {0.85, 1}};
        for (NSUInteger i = 0; i < 4; i++) {
            SCNNode *node = [SCNNode node];
            node.simdPosition = (simd_float3){positions[i].x, -0.15, positions[i].y};
            [car addChildNode:node];
            SCNPhysicsVehicleWheel *wheel = [SCNPhysicsVehicleWheel wheelWithNode:node];
            wheel.radius = 0.35;
            wheel.suspensionRestLength = 0.35;
            [wheels addObject:wheel];
        }
        SCNPhysicsVehicle *vehicle = [SCNPhysicsVehicle vehicleWithChassisBody:body wheels:wheels];
        [scene.physicsWorld addBehavior:vehicle];
        renderer.scene = scene;
        [SCNTransaction commit];
        [SCNTransaction flush];
        Probe *probe = [[Probe alloc] initWithCar:car vehicle:vehicle];
        renderer.delegate = probe;
        renderer.playing = YES;
        for (int frame = 0; frame < 180; frame++) {
            [renderer updateAtTime:1 + (double)frame / ARC_AUTHORITY_HZ];
        }
        NSCAssert(probe.before == 180 && probe.after == 180, @"missing/extra callbacks");
        NSCAssert(probe.snapshot.tick == 180 && probe.snapshot.race_id == 1, @"lost authority tick");
        NSCAssert(probe.hasPrevious, @"missing baseline");
        simd_float3 finish = car.presentationNode.simdWorldPosition;
        simd_float3 baseline = probe.previous;
        float distance = simd_length((simd_float2){finish.x - baseline.x, finish.z - baseline.z});
        NSCAssert(distance > 0.5 && finish.y > -0.5, @"vehicle did not drive on the ground");
        printf("SceneKit host driver feasibility passed: %gm driven without SCNView\n", distance);
    }
    return 0;
}
