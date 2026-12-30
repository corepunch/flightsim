#import "App.h"
#import "Render.h"
#import "Common.h"
#import <os/lock.h>
#if TARGET_OS_OSX
#import "DesktopFinalSurface.h"
#endif

@implementation FrameTimings {
    os_unfair_lock _lock;
    double _last, _intervals[3600];
    NSUInteger _count, _next;
}
- (instancetype)init {
    if ((self = [super init])) _lock = OS_UNFAIR_LOCK_INIT;
    return self;
}
- (void)tick:(double)time {
    os_unfair_lock_lock(&_lock);
    if (_last > 0 && time > _last) {
        _intervals[_next] = time - _last;
        _next = (_next + 1) % 3600;
        _count = MIN(_count + 1, 3600);
    }
    _last = time;
    os_unfair_lock_unlock(&_lock);
}
- (void)report:(NSString *)name reset:(BOOL)reset {
    double intervals[3600];
    os_unfair_lock_lock(&_lock);
    NSUInteger count = _count;
    memcpy(intervals, _intervals, count * sizeof(double));
    if (reset) { _last = 0; _count = _next = 0; }
    os_unfair_lock_unlock(&_lock);
    if (!count) return;
    qsort_b(intervals, count, sizeof(double), ^int(const void *a, const void *b) {
        double left = *(const double *)a, right = *(const double *)b;
        return (left > right) - (left < right);
    });
    double total = 0;
    NSUInteger late = 0;
    for (NSUInteger i = 0; i < count; i++) { total += intervals[i]; if (intervals[i] > 0.025) late++; }
    NSLog(@"Frames %@: %.2f fps, p95 %.2f ms, max %.2f ms, %lu/%lu intervals >25 ms",
          name, count / total, intervals[(count - 1) * 95 / 100] * 1000, intervals[count - 1] * 1000,
          (unsigned long)late, (unsigned long)count);
}
@end

#if TARGET_OS_IOS || TARGET_OS_TV
@interface Host (MobileWorldFrame)
- (BOOL)drawMobileWorldAtTime:(NSTimeInterval)time;
@end
#endif

@implementation Host {
    double _lastTime;
    BOOL _worldPaused;
}

- (instancetype)initWithView:(SCNView *)view input:(Input *)input {
    if ((self = [super init])) {
        _view = view;
        _input = input;
        _hostTimings = [FrameTimings new];
        _renderTimings = [FrameTimings new];
    }
    return self;
}

- (void)applicationResignedActive {}
- (BOOL)worldPaused { return NO; }
- (void)advanceFrame:(float)dt { [self doesNotRecognizeSelector:_cmd]; }
#if TARGET_OS_IOS || TARGET_OS_TV
- (UIViewController *)rootViewController { return nil; }
- (void)applicationBecameActive {}
#endif
#if TARGET_OS_OSX
+ (int)runDedicated:(int)mission {
    NSLog(@"This game has no dedicated server");
    return EXIT_FAILURE;
}
+ (id<NSApplicationDelegate>)previewDelegate:(int)argc arguments:(const char **)argv {
    NSLog(@"This game has no campaign UI");
    return nil;
}
- (void)captureScreenshots:(id<SCNSceneRenderer>)renderer {}
- (void)prepareReplay {}
- (void)finishReplay {}
- (BOOL)readyForReplay { return _booted; }
- (SKScene *)currentOverlay { return _view.overlaySKScene; }

// MARK: - Offscreen gameplay

+ (int)renderPlay:(CGSize)size firstFrame:(int)first count:(int)count {
    if (first < 0 || count < 1 || first > 1800 || count > 1800) return 2;
    [NSApplication sharedApplication];
    Cvar *path = [Cvar get:@"cl_replay" defaultValue:@"" flags:CVAR_CHEAT help:@"Flight inputs for --render-play"];
    return StreamCapture(size, ^BOOL(CaptureSink sink) {
        GameView *view = [[GameView alloc] initWithFrame:(CGRect){.size = size}
                                                 options:@{ SCNPreferredRenderingAPIKey: @(SCNRenderingAPIMetal) }];
        Host *host = [[self alloc] initWithView:view input:[Input new]];
        if (!host) return NO;
        host->_offscreen = YES;
        [host prepareReplay];
        view.playing = NO;
        view.rendersContinuously = NO;
        view.delegate = nil;
        SCNRenderer *renderer = [SCNRenderer rendererWithDevice:view.device options:nil];
        FILE *inputs = path.string.length ? fopen(path.string.fileSystemRepresentation, "r") : NULL;
        if (path.string.length && !inputs) {
            [host finishReplay];
            return NO;
        }
        BOOL ok = [host streamPlay:renderer size:size firstFrame:first count:count inputs:inputs sink:sink];
        [host finishReplay];
        if (inputs) fclose(inputs);
        return ok;
    });
}

- (BOOL)streamPlay:(SCNRenderer *)renderer size:(CGSize)size firstFrame:(int)first count:(int)count
            inputs:(FILE *)inputs sink:(CaptureSink)sink {
    // Keep the frame clock independent of encoder speed. Loading time is
    // excluded so a cold asset cache cannot shift the pilot's first input.
    int tick = 0;
    for (int step = 0; step < (first + count) * 2 + 1800; step++) {
        @autoreleasepool {
            BOOL ready = self.readyForReplay;
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:ready ? 0.001 : 1.0 / 60]];
            if (ready && inputs) {
                int boost, fire, secondary;
                ControlState c = {.hat = -1};
                if (fscanf(inputs, "%f %f %f %f %d %d %d", &c.pitch, &c.yaw, &c.roll, &c.throttle,
                           &boost, &fire, &secondary) != 7) return NO;
                c.boost = boost != 0;
                c.fire = fire != 0;
                _replayControls = c;
                _replaying = YES;
                if (secondary) _scriptActions |= InputActionSecondary;
            }
            double now = 1 + step / 60.0;
            [self updateFrameAtTime:now];
            if (!ready) continue;
            if (tick % 2 == 0) {
                [_refresh.worldScene bakeWithQueue:renderer.commandQueue];
                if (renderer.scene != _refresh.scene) {
                    renderer.scene = _refresh.scene;
                    renderer.pointOfView = _refresh.cameraNode;
                    renderer.technique = _view.technique;
                }
                SKScene *screen = self.currentOverlay;
                if (renderer.overlaySKScene != screen) renderer.overlaySKScene = screen;
                NSImage *frame = [renderer snapshotAtTime:now withSize:size antialiasingMode:SCNAntialiasingModeNone];
                if (!frame || (tick / 2 >= first && !sink(frame))) return NO;
                if (tick / 2 + 1 == first + count) return YES;
            }
            tick++;
        }
    }
    return NO;
}
#endif

#pragma mark - Loop

- (void)renderer:(id<SCNSceneRenderer>)renderer didRenderScene:(SCNScene *)scene atTime:(NSTimeInterval)time {
    [_renderTimings tick:CACurrentMediaTime()];
}

#if TARGET_OS_IOS || TARGET_OS_TV
- (BOOL)drawMobileWorldAtTime:(NSTimeInterval)time { return NO; }

// SpriteKit calls this on the main thread before updating and drawing the
// overlay. SceneKit's lock protects only the 3D scene; it cannot serialize
// mutations of an overlay that SceneKit renders on a different queue.
- (BOOL)view:(SKView *)view shouldRenderAtTime:(NSTimeInterval)time {
    NSAssert(NSThread.isMainThread, @"The overlay frame belongs to the main thread");
    if ([self drawMobileWorldAtTime:time]) return YES;
    [SCNTransaction lock];
    [self updateFrameAtTime:time];
    [SCNTransaction unlock];
    if (_booted) [_refresh.worldScene bakeWithQueue:_view.commandQueue];
    return YES;
}
#else
// The terrain bake goes on the renderer's queue ahead of the frame.
- (void)renderer:(id<SCNSceneRenderer>)renderer updateAtTime:(NSTimeInterval)time {
    [self captureScreenshots:renderer];
    [self updateFrameAtTime:time];
    if (_booted) [_refresh.worldScene bakeWithQueue:renderer.commandQueue];
}
#endif

- (void)updateFrameAtTime:(NSTimeInterval)time {
    [_hostTimings tick:CACurrentMediaTime()];
    float dt = _lastTime > 0 ? (float)(time - _lastTime) : 1.0f / 60.0f;
    _lastTime = time;
    dt = clampf(dt, 0.0005f, 1.0f / 20.0f);
    _time += dt;
    if (!_worldPaused) _worldTime += dt;
    [self advanceFrame:dt];
    BOOL paused = self.worldPaused;
    if (_worldPaused != paused) {
        _worldPaused = paused;
        // The menu still renders while SceneKit holds actions and particle simulation.
        _refresh.scene.paused = paused;
    }
}

@end

@implementation LocalHost {
    id<LocalGameMode> _localMode;
#if TARGET_OS_OSX
    __weak DesktopControlsView *_directControls;
#endif
#if TARGET_OS_IOS || TARGET_OS_TV
    id<SceneGameMode> _sceneMode;
    __weak MobileGameSurface *_mobileSurface;
    BOOL _profilePan, _panStarted;
    double _panStart;
    NSUInteger _cameraMoves;
#endif
    BOOL _localControls;
}

- (BOOL)buildLocalMode:(Class)mode renderer:(id<SCNSceneRenderer>)renderer
                device:(id<MTLDevice>)device queue:(id<MTLCommandQueue>)queue
                  size:(CGSize)size polygon:(BOOL)polygon {
    if (renderer) {
        _refresh=[[SceneKitRefresh alloc] initWithRenderer:renderer size:size];
        [_refresh buildLocalWorld];
    } else {
        if (!device || !queue) return NO;
        _refresh=[[SceneKitRefresh alloc] initWithDevice:device size:size];
        [_refresh buildLocalWorldWithQueue:queue];
        _refresh.worldScene.supportsWorldPass=YES;
        [_refresh updateViewSize:size drawableSize:CGSizeZero];
    }
#if TARGET_OS_OSX
    if(polygon) {
        if(![mode instancesRespondToSelector:@selector(initWithPolygonRefresh:size:)])return NO;
        _localMode=[[mode alloc] initWithPolygonRefresh:_refresh size:size];
    } else
#endif
    _localMode = [[mode alloc] initWithRefresh:_refresh size:size];
    if (!_localMode) return NO;
    renderer.scene=_refresh.scene;
    renderer.pointOfView=_refresh.cameraNode;
    _booted=YES;
    return YES;
}
#if TARGET_OS_OSX
+ (BOOL)usesPolygonHUD {
    NSDictionary *presentation=JSONObject(FSGameManifest(FSGame()),@"presentation");
    return [JSONString(presentation,@"desktopHUD") isEqualToString:@"triangles"];
}
+ (BOOL)canUseFinalColorHUD {
    NSDictionary *presentation=JSONObject(FSGameManifest(FSGame()),@"presentation");
    return [self usesPolygonHUD] || [JSONString(presentation,@"desktopHUD") isEqualToString:@"finalDrawable"];
}
- (instancetype)initWithSurface:(DesktopFinalSurface *)surface controls:(DesktopControlsView *)controls input:(Input *)input {
    if(!(self=[super initWithView:nil input:input]))return nil;
    Class mode=[EngineRegistry.shared localGameMode:FSGame()];
    if (![[self class] canUseFinalColorHUD]) return nil;
    NSDictionary *presentation=JSONObject(FSGameManifest(FSGame()),@"presentation");
    BOOL deferred=JSONBool(presentation,@"metalCity",NO);
    SCNRenderer *renderer=deferred ? nil : surface.worldRenderer;
    if ((!deferred && !renderer) ||
        ![self buildLocalMode:mode renderer:renderer device:surface.device queue:surface.commandQueue
                         size:surface.bounds.size polygon:surface.drawsTriangles]) return nil;
    surface.refresh=_refresh;
    if (deferred) {
        surface.clearDepth=0;
    }
    _directControls=controls; controls.input=input;
    _input.relativeMouseLook=[_localMode respondsToSelector:@selector(usesRelativeMouseLook)] && _localMode.usesRelativeMouseLook;
    if(surface.drawsTriangles) {
        surface.polygonHUD=_localMode.polygonHUD;
        controls.inputScreen=surface.polygonHUD;
        if(!surface.polygonHUD)return nil;
    } else {
        surface.hud=_localMode.overlay;
        controls.inputScreen=surface.hud;
    }
    __weak LocalHost *weakSelf=self; __weak DesktopFinalSurface *weakSurface=surface;
    __weak SCNRenderer *weakRenderer=renderer;
    surface.advance=^(NSTimeInterval time, CGSize points, CGSize pixels) {
        LocalHost *host=weakSelf; DesktopFinalSurface *owner=weakSurface;
        if(!host||!owner)return;
        [host->_refresh updateViewSize:points drawableSize:pixels];
        [host captureScreenshots:weakRenderer];
        [host updateFrameAtTime:time];
        [host->_refresh.worldScene bakeWithQueue:owner.commandQueue];
    };
    surface.didEncode=^(NSTimeInterval time) {
        LocalHost *host=weakSelf;
        if (host) [host->_renderTimings tick:CACurrentMediaTime()];
    };
    return self;
}
#endif

- (instancetype)initWithView:(SCNView *)view input:(Input *)input {
    Class modeClass = [EngineRegistry.shared localGameMode:FSGame()];
    if (!modeClass) {
        NSLog(@"No local mode registered for %@", FSGame());
        return nil;
    }
    if ((self = [super initWithView:view input:input])) {
#if TARGET_OS_IOS || TARGET_OS_TV
        if ([modeClass conformsToProtocol:@protocol(SceneGameMode)]) {
            _sceneMode = [[modeClass alloc] initWithGameView:(GameView *)view];
            if (!_sceneMode) return nil;
            view.delegate = self;
            view.preferredFramesPerSecond = 60;
            _booted = YES;
            return self;
        }
#endif
        if (![self buildLocalMode:modeClass renderer:view device:nil queue:nil size:view.bounds.size polygon:NO]) return nil;
#if TARGET_OS_IOS
        [_input configureTouchLayout:_localMode.touchLayout];
#endif
#if TARGET_OS_IOS || TARGET_OS_TV
        ((GameView *)view).overlayScene = _localMode.overlay;
        ((GameView *)view).overlayView.delegate = self;
        _profilePan = [NSProcessInfo.processInfo.arguments containsObject:@"--profile-board-pan"];
#else
#if TARGET_OS_OSX
        _input.relativeMouseLook = [_localMode respondsToSelector:@selector(usesRelativeMouseLook)] &&
            _localMode.usesRelativeMouseLook;
#endif
        view.overlaySKScene = _localMode.overlay;
#endif
        view.delegate = self;
        view.preferredFramesPerSecond = 60;
        view.playing = YES;
        view.rendersContinuously = YES;
        view.antialiasingMode = SCNAntialiasingModeNone;
    }
    return self;
}

#if TARGET_OS_IOS || TARGET_OS_TV
- (instancetype)initWithMobileSurface:(MobileGameSurface *)surface input:(Input *)input {
    if (!(self=[super initWithView:nil input:input])) return nil;
    Class mode=[EngineRegistry.shared localGameMode:FSGame()];
    if (!mode) return nil;
    _mobileSurface=surface;
    if ([mode conformsToProtocol:@protocol(SceneGameMode)]) {
        if (![mode instancesRespondToSelector:@selector(initWithMobileSurface:)] || !surface.worldRenderer) return nil;
        surface.worldRenderer.delegate=self;
        surface.playing=NO;
        _sceneMode=[[mode alloc] initWithMobileSurface:surface];
        if (!_sceneMode) return nil;
        _booted=YES;
        return self;
    }
    if (![self buildLocalMode:mode renderer:nil device:surface.device queue:surface.commandQueue
                         size:surface.bounds.size polygon:NO]) return nil;
    surface.refresh=_refresh;
#if TARGET_OS_IOS
    [_input configureTouchLayout:_localMode.touchLayout];
#endif
    surface.overlayScene=_localMode.overlay;
    surface.overlayView.delegate=self;
    __weak LocalHost *weakSelf=self;
    surface.advance=^(NSTimeInterval time,CGSize points,CGSize pixels) {
        LocalHost *host=weakSelf;
        if (!host) return;
        BOOL locksScene=host->_refresh.scene!=nil;
        if (locksScene) [SCNTransaction lock];
        [host->_refresh updateViewSize:points drawableSize:pixels];
        [host updateFrameAtTime:time];
        if (locksScene) [SCNTransaction unlock];
        WorldScene *world=host->_refresh.worldScene;
        [world bakeWithQueue:world.commandQueue];
    };
    return self;
}

- (BOOL)drawMobileWorldAtTime:(NSTimeInterval)time {
    MobileGameSurface *surface=_mobileSurface;
    if (!surface) return NO;
    [surface drawWorldAtTime:time];
    return YES;
}

- (UIViewController *)rootViewController { return _sceneMode.rootViewController; }
- (void)applicationBecameActive { [_sceneMode applicationBecameActive]; }

- (void)renderer:(id<SCNSceneRenderer>)renderer updateAtTime:(NSTimeInterval)time {
    if (_sceneMode) [self updateFrameAtTime:time];
}

- (void)renderer:(id<SCNSceneRenderer>)renderer didSimulatePhysicsAtTime:(NSTimeInterval)time {
    [_sceneMode didSimulatePhysics:renderer atTime:time];
}
#endif

- (void)applicationResignedActive {
#if TARGET_OS_IOS || TARGET_OS_TV
    if (_sceneMode) _mobileSurface.playing=NO;
    [_sceneMode applicationResignedActive];
#endif
    [_localMode applicationResignedActive];
#if TARGET_OS_IOS || TARGET_OS_TV
    [_input setFlightInputActive:NO];
    _localControls = NO;
    UIApplication.sharedApplication.idleTimerDisabled = NO;
#endif
}

#if TARGET_OS_IOS || TARGET_OS_TV
// Exercise the normal pointer path after loading. Use wall time so a slow
// frame cannot extend the gesture or hide a stall in the measured interval.
- (void)profileBoardPan {
    double now = CACurrentMediaTime();
    if (!_panStart) _panStart = now + 5;
    if (now < _panStart) return;
    if (!_panStarted) {
        _panStarted = YES;
        _panStart = now;
        ScreenInputDeliver(_localMode.overlay, (PointerEvent){PointerEventDown, {.5, .5}});
        [_hostTimings report:@"warmup host" reset:YES];
        [_renderTimings report:@"warmup SceneKit" reset:YES];
        NSLog(@"Board pan started");
    }
    double t = now - _panStart;
    if (t >= 15) {
        _profilePan = NO;
        ScreenInputDeliver(_localMode.overlay, (PointerEvent){PointerEventCancel});
        [_hostTimings report:@"pan host" reset:YES];
        [_renderTimings report:@"pan SceneKit" reset:YES];
        NSLog(@"Board pan complete, %lu camera moves in %.3f seconds", (unsigned long)_cameraMoves, t);
        return;
    }
    CGPoint at = CGPointMake(.5 + .36 * sin(t * 2 * M_PI / 2.5), .5 + .30 * sin(t * 2 * M_PI / 5));
    simd_float3 before = _refresh.cameraNode.simdPosition;
    ScreenInputDeliver(_localMode.overlay, (PointerEvent){PointerEventDrag, at});
    if (!simd_equal(before, _refresh.cameraNode.simdPosition)) _cameraMoves++;
}
#endif

- (void)advanceFrame:(float)dt {
#if TARGET_OS_IOS || TARGET_OS_TV
    if (_sceneMode) {
        [_sceneMode step:dt];
        return;
    }
#endif
    [_refresh beginFrame:_worldTime];
    NSData *pointer = [_input.pointer drain];
#if TARGET_OS_IOS || TARGET_OS_TV
    if (_profilePan && pointer.length) {
        if (_panStarted) ScreenInputDeliver(_localMode.overlay, (PointerEvent){PointerEventCancel});
        _profilePan = NO;
        NSLog(@"Board pan cancelled by input");
    }
    if (_profilePan) [self profileBoardPan];
#endif
    const PointerEvent *events = pointer.bytes;
    id screen=_localMode.overlay;
#if TARGET_OS_OSX
    if(_directControls)screen=_directControls.inputScreen;
#endif
    for (NSUInteger i = 0; i < pointer.length / sizeof(PointerEvent); ++i)
        ScreenInputDeliver(screen, events[i]);
    [_localMode step:dt controls:[_input poll:dt] actions:[_input consumeActions]];
#if TARGET_OS_OSX
    // Modes with modal map/menu overlays may suspend relative look. Preserve
    // the default for modes without this optional capability and do not seize
    // the mouse on resume; the normal click-to-capture policy still applies.
    BOOL relative=[_localMode respondsToSelector:@selector(usesRelativeMouseLook)]&&_localMode.usesRelativeMouseLook;
    if(_input.relativeMouseLook!=relative){
        _input.relativeMouseLook=relative;
        if(!relative)dispatch_async(dispatch_get_main_queue(),^{
            if(!self->_input.relativeMouseLook) {
                if(self->_directControls) [self->_directControls releaseMouse];
                else [(GameView *)self->_view releaseMouse];
            }
        });
    }
#endif
#if TARGET_OS_IOS || TARGET_OS_TV
    BOOL desired = _localMode.requiresPlayControls;
    if (_localControls != desired) {
        _localControls = desired;
        [_input setFlightInputActive:desired];
        UIApplication.sharedApplication.idleTimerDisabled = desired;
    }
#endif
}
@end
