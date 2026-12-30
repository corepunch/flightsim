#import "../Racing.h"
#import "../../../../plugins/procedural/Procedural.h"
#import "World.h"
#import "RaceCountdownDisplay.h"
#if ARCLINE_LIVE_CAPTURE
#import "TrackRecordingCamera.h"
#endif

@implementation Entrant
- (instancetype)initWithName:(NSString *)name design:(CarDesign *)design {
    if ((self = [super init])) {
        _name = [name copy];
        _design = [design copy];
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    return [[[self class] allocWithZone:zone] initWithName:_name design:_design];
}
@end
@implementation OnlineRaceEntry
- (instancetype)initWithID:(uint8_t)identifier
                      name:(NSString *)name
                    design:(CarDesign *)design
                    remote:(BOOL)remote {
    if ((self = [super init])) {
        _id = identifier;
        _name = [name copy];
        _design = [design copy];
        _remote = remote;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    return [[[self class] allocWithZone:zone] initWithID:_id name:_name design:_design remote:_remote];
}
@end
@implementation OnlineRace
@synthesize entries = _entries;
- (instancetype)initWithClient:(RaceClient *)client entries:(NSArray<OnlineRaceEntry *> *)entries {
    if ((self = [super init])) {
        _client = client;
        _entries = [[NSArray alloc] initWithArray:entries copyItems:YES];
    }
    return self;
}
- (NSArray<OnlineRaceEntry *> *)entries {
    return [[NSArray alloc] initWithArray:_entries copyItems:YES];
}
@end
@implementation RaceConfig
- (instancetype)initWithDefinition:(TrackDefinition *)definition carIndex:(NSInteger)carIndex {
    NSArray<CarDesign *> *roster = CarRoster.all;
    NSInteger chosen = MIN(MAX(carIndex, 0), (NSInteger)roster.count - 1);
    NSMutableArray *rivals = [NSMutableArray array];
    for (NSInteger i = 0; i < roster.count; i++)
        if (i != chosen) [rivals addObject:[[Entrant alloc] initWithName:roster[i].name design:roster[i]]];
    return [self initWithDefinition:definition player:roster[chosen] rivals:rivals];
}
- (instancetype)initWithDefinition:(TrackDefinition *)definition
                            player:(CarDesign *)player
                             event:(CircuitEvent *)event {
    NSMutableArray<Entrant *> *rivals = [NSMutableArray array];
    for (EventRival *rival in event.rivals)
        [rivals addObject:[[Entrant alloc] initWithName:rival.driver design:rival.design]];
    if ((self = [self initWithDefinition:definition player:player rivals:rivals])) {
        _laps = event.laps;
        _difficulty = event.difficulty;
    }
    return self;
}
- (instancetype)initWithDefinition:(TrackDefinition *)definition
                            player:(CarDesign *)player
                            rivals:(NSArray<Entrant *> *)rivals {
    if ((self = [super init])) {
        _definition = [definition copy];
        _player = [player copy];
        _rivals = [[NSArray alloc] initWithArray:rivals copyItems:YES];
        _playerName = @"YOU";
        _laps = 3;
        _difficulty = 1;
        _assist = YES;
        _playerBoostMultiplier = 1;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    RaceConfig *c = [[[self class] allocWithZone:zone] initWithDefinition:_definition
                                                                   player:_player
                                                                   rivals:_rivals];
    c.playerName = _playerName;
    c.laps = _laps;
    c.difficulty = _difficulty;
    c.isStreetRace = _isStreetRace;
    c.assist = _assist;
    c.playerBoostMultiplier = _playerBoostMultiplier;
    if (_online) c.online = [[OnlineRace alloc] initWithClient:_online.client entries:_online.entries];
    return c;
}
@end
@implementation RaceStanding
- (instancetype)initWithName:(NSString *)name
                       color:(simd_float3)color
                    isPlayer:(BOOL)isPlayer
                        time:(NSNumber *)time {
    if ((self = [super init])) {
        _name = [name copy];
        _color = color;
        _isPlayer = isPlayer;
        _time = time;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    return [[[self class] allocWithZone:zone] initWithName:_name color:_color isPlayer:_isPlayer time:_time];
}
@end
@implementation RaceResult
- (instancetype)initWithPosition:(NSInteger)position
                            time:(float)time
                         bestLap:(NSNumber *)bestLap
                        isRecord:(BOOL)isRecord
                       standings:(NSArray<RaceStanding *> *)standings {
    if ((self = [super init])) {
        _position = position;
        _time = time;
        _bestLap = bestLap;
        _isRecord = isRecord;
        _standings = [[NSArray alloc] initWithArray:standings copyItems:YES];
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    return [[[self class] allocWithZone:zone] initWithPosition:_position
                                                          time:_time
                                                       bestLap:_bestLap
                                                      isRecord:_isRecord
                                                     standings:_standings];
}
@end
@interface RaceEvent ()
@property(nonatomic) RaceEventKind kind;
@property(nonatomic) NSInteger countdown, lapsLeft;
@property(nonatomic) float strength, time;
@property(nonatomic) BOOL best;
@property(nonatomic, strong) RaceResult *result;
@end
@implementation RaceEvent
+ (instancetype)countdown:(NSInteger)value {
    RaceEvent *e = [self new];
    e.kind = RaceEventKindCountdown;
    e.countdown = value;
    return e;
}
+ (instancetype)collision:(float)strength {
    RaceEvent *e = [self new];
    e.kind = RaceEventKindCollision;
    e.strength = strength;
    return e;
}
+ (instancetype)hardLanding:(float)strength {
    RaceEvent *e = [self new];
    e.kind = RaceEventKindHardLanding;
    e.strength = strength;
    return e;
}
+ (instancetype)boost {
    RaceEvent *e = [self new];
    e.kind = RaceEventKindBoost;
    return e;
}
+ (instancetype)lapTime:(float)time best:(BOOL)best lapsLeft:(NSInteger)lapsLeft {
    RaceEvent *e = [self new];
    e.kind = RaceEventKindLap;
    e.time = time;
    e.best = best;
    e.lapsLeft = lapsLeft;
    return e;
}
+ (instancetype)finished:(RaceResult *)result {
    RaceEvent *e = [self new];
    e.kind = RaceEventKindFinished;
    e.result = [result copy];
    return e;
}
@end
@implementation HUDState
- (instancetype)init {
    if ((self = [super init])) {
        _lap = 1;
        _laps = 3;
        _position = 1;
        _count = 1;
        _dots = NSData.data;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    HUDState *s = [[[self class] allocWithZone:zone] init];
    s.speedKMH = _speedKMH;
    s.skidding = _skidding;
    s.raceTime = _raceTime;
    s.lapTime = _lapTime;
    s.lap = _lap;
    s.laps = _laps;
    s.position = _position;
    s.count = _count;
    s.engineRunning = _engineRunning;
    s.boosting = _boosting;
    s.racing = _racing;
    s.bestLap = _bestLap;
    s.dots = _dots;
    return s;
}
@end
NSNumber *RecordsBestLapFor(TrackDefinition *definition) {
    float value = [NSUserDefaults.standardUserDefaults
        floatForKey:[NSString stringWithFormat:@"bestLap.%llu", definition.seed]];
    return value > 0 ? @(value) : nil;
}
void RecordsSetBestLap(float time, TrackDefinition *definition) {
    [NSUserDefaults.standardUserDefaults
        setFloat:time
          forKey:[NSString stringWithFormat:@"bestLap.%llu", definition.seed]];
}
NSString *GameSceneDebugDriverString(GameSceneDebugDriver driver) {
    return @[ @"rival", @"handsoff", @"casual", @"filming" ][driver];
}
BOOL GameSceneDebugDriverFromString(NSString *string, GameSceneDebugDriver *driver) {
    NSUInteger index = [@[ @"rival", @"handsoff", @"casual", @"filming" ] indexOfObject:string];
    if (index == NSNotFound) return NO;
    if (driver) *driver = index;
    return YES;
}

// NSValue cannot encode SIMD vectors directly; this layout preserves their padded bytes.
_Static_assert(sizeof(NetCarState) == 64, "NetCarState boxing layout changed");

typedef NS_ENUM(NSInteger, RacePhase) { RaceCountdown, RaceRacing, RaceFinished };
static UIColor *SceneColor(simd_float3 c) {
    return [UIColor colorWithRed:c.x green:c.y blue:c.z alpha:1];
}
// Chase framing is independent of car geometry and track width.
static const float ChaseBehind = 5.7f, ChaseHeight = 1.98f, ChaseBaseFOV = 74;
@implementation GameScene {
    NSMutableArray<SCNNode *> *_contactShadows;
    NSArray<NSString *> *_names;
    NSArray<NSNumber *> *_carIDs, *_remote;
    NSMutableArray<NSNumber *> *_lapsDone, *_laneTimers;
    NSData *_sections;
    id<TrackCourseRenderer> _course;
    SplitMix64 _rng;
    NSInteger _lastTick;
    SCNCamera *_camera;
#if ARCLINE_LIVE_CAPTURE
    TrackRecordingCamera _captureCamera;
    BOOL _captureCameraStarted;
    float _captureStart;
#endif
    RaceCountdownDisplay *_countdownDisplay;
    simd_float3 _cameraForward;
    BOOL _hasCameraForward;
    float _cameraLead, _cameraFOV;
    CarInput _driverInput;
    BOOL _autoDrive;
    float _demoDistance, _demoSpeed;
    NSMutableArray<NSNumber *> *_steerHistory;
    float _telemetryTime, _telemetryScrape;
    NSInteger _telemetryHits;
    RacePhase _phase;
    float _countdown, _raceTime;
    NSTimeInterval _lastTime;
    BOOL _hasLastTime, _didProbePhysics;
    NSMutableDictionary<NSNumber *, NSString *> *_groundIssues;
    NSLock *_lock;
    HUDState *_hudState;
    NSMutableArray<RaceEvent *> *_events;
}
- (instancetype)initWithDefinition:(TrackDefinition *)definition audio:(BOOL)audio {
    return [self initWithConfig:[[RaceConfig alloc] initWithDefinition:definition carIndex:0]];
}
- (instancetype)initWithConfig:(RaceConfig *)config {
    return [self initWithConfig:config commandQueue:nil];
}
- (instancetype)initWithConfig:(RaceConfig *)config commandQueue:(id<MTLCommandQueue>)queue {
    if ((self = [super init])) {
        _config = [config copy];
        _scene = [SCNScene scene];
        _track = [[TrackPath alloc] initWithDefinition:_config.definition spacing:2];
        _rng = SplitMix64Make(4242);
        _cameraFOV = ChaseBaseFOV;
#if ARCLINE_LIVE_CAPTURE
        NSUserDefaults *capture = NSUserDefaults.standardUserDefaults;
        NSString *angle = [capture stringForKey:@"captureAngle"];
        NSUInteger index = [@[ @"chase", @"left", @"right", @"trackside", @"drone" ] indexOfObject:angle ?: @"chase"];
        _captureCamera = index == NSNotFound ? TrackCameraChase : (TrackRecordingCamera)index;
        _captureStart = [capture floatForKey:@"captureStart"];
#endif
        _demoSpeed = 30;
        _driverInput = CarInputMake(0, 0, 0, NO);
        _lock = [NSLock new];
        _events = [NSMutableArray array];
        _steerHistory = [NSMutableArray array];
        _groundIssues = [NSMutableDictionary dictionary];
        _contactShadows = [NSMutableArray array];
        [SCNTransaction begin];
        [SCNTransaction setDisableActions:YES];
        [self buildScene:queue];
        [self restart];
        [SCNTransaction commit];
        [SCNTransaction flush];
    }
    return self;
}
- (Car *)player {
    return _cars[0];
}
- (CarInput)controls {
    [_lock lock];
    CarInput input = _driverInput;
    [_lock unlock];
    return input;
}
- (void)setControls:(CarInput)input {
    [_lock lock];
    _driverInput = input;
    [_lock unlock];
}
- (HUDState *)hud {
    [_lock lock];
    HUDState *state = [_hudState copy];
    [_lock unlock];
    return state;
}
- (NSArray<RaceEvent *> *)drainEvents {
    [_lock lock];
    NSArray *events = [_events copy];
    [_events removeAllObjects];
    [_lock unlock];
    return events;
}
- (void)emit:(RaceEvent *)event {
    if (event.kind == RaceEventKindCountdown) [_countdownDisplay showTick:event.countdown];
    [_lock lock];
    [_events addObject:event];
    [_lock unlock];
}
- (BOOL)autoDrive {
    return _autoDrive;
}
- (void)setStartPhase:(RacePhase)phase {
    _phase = phase;
    SCNMaterial *lights = [(id<TrackWorldRenderer>)_worldScene.renderer startSignal];
    if (lights) lights.multiply.contents = phase == RaceRacing ? [UIColor colorWithRed:.10 green:1 blue:.32 alpha:1]
                                                             : [UIColor colorWithRed:1 green:.09 blue:.04 alpha:1];
}
- (void)setAutoDrive:(BOOL)value {
    _autoDrive = value;
    if (!value) return;
    [self setStartPhase:RaceRacing];
    [_countdownDisplay clear];
    [self.player setDemo:YES];
    for (NSUInteger i = 1; i < _cars.count; i++) _cars[i].node.hidden = YES;
}
- (void)buildScene:(id<MTLCommandQueue>)queue {
    TrackTheme theme = _track.definition.theme;
    if (_config.isStreetRace) theme = TrackThemeStreetNight(theme);
    UIImage *sky = [ProceduralTextures skyTheme:theme seed:_track.definition.seed];
    _worldScene = [[WorldScene alloc] initWithParent:_scene.rootNode device:queue.device];
    _worldScene.commandQueue = queue;
    _course = queue ? TrackMetalWorld(_track, theme, sky, queue, _scene.rootNode) : nil;
    _worldScene.supportsWorldPass = _course != nil;
    if (!_course) {
        _scene.background.contents = sky;
        _scene.background.wrapT = SCNWrapModeMirror;
    }
    UIImage *reflections = [ProceduralTextures raceReflections:theme];
    _scene.lightingEnvironment.contents = reflections;
    _scene.lightingEnvironment.intensity = theme.environment * .85;
    _scene.fogStartDistance = theme.fogStart * .36;
    _scene.fogEndDistance = theme.fogEnd * .55;
    _scene.fogDensityExponent = 1.08;
    _scene.wantsScreenSpaceReflection = !_course;
    _scene.screenSpaceReflectionSampleCount = 12;
    _scene.screenSpaceReflectionMaximumDistance = 32;
    _scene.screenSpaceReflectionStride = 3;
    _scene.fogColor = SceneColor(theme.skyHorizon);
    [self addLighting:theme];
    _worldScene.renderer = (id<WorldRenderer>)_course ?: [[RaceTrackWorld alloc] initWithTrack:_track];
    [_scene.rootNode addChildNode:[TrackMeshBuilder collisionNodeForPath:_track
                                                               category:PhysicsCategoryTrack
                                                           collidesWith:PhysicsCategoryCar]];
    _sections = TrackSectionsPlan(_track);
    NSMutableArray *cars = [NSMutableArray array], *names = [NSMutableArray array],
                   *ids = [NSMutableArray array], *remote = [NSMutableArray array];
    if (_config.online) {
        for (OnlineRaceEntry *entry in _config.online.entries) {
            [cars addObject:[[Car alloc] initWithDesign:entry.design]];
            [names addObject:entry.name];
            [ids addObject:@(entry.id)];
            [remote addObject:@(entry.remote)];
        }
    } else {
        [cars addObject:[[Car alloc] initWithDesign:_config.player]];
        [names addObject:_config.playerName];
        [remote addObject:@NO];
        for (Entrant *entry in _config.rivals) {
            [cars addObject:[[Car alloc] initWithDesign:entry.design]];
            [names addObject:entry.name];
            [remote addObject:@NO];
        }
    }
    _cars = [cars copy];
    _names = [names copy];
    _carIDs = [ids copy];
    _remote = [remote copy];
    for (NSUInteger i = 0; i < _cars.count; i++) {
        Car *car = _cars[i];
        [CarMesh setReflections:reflections gain:theme.environment on:car.node];
        [_scene.rootNode addChildNode:car.node];
        [car installIn:_scene.physicsWorld];
        if (_course) [_course registerHull:car.shadowHull node:car.node];
        if (_remote[i].boolValue) [car setRemote];
    }
    self.player.node.physicsBody.contactTestBitMask = PhysicsCategoryCar | PhysicsCategoryTrack;
    _scene.physicsWorld.contactDelegate = self;
    for (Car *car in _cars) {
        if (_config.isStreetRace) [car installHeadlights];
        SCNNode *shadow = [self makeContactShadow:car.design];
        [_scene.rootNode addChildNode:shadow];
        [_contactShadows addObject:shadow];
    }
    [self setupCamera];
}
- (void)restart {
    [_lock lock];
    [_events removeAllObjects];
    [_lock unlock];
    if (_course) {
        // Use a separate draw so weather never changes rival driving or physics.
        uint64_t seed = _config.online ? _config.online.client.raceSeed : arc4random();
        float rain = TrackRainIntensity(seed);
        if (!_config.online) {
            NSString *weather = [NSUserDefaults.standardUserDefaults stringForKey:@"raceWeather"];
            if ([weather isEqualToString:@"dry"]) rain = 0;
            if ([weather isEqualToString:@"rain"]) rain = 1;
        }
        [_course beginRaceWithRain:rain];
    }
    NSUInteger count = _cars.count;
    static const float paces[] = {.9, .95, 1}, skills[] = {.6, .78, 1};
    BOOL filming = self.debugDriver && self.debugDriver.integerValue == GameSceneDebugDriverFilming;
    NSInteger difficulty = MIN(MAX(_config.difficulty, 0), 2);
    NSArray *order = [_carIDs sortedArrayUsingSelector:@selector(compare:)];
    for (NSUInteger i = 0; i < count; i++) {
        Car *car = _cars[i];
        NSInteger slot = i == 0 ? count - 1 : i - 1;
        if (order.count) {
            NSUInteger n = [order indexOfObject:_carIDs[i]];
            slot = n == NSNotFound ? i : n;
        }
        // Stagger the slots across the two lane centers, even when the deck is narrower.
        float progress = -(10 + 7 * (float)slot);
        PathSample grid = [_track frameAt:progress];
        float lane = (slot % 2 == 0 ? -0.5f : 0.5f) * grid.halfWidth;
        [car placeProgress:progress lateral:lane on:_track];
        car.lane = lane;
        car.pace = filming && i > 0 ? .87f - .012f * (i - 1) : i == 0 ? 1 : paces[difficulty] - .012f * (i - 1);
        car.skill = filming || i == 0 ? 1 : skills[difficulty];
    }
    _lapsDone = [NSMutableArray array];
    _laneTimers = [NSMutableArray array];
    for (NSUInteger i = 0; i < count; i++) {
        [_lapsDone addObject:@0];
        [_laneTimers addObject:@(3 + i * 1.7f)];
    }
    _raceTime = 0;
#if ARCLINE_LIVE_CAPTURE
    _captureCameraStarted = NO;
#endif
    [_steerHistory removeAllObjects];
    _hasCameraForward = NO;
    _cameraLead = 0;
    _lastTick = 0;
    [self setStartPhase:_autoDrive ? RaceRacing : RaceCountdown];
    _countdown = 3.6;
    [_countdownDisplay clear];
    _didProbePhysics = NO;
    [_groundIssues removeAllObjects];
    [self publishHUD];
}
- (void)addLighting:(TrackTheme)theme {
    SCNLight *sun = [SCNLight light];
    sun.type = SCNLightTypeDirectional;
    sun.color = SceneColor(theme.sunColor);
    sun.intensity = theme.sunIntensity;
    sun.castsShadow = !_worldScene.supportsWorldPass;
    sun.shadowMode = SCNShadowModeForward;
    sun.shadowSampleCount = _config.isStreetRace ? 8 : 2;
    sun.shadowRadius = 1.5;
    sun.shadowMapSize = CGSizeMake(2048, 2048);
    sun.shadowCascadeCount = 4;
    sun.shadowCascadeSplittingFactor = .8;
    sun.automaticallyAdjustsShadowProjection = YES;
    sun.maximumShadowDistance = _config.isStreetRace ? 110 : 200;
    sun.shadowColor = [UIColor colorWithWhite:0 alpha:_config.isStreetRace ? .85 : .69];
    SCNNode *node = [SCNNode node];
    node.light = sun;
    node.eulerAngles = SCNVector3Make(theme.sunAngles.x, theme.sunAngles.y, 0);
    [_scene.rootNode addChildNode:node];
    SCNLight *ambient = [SCNLight light];
    ambient.type = SCNLightTypeAmbient;
    ambient.color = SceneColor(simd_mix(theme.skyHorizon, (simd_float3){1, 1, 1}, (simd_float3){.4, .4, .4}));
    ambient.intensity = theme.ambient * .27;
    node = [SCNNode node];
    node.light = ambient;
    [_scene.rootNode addChildNode:node];
}
- (void)setActive:(BOOL)active {
    _scene.paused = !active;
    _hasLastTime = NO;
}
- (void)setupCamera {
    _camera = [SCNCamera camera];
    _camera.projectionDirection = SCNCameraProjectionDirectionHorizontal;
    _camera.fieldOfView = _cameraFOV;
    _camera.zFar = 2400;
    _camera.zNear = .5;
    // SceneKit HDR owns a private depth target and would drop the native world.
    _camera.wantsHDR = !_worldScene.supportsWorldPass;
    _camera.wantsExposureAdaptation = NO;
    _camera.motionBlurIntensity = 0;
    _camera.bloomIntensity = .7;
    _camera.bloomThreshold = 1;
    _camera.bloomBlurRadius = 12;
    _cameraNode = [SCNNode node];
    _cameraNode.camera = _camera;
    [_scene.rootNode addChildNode:_cameraNode];
    _countdownDisplay = [[RaceCountdownDisplay alloc] initWithCameraNode:_cameraNode];
}
- (void)renderer:(id<SCNSceneRenderer>)renderer updateAtTime:(NSTimeInterval)time {
    if (!_hasLastTime) {
        _hasLastTime = YES;
        _lastTime = time;
        [self updateCamera:0];
        return;
    }
    float dt = fminf(time - _lastTime, 1.f / 30);
    _lastTime = time;
    [self advanceFrame:dt];
}
// Live races use the engine clock. Only the offline recorder supplies absolute times.
- (void)advanceFrame:(float)dt {
    if (_scene.paused || dt <= 0) return;
    dt = fminf(dt, 1.f / 30);
    [_countdownDisplay advance:dt];
    if (_config.online) {
        [self updateOnline:_config.online.client dt:dt];
        [self updateCamera:dt];
        [self publishHUD];
        return;
    }
    if (_autoDrive) {
        [self updateDemo:dt];
        [self updateCamera:dt];
        [self publishHUD];
        return;
    }
    if (_phase == RaceCountdown) {
        float now = _countdown - dt;
        for (Car *car in _cars) [car stepDt:dt input:CarInputDefault() track:_track hold:YES wallGuard:0];
        if ((int)ceilf(now) != (int)ceilf(_countdown) && now > 0 && now <= 3)
            [self emit:[RaceEvent countdown:(NSInteger)ceilf(now)]];
        if (now <= 0) {
            [self setStartPhase:RaceRacing];
            [self emit:[RaceEvent countdown:0]];
        } else
            _countdown = now;
    } else {
        _raceTime += dt;
        [self stepCars:dt];
    }
    [self updateCamera:dt];
    [self publishHUD];
    if (self.debugDriver) [self printTelemetry:dt];
}
- (void)renderer:(id<SCNSceneRenderer>)renderer didSimulatePhysicsAtTime:(NSTimeInterval)time {
    [_worldScene updateForCamera:_cameraNode viewport:[renderer currentViewport].size time:time];
    [_worldScene bakeWithQueue:renderer.commandQueue];
    if (!_autoDrive) {
        for (NSUInteger i = 0; i < _cars.count; i++)
            if (!_remote[i].boolValue) {
                Car *car = _cars[i];
                simd_float3 position = RacePhysicsDiagnosticsEnabled()
                                           ? car.node.presentationNode.simdWorldPosition
                                           : (simd_float3){0, 0, 0};
                SCNVector3 velocity = car.node.physicsBody.velocity;
                float lift = [car enforceGroundOn:_track];
                if (RacePhysicsDiagnosticsEnabled())
                    [self probeGround:car index:i position:position velocity:velocity lift:lift];
            }
        _didProbePhysics = YES;
    }
    for (NSUInteger i = 0; i < _contactShadows.count; i++) {
        Car *car = _cars[i];
        SCNNode *shadow = _contactShadows[i], *pose = car.node.presentationNode;
        simd_float3 position = pose.simdWorldPosition;
        PathSample near = [_track frameAt:car.s];
        PathSample frame = [_track frameAt:car.s + simd_dot(position - near.position, near.forward)];
        simd_float3 offset = position - frame.position;
        float height = simd_dot(offset, frame.up), lateral = simd_dot(offset, frame.right),
              contact = fminf(1, fmaxf(0, (1.7f - height) / 1.1f));
        BOOL offDeck = height < -.5f || fabsf(lateral) > frame.halfWidth + .4f;
        shadow.hidden = car.node.hidden || offDeck || contact == 0;
        if (shadow.hidden) continue;
        simd_float3 nose = simd_act(pose.simdWorldOrientation, (simd_float3){0, 0, -1});
        float heading = atan2f(simd_dot(nose, frame.right), simd_dot(nose, frame.forward));
        simd_float3x3 matrix = {frame.right, frame.up, -frame.forward};
        simd_quatf deck = simd_quaternion(matrix);
        shadow.simdOrientation = simd_mul(deck, simd_quaternion(-heading, (simd_float3){0, 1, 0}));
        shadow.simdPosition = position - frame.up * (height - .055f);
        shadow.opacity = contact;
    }
}
- (void)probeGround:(Car *)car
              index:(NSUInteger)i
           position:(simd_float3)position
           velocity:(SCNVector3)velocity
               lift:(float)lift {
    float clearance = 0;
    simd_float3 normal = {0, 0, 0};
    BOOL hasSurface = [_track groundAt:position near:car.s clearance:&clearance normal:&normal];
    PathSample frame = [_track frameAt:car.s];
    float height = simd_dot(position - frame.position, frame.up);
    NSString *issue = lift > .1f                    ? @"ground lift"
                      : !hasSurface && height < .3f ? @"ground lookup missed"
                                                    : nil;
    NSString *previous = _groundIssues[@(i)];
    _groundIssues[@(i)] = issue;
    if (_didProbePhysics && (!issue || [issue isEqual:previous])) return;
    float deckY = hasSurface ? position.y - clearance / normal.y : frame.position.y;
    NSArray<SCNHitTestResult *> *hits = [_scene.physicsWorld
        rayTestWithSegmentFromPoint:SCNVector3Make(position.x, deckY + 2, position.z)
                            toPoint:SCNVector3Make(position.x, deckY - 2, position.z)
                            options:@{SCNPhysicsTestCollisionBitMaskKey : @(PhysicsCategoryTrack)}];
    BOOL hit = NO;
    for (SCNHitTestResult *result in hits)
        if ([result.node.name isEqualToString:@"trackMesh"]) {
            hit = YES;
            break;
        }
    NSInteger identifier = _carIDs.count ? [_carIDs[i] integerValue] : i;
    NSString *mode = _config.online ? (_config.online.client.isHost ? @"host" : @"guest") : @"local";
    NSLog(@"[race-physics] %@ track=%@ seed=%llu car=%ld %@ rayHit=%d deck=%d pos=(%g,%g,%g) s=%g lift=%g "
          @"velocity=(%g,%g,%g)",
          mode, _track.definition.name, _track.definition.seed, (long)identifier,
          issue ?: @"first physics frame", hit, hasSurface, position.x, position.y, position.z, car.s, lift,
          velocity.x, velocity.y, velocity.z);
}
- (void)updateOnline:(RaceClient *)client dt:(float)dt {
    double now = client.serverTime;
    NetPhase phase = client.phase;
    if (phase.kind == NetPhaseKindLobby || phase.kind == NetPhaseKindLoading ||
        phase.kind == NetPhaseKindCountdown) {
        for (NSUInteger i = 0; i < _cars.count; i++)
            if (!_remote[i].boolValue)
                [_cars[i] stepDt:dt input:CarInputDefault() track:_track hold:YES wallGuard:0];
        if (phase.kind == NetPhaseKindCountdown) {
            NSInteger tick = ceil(phase.time - now);
            if (tick != _lastTick && tick > 0 && tick <= 3) [self emit:[RaceEvent countdown:tick]];
            _lastTick = tick;
        }
    } else if (phase.kind == NetPhaseKindRacing) {
        if (_phase == RaceCountdown) {
            [self setStartPhase:RaceRacing];
            [self emit:[RaceEvent countdown:0]];
        }
        _raceTime = now - phase.time;
        [self stepCars:dt];
    } else if (phase.kind == NetPhaseKindResults) {
        _raceTime += dt;
        [self stepCars:dt];
    }
    NSDictionary *samples = [client remoteSamplesAt:nil], *finished = client.finishTimes;
    NSMutableDictionary *mine = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < _cars.count; i++) {
        Car *car = _cars[i];
        NSNumber *identifier = _carIDs[i];
        if (_remote[i].boolValue) {
            NSValue *boxed = samples[identifier];
            if (boxed) {
                RemoteCarSample sample;
                [boxed getValue:&sample size:sizeof sample];
                BOOL first = car.node.hidden;
                [car applyRemote:sample track:_track dt:dt];
                if (RacePhysicsDiagnosticsEnabled() && first)
                    NSLog(@"[race-physics] remote active car=%@ pos=(%g,%g,%g)", identifier,
                          car.worldPosition.x, car.worldPosition.y, car.worldPosition.z);
            } else if (!car.node.hidden) {
                [car setRemote];
                if (RacePhysicsDiagnosticsEnabled())
                    NSLog(@"[race-physics] remote inactive car=%@", identifier);
            }
            car.finishTime = finished[identifier];
        } else {
            NetCarState state = car.netState;
            mine[identifier] = [NSValue valueWithBytes:&state objCType:"{NetCarState=[4f][4f][4f]ffB[7c]}"];
        }
    }
    [client sendStates:mine];
}
- (void)updateDemo:(float)dt {
    float tightest = 0;
    for (float k = 0; k < 200; k += 4)
        tightest = fmaxf(tightest, fabsf([_track frameAt:_demoDistance + k].curvature));
    float target = fminf(self.player.design.spec.topSpeed, sqrtf(34 / fmaxf(tightest, 1e-4f)));
    _demoSpeed += fmaxf(-34 * dt, fminf(16 * dt, target - _demoSpeed));
    _demoDistance += _demoSpeed * dt;
    [self.player glideTo:_demoDistance speed:_demoSpeed track:_track];
}
- (void)physicsWorld:(SCNPhysicsWorld *)world didBeginContact:(SCNPhysicsContact *)contact {
    if (_phase != RaceRacing || _autoDrive || self.player.finishTime) return;
    Car *player = self.player;
    if (contact.nodeA != player.node && contact.nodeB != player.node) return;
    float impact = contact.collisionImpulse / CarMass;
    if (impact <= 1) return;
    SCNNode *other = contact.nodeA == player.node ? contact.nodeB : contact.nodeA;
    if (other.physicsBody.categoryBitMask == PhysicsCategoryTrack) {
        SCNVector3 n = contact.contactNormal;
        if (fabsf(simd_dot((simd_float3){n.x, n.y, n.z}, [_track frameAt:player.s].right)) <= .7f) return;
    }
    [self emit:[RaceEvent collision:impact]];
}
- (void)stepCars:(float)dt {
    float length = _track.totalLength;
    BOOL playerFinished = self.player.finishTime != nil;
    const TrackSection *sections = _sections.bytes;
    NSUInteger sectionCount = _sections.length / sizeof(TrackSection);
    BOOL filming = self.debugDriver && self.debugDriver.integerValue == GameSceneDebugDriverFilming;
    for (NSUInteger i = 0; i < _cars.count; i++) {
        if (_remote[i].boolValue) continue;
        Car *car = _cars[i];
        BOOL human = i == 0 &&
                     (!self.debugDriver || self.debugDriver.integerValue != GameSceneDebugDriverRival) &&
                     !playerFinished;
        if (filming) {
            [car stepDt:dt input:[RivalDriver filmingInputFor:car track:_track] track:_track hold:NO wallGuard:.9f];
        } else if (human) {
            CarInput input = self.controls;
            if (self.debugDriver && self.debugDriver.integerValue == GameSceneDebugDriverHandsOff)
                input = CarInputDefault();
            if (self.debugDriver && self.debugDriver.integerValue == GameSceneDebugDriverCasual) {
                [_steerHistory addObject:@([RivalDriver inputFor:car track:_track].steer)];
                if (_steerHistory.count > 15) [_steerHistory removeObjectAtIndex:0];
                input = CarInputMake(_steerHistory[0].floatValue, 0, 1, NO);
            }
            if (_config.assist && !input.handbrake) {
                float limit = [RivalDriver cornerSpeedFor:car track:_track grip:62];
                if (car.speed > limit) input.throttle = 0;
                if (car.speed > limit + 5) input.brake = fmaxf(input.brake, .7f);
            }
            [car stepDt:dt input:input track:_track hold:NO wallGuard:_config.assist ? 1 : 0];
        } else {
            [self updateRival:i dt:dt];
            [car stepDt:dt input:[RivalDriver inputFor:car track:_track] track:_track hold:NO wallGuard:0];
        }
        NSInteger section = (NSInteger)(car.s / _track.step) / TrackPathSectionSamples;
        if (sectionCount && sections[(NSUInteger)section % sectionCount].deck == DeckPatternBoost &&
            fabsf(car.d) < .44f * [_track frameAt:car.s].halfWidth)
            [car giveBoostMultiplier:i == 0 && !_config.online ? _config.playerBoostMultiplier : 1];
        if (i == 0 && !playerFinished) {
            if (car.pendingHit > 0) {
                [self emit:[RaceEvent collision:car.pendingHit]];
                [self spark:car];
                _telemetryHits++;
            }
            if (car.landingSpeed > 0) [self emit:[RaceEvent hardLanding:car.landingSpeed]];
            if (car.pendingBoost) [self emit:[RaceEvent boost]];
            if (car.scraping) _telemetryScrape += dt;
        }
        car.pendingHit = 0;
        car.pendingBoost = NO;
        NSInteger done = floorf(car.progress / length);
        if (done > _lapsDone[i].integerValue && !car.finishTime) {
            _lapsDone[i] = @(done);
            float lapTime = _raceTime - car.lapStart;
            car.lapStart = _raceTime;
            car.lastLap = @(lapTime);
            BOOL best = !car.bestLap || lapTime < car.bestLap.floatValue;
            if (best) car.bestLap = @(lapTime);
            if (done >= _config.laps) {
                car.finishTime = @(_raceTime);
                car.pace = .55f;
                if (_config.online)
                    [_config.online.client reportFinishCarID:_carIDs[i].unsignedCharValue time:_raceTime];
            }
            if (i == 0) {
                [self emit:[RaceEvent lapTime:lapTime best:best lapsLeft:_config.laps - done]];
                if (car.finishTime) [self finishRace];
            }
        }
    }
}
- (void)updateRival:(NSUInteger)i dt:(float)dt {
    Car *car = _cars[i];
    float length = _track.totalLength;
    float timer = _laneTimers[i].floatValue - dt;
    if (timer <= 0) {
        timer = SplitMix64Float(&_rng, 4, 9);
        car.lane = SplitMix64Float(&_rng, -3.5, 3.5);
    }
    _laneTimers[i] = @(timer);
    float wanted = 0;
    for (Car *other in _cars)
        if (other != car) {
            float gap = other.s - car.s;
            if (gap < -length / 2) gap += length;
            if (gap > 0 && gap < 34 && fabsf(other.d - car.d) < 3.4 && other.speed < car.speed + 2)
                wanted = other.d > car.d ? -3.4f : 3.4f;
        }
    car.avoid += (wanted - car.avoid) * fminf(1, 2.5f * dt);
    if (i == 0 || car.finishTime) return;
    static const float paces[] = {.9, .95, 1};
    float base = paces[MIN(MAX(_config.difficulty, 0), 2)] - .012f * (i - 1);
    float lead = car.progress - self.player.progress;
    float band = fmaxf(-.035f, fminf(.035f, -lead / 4000));
    car.pace += (base + band - car.pace) * fminf(1, dt);
}
- (NSArray<Car *> *)ranking {
    return [_cars sortedArrayUsingComparator:^NSComparisonResult(Car *a, Car *b) {
        if (a.finishTime && b.finishTime) return [a.finishTime compare:b.finishTime];
        if (a.finishTime) return NSOrderedAscending;
        if (b.finishTime) return NSOrderedDescending;
        return a.progress > b.progress   ? NSOrderedAscending
               : a.progress < b.progress ? NSOrderedDescending
                                         : NSOrderedSame;
    }];
}
- (void)finishRace {
    _phase = RaceFinished;
    NSArray<Car *> *order = [self ranking];
    NSInteger position = [order indexOfObjectIdenticalTo:self.player] + 1;
    BOOL record = NO;
    if (!self.debugDriver && self.player.bestLap) {
        NSNumber *previous = RecordsBestLapFor(_config.definition);
        if (!previous || self.player.bestLap.floatValue < previous.floatValue) {
            RecordsSetBestLap(self.player.bestLap.floatValue, _config.definition);
            record = YES;
        }
    }
    NSMutableArray *standings = [NSMutableArray array];
    for (Car *car in order) {
        NSUInteger i = [_cars indexOfObjectIdenticalTo:car];
        [standings addObject:[[RaceStanding alloc] initWithName:_names[i]
                                                          color:car.design.primary
                                                       isPlayer:car == self.player
                                                           time:car.finishTime]];
    }
    [self emit:[RaceEvent finished:[[RaceResult alloc] initWithPosition:position
                                                                   time:_raceTime
                                                                bestLap:self.player.bestLap
                                                               isRecord:record
                                                              standings:standings]]];
}
- (void)publishHUD {
    HUDState *state = [HUDState new];
    Car *player = self.player;
    NSArray *order = [self ranking];
    state.speedKMH = player.speed * 3.6f;
    state.engineRunning = !player.finishTime;
    float slip = fabsf(player.lateralSpeed - player.speed * sinf(player.heading));
    state.skidding = state.engineRunning ? fminf(1, fmaxf(player.lockedWheelSkid, (slip - 3) / 10)) : 0;
    state.laps = _config.laps;
    state.lap = MIN(_config.laps, MAX(1, _lapsDone.firstObject.integerValue + 1));
    state.position = [order indexOfObjectIdenticalTo:player] + 1;
    state.count = _cars.count;
    state.raceTime = player.finishTime ? player.finishTime.floatValue : _raceTime;
    state.lapTime = _raceTime - player.lapStart;
    state.bestLap = player.bestLap;
    state.boosting = player.boost > 0;
    state.racing = _phase == RaceRacing;
    NSMutableData *dots = [NSMutableData data];
    for (Car *car in _cars.reverseObjectEnumerator) {
        HUDDot dot = {[_track minimapPositionFor:car.worldPosition], car.design.primary, car == player};
        [dots appendBytes:&dot length:sizeof dot];
    }
    state.dots = dots;
    [_lock lock];
    _hudState = state;
    [_lock unlock];
}
- (SCNNode *)makeContactShadow:(CarDesign *)design {
    static SCNMaterial *material;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
        format.scale = 1;
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(64, 64)
                                                                                   format:format];
        UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
            NSArray *colors = @[
                (id)[UIColor colorWithWhite:0 alpha:.88].CGColor,
                (id)[UIColor colorWithWhite:0 alpha:.61].CGColor, (id)UIColor.clearColor.CGColor
            ];
            CGFloat locations[] = {0, .64, 1};
            CGGradientRef gradient =
                CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, locations);
            CGContextDrawRadialGradient(ctx.CGContext, gradient, CGPointMake(32, 32), 0, CGPointMake(32, 32),
                                        32, 0);
            CGGradientRelease(gradient);
            CGColorSpaceRelease(space);
        }];
        material = [SCNMaterial material];
        material.lightingModelName = SCNLightingModelConstant;
        material.diffuse.contents = image;
        material.writesToDepthBuffer = NO;
    });
    SCNPlane *plane = [SCNPlane planeWithWidth:design.halfWidth * 2 + .92
                                        height:design.frontCollisionExtent + design.rearCollisionExtent + .65];
    plane.firstMaterial = material;
    SCNNode *footprint = [SCNNode nodeWithGeometry:plane];
    footprint.castsShadow = NO;
    footprint.eulerAngles = SCNVector3Make(-M_PI_2, 0, 0);
    footprint.position = SCNVector3Make(0, 0, (design.rearCollisionExtent - design.frontCollisionExtent) / 2);
    SCNNode *shadow = [SCNNode node];
    shadow.hidden = YES;
    [shadow addChildNode:footprint];
    return shadow;
}
- (void)spark:(Car *)car {
    static UIImage *image;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(8, 8)];
        image = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [UIColor.whiteColor setFill];
            CGContextFillEllipseInRect(ctx.CGContext, CGRectMake(0, 0, 8, 8));
        }];
    });
    SCNParticleSystem *system = [SCNParticleSystem particleSystem];
    system.particleImage = image;
    system.birthRate = 220;
    system.emissionDuration = .08;
    system.loops = NO;
    system.particleLifeSpan = .3;
    system.particleVelocity = 9;
    system.particleVelocityVariation = 8;
    system.spreadingAngle = 70;
    system.particleSize = .03;
    system.particleSizeVariation = .015;
    system.particleColor = [UIColor colorWithRed:1 green:.7 blue:.25 alpha:1];
    system.blendMode = SCNParticleBlendModeAdditive;
    system.affectedByGravity = YES;
    system.lightingEnabled = NO;
    PathSample frame = [_track frameAt:car.s];
    SCNNode *emitter = [SCNNode node];
    emitter.simdPosition =
        car.worldPosition + frame.right * (car.d > 0 ? car.design.halfWidth : -car.design.halfWidth);
    [emitter addParticleSystem:system];
    [_scene.rootNode addChildNode:emitter];
    [emitter
        runAction:[SCNAction sequence:@[ [SCNAction waitForDuration:1], [SCNAction removeFromParentNode] ]]];
}
- (void)updateCamera:(float)dt {
    [_course advanceRain:dt track:_track sections:_sections.bytes distance:self.player.s];
#if ARCLINE_LIVE_CAPTURE
    if (_captureCamera != TrackCameraChase && _phase == RaceRacing && _raceTime >= _captureStart) {
        FollowBroadcast(_cameraNode, self, _captureCamera, !_captureCameraStarted);
        _captureCameraStarted = YES;
        _camera.fieldOfView = _captureCamera == TrackCameraDrone ? 68 : 61;
        return;
    }
#endif
    Car *car = self.player;
    PathSample frame = [_track frameAt:car.s];
    float lead = fmaxf(-.5f, fminf(.5f, car.yawRate * .5f));
    _cameraLead += (lead - _cameraLead) * fminf(1, 3 * dt);
    simd_float3 aim = simd_act(simd_quaternion(_cameraLead, (simd_float3){0, 1, 0}), car.worldForward);
    simd_float3 forward = _hasCameraForward ? _cameraForward : car.worldForward;
    forward = simd_normalize(forward + (aim - forward) * fminf(1, 6.5f * dt));
    _cameraForward = forward;
    _hasCameraForward = YES;
    simd_float3 up = simd_normalize(simd_mix((simd_float3){0, 1, 0}, frame.up, (simd_float3){.65, .65, .65}));
    simd_float3 level = simd_normalize((simd_float3){forward.x, forward.y * .4f, forward.z});
    simd_float3 position = car.worldPosition - level * ChaseBehind + up * ChaseHeight;
    PathSample back = [_track frameAt:car.s - ChaseBehind];
    position.y = fmaxf(position.y, back.position.y + 1.6f);
    _cameraNode.simdPosition = position;
    [_cameraNode simdLookAt:car.worldPosition + forward * 3.8f - up * .35f
                         up:up
                 localFront:(simd_float3){0, 0, -1}];
    float fov = ChaseBaseFOV + fminf(car.speed, 120) * .14f + (car.boost > 0 ? 6 : 0);
    _cameraFOV += (fov - _cameraFOV) * (dt > 0 ? fminf(1, 4 * dt) : 1);
    _camera.fieldOfView = _cameraFOV;
}
- (void)printTelemetry:(float)dt {
    _telemetryTime += dt;
    if (_telemetryTime <= 2) return;
    _telemetryTime = 0;
    NSArray<Car *> *order = [self ranking];
    NSMutableArray *line = [NSMutableArray array];
    for (Car *car in order)
        [line addObject:[NSString stringWithFormat:@"%@%@ %.0fm %.0fkm/h", car == self.player ? @"*" : @"",
                                                   car.design.name, car.progress, car.speed * 3.6f]];
    NSUInteger count = 0;
    const TrackSection *sections = _sections.bytes;
    for (NSUInteger i = 0; i < _sections.length / sizeof(TrackSection); i++)
        if (sections[i].deck == DeckPatternBoost) count++;
    NSLog(@"[race] t=%.0fs P%lu %.0fm %.0fkm/h lap=%ld last=%.1fs hits=%ld scrape=%.0fs pads=%lu len=%.0fm "
          @":: %@",
          _raceTime, (unsigned long)[order indexOfObjectIdenticalTo:self.player] + 1, self.player.progress,
          self.player.speed * 3.6f, (long)_lapsDone[0].integerValue + 1, self.player.lastLap.floatValue,
          (long)_telemetryHits, _telemetryScrape, (unsigned long)count, _track.totalLength,
          [line componentsJoinedByString:@" | "]);
}
@end
