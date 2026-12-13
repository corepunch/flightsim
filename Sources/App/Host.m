#import "App.h"
#import "Story.h"
#import "Server.h"
#import "Client.h"
#import "Render.h"
#import "UI.h"
#import "Shop.h"
#import "Common.h"
#import "Net.h"
#import "Audio.h"
#include "Shared.h"
#import <stdatomic.h>
#import <os/lock.h>
#if TARGET_OS_OSX
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <ImageIO/ImageIO.h>
#import <objc/runtime.h>
#endif
#include <ifaddrs.h>
#include <netdb.h>

static NSString *PilotName(void) {
    static Cvar *name;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
#if TARGET_OS_IOS || TARGET_OS_TV
        NSString *suffix = [NSUUID.UUID.UUIDString substringToIndex:4];
        NSString *fallback = [NSString stringWithFormat:@"%@ %@", L10n(@"net.default_pilot"), suffix];
#else
        NSString *fallback = NSFullUserName() ?: L10n(@"net.default_pilot");
#endif
        name = [Cvar get:@"name" defaultValue:@"" flags:CVAR_ARCHIVE help:@"Pilot name shown in LAN games"];
        if (!name.string.length) [name setString:fallback];
    });
    return name.string.length ? name.string : L10n(@"net.default_pilot");
}

// The engine's states. Which menu screen shows is the front end's business.
typedef NS_ENUM(NSInteger, HostState) {
    HostStateLoading,   // the loading card: boot, or a level being built and precached
    HostStateMenus,     // the front end has the screen
    HostStateFlying,
    HostStatePaused,    // a level held (or, online, still running) under the pause menu
};

// What the loading screen says while the background queue is on each step.
typedef NS_ENUM(int, LoadStage) {
    LoadStageStart, LoadStageSky, LoadStageCockpit, LoadStageFleet,
    LoadStageWings, LoadStageUpload, LoadStageShaders, LoadStageReady,
};
static NSString *LoadStatus(LoadStage s) {
    switch (s) {
        case LoadStageStart: return L10n(@"loading.loading_mission");
        case LoadStageSky: return L10n(@"loading.charting_starfield");
        case LoadStageCockpit: return L10n(@"loading.preparing_ship");
        case LoadStageFleet: return L10n(@"loading.plotting_capital_ships");
        case LoadStageWings: return L10n(@"loading.scrambling_fighter_wings");
        case LoadStageUpload: return L10n(@"loading.uploading_assets");
        case LoadStageShaders: return L10n(@"loading.compiling_shaders");
        case LoadStageReady: return L10n(@"loading.mission_ready");
    }
    return L10n(@"loading.loading_mission");
}

static const double kMinMissionLoadSeconds = 1.2;   // long enough to read the title card

// Bounded timing samples keep the render callback cheap. Reports distinguish
// host/HUD cadence from SceneKit submissions; GPU timing still comes from Metal.
@interface FrameTimings : NSObject
- (void)tick:(double)time;
- (void)report:(NSString *)name reset:(BOOL)reset;
@end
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

@interface Host () <UIServices, SKViewDelegate>
@end

@implementation Host {
    __weak SCNView *_view;
    GameCenter *_gameCenter;
    Input *_input;
    id<LocalGameMode> _localMode;
    BOOL _localControls;
    Server *_server;
    Client *_client;
    SceneKitRefresh *_refresh;
    ClientView *_clientView;
    FrontEnd *_frontEnd;
    PauseMenu *_pauseMenu;
    BOOL _resumeMouse;
    Loading *_loading;

    HostState _state;
    NSUInteger _missionIndex;
    NSString *_freeFlight;
    double _lastTime, _time, _worldTime;
    BOOL _worldPaused;

    dispatch_queue_t _loadQueue;
    _Atomic float _loadProgress;
    _Atomic int _loadStage;
    _Atomic bool _loadDone;
    double _loadStartedAt;
    BOOL _booted, _revealing, _precaching, _offscreen;
    struct { NSString *reason; BOOL lan, gameCenter; } _loadDisconnect;

    // The UDP socket accepts peers only during an explicit hosted session.
    UDPTransport *_serverUDP, *_clientUDP;
    LANAdvertisement *_advertisement;
    struct { GameCenterMatch *match; double connectDeadline; BOOL results; } _gameCenterSession;
    GameCenterMatch *_pendingGameCenterMatch;
    BOOL _matchmakingAllowed;

    // Overlay changes wait for the outgoing screen's exit animation.
    ScreenHost *_screens;
    // Outgoing screens' covers, once the main thread has swapped the overlay;
    // removed in the next frame update, where screens change their node trees.
    NSMutableArray<SKNode *> *_retiredCovers;

#if TARGET_OS_OSX
    ControlState _replayControls;
    BOOL _replaying;
#endif
    Cvar *_testInput, *_testHat, *_testFire, *_autoStart;
    InputAction _scriptActions;
    FrameTimings *_hostTimings, *_renderTimings;

#if TARGET_OS_OSX
    NSMutableArray<NSString *> *_screenshotPaths;   // render thread: waiting for a readable frame
    dispatch_group_t _screenshotsInFlight;          // requested and not yet written; quit waits
#endif
}

- (instancetype)initWithView:(SCNView *)view input:(Input *)input {
    if ((self = [super init])) {
        _view = view;
        Class modeClass = [EngineRegistry.shared localGameMode:FSGame()];
        if (modeClass) {
            _input = input;
            _hostTimings = [FrameTimings new];
            _renderTimings = [FrameTimings new];
            _refresh = [[SceneKitRefresh alloc] initWithRenderer:view size:view.bounds.size];
            [_refresh buildLocalWorld];
            _localMode = [[modeClass alloc] initWithRefresh:_refresh size:view.bounds.size];
            view.scene = _refresh.scene;
            view.pointOfView = _refresh.cameraNode;
#if TARGET_OS_IOS
            [_input configureTouchLayout:_localMode.touchLayout];
            ((GameView *)view).overlayScene = _localMode.overlay;
            ((GameView *)view).overlayView.delegate = self;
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
            return self;
        }
        _gameCenter = [[GameCenter alloc] initWithView:view];
        [GameAudio shared];
        _input = input;
        _hostTimings = [FrameTimings new];
        _renderTimings = [FrameTimings new];
        [self registerConsole];
        _loadQueue = dispatch_queue_create("KestrelFrontier.loading", DISPATCH_QUEUE_SERIAL);
        _refresh = [[SceneKitRefresh alloc] initWithRenderer:view size:view.bounds.size];
        CGSize screenSize = _refresh.viewSize;
        _frontEnd = [[FrontEnd alloc] initWithSize:screenSize services:self];
        _pauseMenu = [[PauseMenu alloc] initWithSize:screenSize];
        _loading = [[Loading alloc] initWithSize:screenSize];
        _frontEnd.input = _pauseMenu.input = _loading.input = input;
        [_loading showTitle:L10n(@"game.title") kicker:L10n(@"game.kicker") detail:L10n(@"game.unit")];
        _clientView = [[ClientView alloc] initWithRefresh:_refresh input:input];
        _client = [[Client alloc] initWithView:_clientView];
        __weak Host *weakSelf = self;
        _gameCenter.matchFound = ^(GameCenterMatch *match) {
            Host *host = weakSelf;
            if (!host) { [match close]; return; }
            @synchronized (host) { host->_pendingGameCenterMatch = match; }
        };
        _client.missionEndHandler = ^(BOOL success, NSArray<NSString *> *results, BOOL outOfAmmo) {
            [weakSelf missionEnded:success results:results outOfAmmo:outOfAmmo];
        };
        _client.matchEndHandler = ^(LANMatchResult result) { [weakSelf matchEnded:result]; };
        _client.gamestateHandler = ^{ [weakSelf gamestateArrived]; };
        _client.disconnectHandler = ^(NSString *reason, BOOL remote) { [weakSelf disconnected:reason remote:remote]; };
        // The local server: this player reaches it over loopback, with the
        // same packets a remote player would send.
        _server = [[Server alloc] initWithName:L10nFormat(@"net.server_name", PilotName())];
        [_server addTransport:[LoopbackTransport side:1]];
        int port = [Cvar get:@"net_port" defaultValue:[NSString stringWithFormat:@"%d", PORT_SERVER] flags:CVAR_NOSET
                        help:@"UDP port the local server listens on; 0 turns hosting off"].integer;
        if (port > 0) {
            _serverUDP = [[UDPTransport alloc] initWithPort:port attempts:4];
            if (_serverUDP) [_server addTransport:_serverUDP];
        }
        [self connectLocal];

        // Show the loading card over an empty scene right away; the real scene
        // is built off the main thread and swapped in when it is ready.
        _state = HostStateLoading;
        SCNScene *placeholder = [SCNScene scene];
        placeholder.background.contents = [SKColor blackColor];
        view.scene = placeholder;
#if TARGET_OS_IOS || TARGET_OS_TV
        ((GameView *)view).overlayScene = _loading;
#else
        view.overlaySKScene = _loading;
#endif
        __weak SCNView *weakSCNView = view;
        __weak Host *weakHost = self;
        _screens = [[ScreenHost alloc] initWithScreen:_loading install:^(SKScene *screen, SKNode *cover) {
            Host *host = weakHost;
            if (host && screen != host->_clientView.hud) [[GameAudio shared] play:@"ui-panel"];
#if TARGET_OS_IOS || TARGET_OS_TV
            ((GameView *)weakSCNView).overlayScene = screen;
            [cover removeFromParent];
#else
            dispatch_async(dispatch_get_main_queue(), ^{
                weakSCNView.overlaySKScene = screen;
                Host *strong = weakHost;
                if (strong && cover) @synchronized (strong) {
                    if (!strong->_retiredCovers) strong->_retiredCovers = [NSMutableArray array];
                    [strong->_retiredCovers addObject:cover];
                }
            });
#endif
        }];
        view.delegate = self;
#if TARGET_OS_IOS || TARGET_OS_TV
        ((GameView *)view).overlayView.delegate = self;
#endif
        view.playing = YES;
        view.loops = YES;
        view.rendersContinuously = YES;
#if TARGET_OS_IOS || TARGET_OS_TV
        // The frame update runs on the main thread here, so the view's safe
        // area can be read as the screen enters; laid out with it, the screen
        // has no reason to rebuild (and lose its entrance) once it is shown.
        if ([view isKindOfClass:GameView.class])
            _screens.prepare = ^(SKScene *screen) { [(GameView *)weakSCNView applySafeAreaTo:screen]; };
        view.preferredFramesPerSecond = 60;
#else
        view.preferredFramesPerSecond = 120;
#endif
        view.antialiasingMode = SCNAntialiasingModeNone;
        view.backgroundColor = [SKColor blackColor];
        _loadStartedAt = 0;
        dispatch_async(_loadQueue, ^{ [self bootInBackground]; });
    }
    return self;
}

#if TARGET_OS_OSX
// MARK: - Offscreen gameplay

+ (int)renderPlay:(CGSize)size firstFrame:(int)first count:(int)count {
    if (first < 0 || count < 1 || first > 1800 || count > 1800) return 2;
    [NSApplication sharedApplication];
    Cvar *path = [Cvar get:@"cl_replay" defaultValue:@"" flags:CVAR_CHEAT help:@"Flight inputs for --render-play"];
    return StreamCapture(size, ^BOOL(CaptureSink sink) {
        GameView *view = [[GameView alloc] initWithFrame:(CGRect){.size = size}
                                                 options:@{ SCNPreferredRenderingAPIKey: @(SCNRenderingAPIMetal) }];
        Host *host = [[Host alloc] initWithView:view input:[Input new]];
        host->_offscreen = YES;
        // A solo session on the LAN arena needs no advertisement or second process.
        [Cmd add:@"arena" help:@"Preview the selected dogfight arena offline" handler:^(NSArray *args) {
            LANMatchSettings settings = LANMatchSettingsCurrent();
            const LevelDef *level = LevelNamed(settings.arena);
            if (!level || !level->rules.deathmatch) return;
            host->_server.matchSettings = settings;
            [host loadDogfight:settings.arena];
        }];
        view.playing = NO;
        view.rendersContinuously = NO;
        view.delegate = nil;
        SCNRenderer *renderer = [SCNRenderer rendererWithDevice:view.device options:nil];
        FILE *inputs = path.string.length ? fopen(path.string.fileSystemRepresentation, "r") : NULL;
        if (path.string.length && !inputs) {
            [Cmd remove:@"arena"];
            return NO;
        }
        BOOL ok = [host streamPlay:renderer size:size firstFrame:first count:count inputs:inputs sink:sink];
        [Cmd remove:@"arena"];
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
            BOOL ready = _localMode || (_booted && _state != HostStateLoading);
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
                SKScene *screen = _localMode ? _localMode.overlay : _screens.shown;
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

#pragma mark - Console

// Cvars and commands the front end answers to. Commands run on the frame
// thread (from the command buffer or the command line after boot).
- (void)registerConsole {
    _testInput = [Cvar get:@"cl_testInput" defaultValue:@"0" flags:CVAR_CHEAT
                      help:@"A pilot who weaves and fires, for testing prediction"];
    _testHat = [Cvar get:@"cl_testHat" defaultValue:@"-1" flags:CVAR_CHEAT help:@"Hold a free-look direction (0–7) in test flights"];
    _testFire = [Cvar get:@"cl_testFire" defaultValue:@"0" flags:CVAR_CHEAT help:@"Hold the trigger (test drives)"];
    _autoStart = [Cvar get:@"cl_autoStart" defaultValue:@"0" flags:0 help:@"Skip the loading card's start prompt (scripted runs)"];
    __weak Host *weak = self;
    [Cmd add:@"r_stats" help:@"r_stats [reset]: prints memory and frame timings; reset starts a new timing window" handler:^(NSArray<NSString *> *a) {
        Host *host = weak;
        if (!host) return;
        [host->_refresh printStats];
#if TARGET_OS_IOS || TARGET_OS_TV
        if ([host->_view isKindOfClass:GameView.class]) {
            SKView *hud = ((GameView *)host->_view).overlayView;
            CALayer *layer = hud.layer;
            CGSize drawable = [layer isKindOfClass:CAMetalLayer.class] ? ((CAMetalLayer *)layer).drawableSize : CGSizeZero;
            NSLog(@"HUD overlay: %@ pixels, %.2f pixels/point", NSStringFromCGSize(drawable), hud.contentScaleFactor);
        }
#endif
        BOOL reset = a.count > 1 && [a[1] isEqualToString:@"reset"];
        [host->_hostTimings report:@"host/HUD" reset:reset];
        [host->_renderTimings report:@"SceneKit" reset:reset];
    }];
    [Cmd add:@"map" help:@"map <mission number or level name>: flies a campaign or free flight level" handler:^(NSArray<NSString *> *a) {
        Host *host = weak;
        NSUInteger count = host->_frontEnd.levelCount;
        NSString *arg = a.count > 1 ? a[1] : @"";
        if ([FreeFlightLevels() containsObject:arg]) { [host startFreeFlight:arg]; return; }
        NSUInteger index = CampaignIndexOfLevel(arg);
        if (index == NSNotFound && arg.intValue >= 1 && (NSUInteger)arg.intValue <= count) index = (NSUInteger)arg.intValue - 1;
        if (index == NSNotFound) { NSLog(@"usage: map <1..%lu | level name>", (unsigned long)count); return; }
        [weak startLevel:index];
    }];
    [Cmd add:@"briefing" help:@"briefing <mission number> [page]: opens that briefing" handler:^(NSArray<NSString *> *a) {
        Host *host = weak;
        NSUInteger count = host->_frontEnd.levelCount;
        int n = a.count > 1 ? a[1].intValue : 0, page = a.count > 2 ? a[2].intValue : 1;
        if (n < 1 || (NSUInteger)n > count) { NSLog(@"usage: briefing <1..%lu> [page]", (unsigned long)count); return; }
        [weak showBriefing:(NSUInteger)n - 1 page:(NSUInteger)MAX(page - 1, 0)];
    }];
    [Cmd add:@"connect" help:@"connect <host[:port]>: joins that server" handler:^(NSArray<NSString *> *a) {
        if (a.count < 2) { NSLog(@"usage: connect <host[:port]>"); return; }
        NetAddress *address = [NetAddress addressWithString:a[1] port:PORT_SERVER];
        if (!address) { NSLog(@"connect: cannot resolve %@", a[1]); return; }
        [weak connectToAddress:address];
    }];
    [Cmd add:@"disconnect" help:@"Leaves the current server or mission" handler:^(NSArray<NSString *> *a) {
        [weak disconnectCommand];
    }];
    [Cmd add:@"lan_browse" help:@"Opens LAN discovery" handler:^(NSArray<NSString *> *a) { [weak openLANBrowser]; }];
    [Cmd add:@"lan_host" help:@"Hosts a LAN lobby using the g_lan settings" handler:^(NSArray<NSString *> *a) {
        Host *host=weak; if (host && [host createLANGame]) [host->_frontEnd showLANHost];
    }];
    [Cmd add:@"lan_start" help:@"Starts the hosted LAN match once another pilot has joined" handler:^(NSArray<NSString *> *a) { [weak startLANMatch]; }];
    [Cmd add:@"secondary" help:@"Fires the secondary weapon during flight" handler:^(NSArray<NSString *> *a) {
        Host *host = weak;
        if (host && host->_state == HostStateFlying) host->_scriptActions |= InputActionSecondary;
    }];
    [Cmd add:@"screenshot" help:@"screenshot <file.png>: saves the next frame" handler:^(NSArray<NSString *> *a) {
        if (a.count < 2) { NSLog(@"usage: screenshot <file.png>"); return; }
        [weak saveScreenshot:a[1]];
    }];
    [Cmd add:@"rate" help:@"Asks the system for the App Store rating sheet (development builds always show it)" handler:^(NSArray<NSString *> *a) {
        [weak requestRating];
    }];
    [Cmd add:@"quit" help:@"Exits the game" handler:^(NSArray<NSString *> *a) {
#if TARGET_OS_OSX
        // Screenshots finish over the next frames; let them land first.
        Host *host = weak;
        dispatch_group_t screenshots = host ? host->_screenshotsInFlight : nil;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            if (screenshots && dispatch_group_wait(screenshots, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC)))
                NSLog(@"quit: gave up waiting for screenshots");
            dispatch_async(dispatch_get_main_queue(), ^{ [NSApp terminate:nil]; });
        });
#else
        dispatch_async(dispatch_get_main_queue(), ^{
            exit(0);
        });
#endif
    }];
}

- (BOOL)inLevel { return _state == HostStateFlying || _state == HostStatePaused; }

- (void)showBriefing:(NSUInteger)index page:(NSUInteger)page {
    if (!_booted || _state == HostStateLoading) { NSLog(@"briefing: not in the menus"); return; }
    if ([self inLevel]) [self abortToMenu];
    _state = HostStateMenus;
    [_frontEnd showBriefing:index page:page];
}

- (void)connectToAddress:(NetAddress *)address {
    if (!_booted || _state == HostStateLoading) { NSLog(@"connect: the game is loading"); return; }
    if ([self inLevel]) [self abortToMenu];
    _state = HostStateMenus;
    [_frontEnd showBrowser];
    [self joinServer:address];
}

- (void)disconnectCommand {
    if ([self inLevel]) { [self abortToMenu]; return; }
    if (_state == HostStateLoading) return;
    if (_gameCenterSession.match) [self closeMultiplayerSession];
    if (self.remote) { [_client disconnect]; [self connectLocal]; }
    if (_booted && _state != HostStateLoading) [_frontEnd showMainMenu];
}

#if TARGET_OS_OSX
// -[SCNView snapshot] draws the scene and the overlay SKScene a second time,
// through a temporary SCNRenderer. That second SpriteKit draw of the live
// overlay can leave the view's own overlay renderer waiting forever for a
// buffer (jet_buffer_pool::next_buffer) with the scene lock held, which
// stalls the main thread and the load queue behind it: the app hangs. So
// nothing is drawn twice here. The layer remembers the drawable SceneKit
// takes for each frame, and the next frame copies it (overlay included) on
// the view's own command queue, after the frame that filled it. SceneKit
// calls updateAtTime: before it takes the frame's drawable, so at that
// point the remembered one is the previous, finished frame.

static const void *kLastDrawableKey = &kLastDrawableKey;   // on the layer: the drawable, while armed
static const void *kArmedKey = &kArmedKey;                 // on the layer: a screenshot is waiting

static id<CAMetalDrawable> TrackedNextDrawable(CAMetalLayer *self, SEL _cmd) {
    Class base = class_getSuperclass(object_getClass(self));
    id<CAMetalDrawable> (*next)(id, SEL) = (void *)class_getMethodImplementation(base, _cmd);
    id<CAMetalDrawable> drawable = next(self, _cmd);
    if (objc_getAssociatedObject(self, kArmedKey)) objc_setAssociatedObject(self, kLastDrawableKey, drawable, OBJC_ASSOCIATION_RETAIN);
    return drawable;
}

// The layer's own class (SceneKit's) gains a subclass that also records the
// drawable each nextDrawable hands out, the way KVO subclasses an object.
static BOOL TrackDrawables(CAMetalLayer *layer) {
    Class base = object_getClass(layer);
    if (class_getInstanceMethod(base, @selector(nextDrawable)) && objc_getAssociatedObject(base, kLastDrawableKey)) return YES;
    NSString *name = [@"SFScreenshot_" stringByAppendingString:NSStringFromClass(base)];
    Class tracking = NSClassFromString(name);
    if (!tracking) {
        tracking = objc_allocateClassPair(base, name.UTF8String, 0);
        if (!tracking) return NO;
        Method m = class_getInstanceMethod(base, @selector(nextDrawable));
        class_addMethod(tracking, @selector(nextDrawable), (IMP)TrackedNextDrawable, method_getTypeEncoding(m));
        objc_setAssociatedObject(tracking, kLastDrawableKey, @YES, OBJC_ASSOCIATION_RETAIN);
        objc_registerClassPair(tracking);
    }
    object_setClass(layer, tracking);
    return YES;
}

// On the frame thread (the render thread). The file is written a frame or
// two later; quit waits for it.
- (void)saveScreenshot:(NSString *)path {
    if (!_screenshotPaths) _screenshotPaths = [NSMutableArray array];
    if (!_screenshotsInFlight) _screenshotsInFlight = dispatch_group_create();
    [_screenshotPaths addObject:path];
    dispatch_group_enter(_screenshotsInFlight);
    CAMetalLayer *layer = [_view.layer isKindOfClass:CAMetalLayer.class] ? (CAMetalLayer *)_view.layer : nil;
    if (!layer || !TrackDrawables(layer)) {
        NSLog(@"screenshot: no Metal layer to read");
        [self finishScreenshots:_screenshotPaths png:nil];
        [_screenshotPaths removeAllObjects];
        return;
    }
    objc_setAssociatedObject(layer, kArmedKey, @YES, OBJC_ASSOCIATION_RETAIN);
    // Drawables are framebuffer-only by default; a copy needs to read one.
    dispatch_async(dispatch_get_main_queue(), ^{ layer.framebufferOnly = NO; });
}

- (void)finishScreenshots:(NSArray<NSString *> *)paths png:(NSData *)png {
    for (NSString *path in paths) {
        if (!png || ![png writeToFile:path.stringByExpandingTildeInPath atomically:YES]) NSLog(@"screenshot: cannot write %@", path);
        else NSLog(@"screenshot: wrote %@", path);
        dispatch_group_leave(_screenshotsInFlight);
    }
}

static NSData *PNGFromTexture(id<MTLTexture> t, CGColorSpaceRef space) {
    size_t w = t.width, h = t.height, bytes, bits;
    CGBitmapInfo info;
    switch (t.pixelFormat) {
        case MTLPixelFormatBGRA8Unorm:
        case MTLPixelFormatBGRA8Unorm_sRGB:
            bytes = 4, bits = 8, info = kCGBitmapByteOrder32Little | (CGBitmapInfo)kCGImageAlphaNoneSkipFirst; break;
        case MTLPixelFormatRGBA8Unorm:
        case MTLPixelFormatRGBA8Unorm_sRGB:
            bytes = 4, bits = 8, info = kCGBitmapByteOrder32Big | (CGBitmapInfo)kCGImageAlphaNoneSkipLast; break;
        case MTLPixelFormatRGBA16Float:
            bytes = 8, bits = 16, info = kCGBitmapByteOrder16Little | kCGBitmapFloatComponents | (CGBitmapInfo)kCGImageAlphaNoneSkipLast; break;
        default:
            NSLog(@"screenshot: unsupported pixel format %lu", (unsigned long)t.pixelFormat);
            return nil;
    }
    NSMutableData *pixels = [NSMutableData dataWithLength:w * h * bytes];
    [t getBytes:pixels.mutableBytes bytesPerRow:w * bytes fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
    CGImageRef image = CGImageCreate(w, h, bits, bytes * 8, w * bytes, space, info, provider, NULL, false, kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    if (!image) return nil;
    NSMutableData *png = [NSMutableData data];
    CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)png, CFSTR("public.png"), 1, NULL);
    CGImageDestinationAddImage(dest, image, NULL);
    BOOL ok = CGImageDestinationFinalize(dest);
    CFRelease(dest);
    CGImageRelease(image);
    return ok ? png : nil;
}

// Start of a frame, on the render thread: copy the drawable the last frame
// presented, once one that can be read has come round.
- (void)captureScreenshots:(id<SCNSceneRenderer>)renderer {
    if (!_screenshotPaths.count) return;
    CAMetalLayer *layer = (CAMetalLayer *)_view.layer;
    id<CAMetalDrawable> drawable = objc_getAssociatedObject(layer, kLastDrawableKey);
    id<MTLTexture> source = drawable.texture;
    if (!source || source.framebufferOnly) return;
    NSArray<NSString *> *paths = [_screenshotPaths copy];
    [_screenshotPaths removeAllObjects];
    objc_setAssociatedObject(layer, kArmedKey, nil, OBJC_ASSOCIATION_RETAIN);
    objc_setAssociatedObject(layer, kLastDrawableKey, nil, OBJC_ASSOCIATION_RETAIN);
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:source.pixelFormat
                                                                                width:source.width height:source.height mipmapped:NO];
    d.storageMode = source.device.hasUnifiedMemory ? MTLStorageModeShared : MTLStorageModeManaged;
    id<MTLTexture> copy = [source.device newTextureWithDescriptor:d];
    id<MTLCommandBuffer> commands = [renderer.commandQueue commandBuffer];
    id<MTLBlitCommandEncoder> blit = [commands blitCommandEncoder];
    [blit copyFromTexture:source toTexture:copy];
    if (d.storageMode == MTLStorageModeManaged) [blit synchronizeResource:copy];
    [blit endEncoding];
    CGColorSpaceRef space = layer.colorspace ? CGColorSpaceRetain(layer.colorspace) : CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    __weak Host *weak = self;
    [commands addCompletedHandler:^(id<MTLCommandBuffer> done) {
        NSData *png = done.status == MTLCommandBufferStatusCompleted ? PNGFromTexture(copy, space) : nil;
        CGColorSpaceRelease(space);
        [weak finishScreenshots:paths png:png];
    }];
    [commands commit];
}
#else
- (void)saveScreenshot:(NSString *)path {
    SCNView *view = _view;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIImage *image = [view isKindOfClass:GameView.class] ? [(GameView *)view snapshotWithOverlay] : [view snapshot];
        NSData *png = UIImagePNGRepresentation(image);
        if (!png || ![png writeToFile:path.stringByExpandingTildeInPath atomically:YES]) NSLog(@"screenshot: cannot write %@", path);
        else NSLog(@"screenshot: wrote %@", path);
    });
}
#endif

- (void)connectLocal {
    [_client connectTo:[NetAddress loopback:1] transport:[LoopbackTransport side:0] name:PilotName()];
}

- (BOOL)remote { return _client.serverAddress && !_client.serverAddress.isLoopback; }
- (BOOL)online { return self.remote || _server.publicHosting || _gameCenterSession.match != nil; }

#pragma mark - UIServices

- (void)startGameCenter { if (!_offscreen) [_gameCenter start]; }
- (void)showLeaderboards { [_gameCenter showLeaderboard]; }
- (BOOL)hasGameCenterMultiplayer { return [_gameCenter available]; }
- (void)showGameCenterMatchmaker {
    [self updateMatchmakingAvailability];
    [_gameCenter showMatchmaker];
}
- (NSArray<NSArray<NSString *> *> *)missionFriends { return _gameCenter.missionFriends; }

// Leave our own server idle and connect to someone else's. The gamestate it
// sends (now, or when it starts a mission) takes us through loading.
- (void)joinServer:(NetAddress *)address {
    if (!address) return;
    [self closeMultiplayerSession];
    [_clientView clearMission];
    if (!_clientUDP) _clientUDP = [[UDPTransport alloc] initWithPort:0 attempts:1];
    if (!_clientUDP) { [_frontEnd setBrowserStatus:L10n(@"browser.socket_failed")]; return; }
    NSLog(@"Host: joining %@", address);
    [_client connectTo:address transport:_clientUDP name:PilotName()];
    [_frontEnd setBrowserStatus:L10nFormat(@"browser.connecting", address)];
}

- (void)cancelJoin {
    if (self.remote && _client.state != ClientActive) { [_client disconnect]; [self connectLocal]; }
}

- (NSArray<NSString *> *)hostedPilots { return _server.clientNames; }
- (BOOL)hostingFailed { return _advertisement.failed; }
- (BOOL)waitingForLANMatch { return self.remote && _client.state == ClientConnected; }

- (void)openLANBrowser {
    if (_gameCenterSession.match && _state != HostStateMenus) return;
    if (_gameCenterSession.match) [self closeMultiplayerSession];
    [_frontEnd showBrowser];
}

- (BOOL)hasHangarCreditPack {
#if TARGET_OS_IOS
    return [FSGame() isEqualToString:@"KestrelFrontier"] &&
        [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.corepunch.spacefight"];
#else
    return NO;
#endif
}

- (void)fetchHangarCreditPrice:(void (^)(NSString *price))completion {
#if TARGET_OS_IOS
    [KestrelPurchases creditPriceWithCompletion:completion];
#else
    completion(nil);
#endif
}

- (void)buyHangarCredits:(void (^)(NSInteger status))completion {
#if TARGET_OS_IOS
    if ([self hasHangarCreditPack]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            UIViewController *presenter = self->_view.window.rootViewController;
            if (presenter) [KestrelPurchases buyCreditsFrom:presenter completion:completion];
            else completion(2);
        });
        return;
    }
#endif
    completion(2);
}

- (BOOL)allowPaidFeatureForMission:(BOOL)campaign {
#if TARGET_OS_IOS
    if ([FSGame() isEqualToString:@"KestrelFrontier"] &&
        [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.corepunch.spacefight.free"] &&
        !(campaign ? [KestrelPurchases ownsCampaign] : [KestrelPurchases ownsHosting])) {
        dispatch_async(dispatch_get_main_queue(), ^{
            UIViewController *presenter = self->_view.window.rootViewController;
            if (!presenter) return;
            NSArray *labels = @[
                L10n(campaign ? @"store.campaign" : @"store.hosting"),
                L10n(campaign ? @"store.campaign_detail" : @"store.hosting_detail"),
                L10n(@"store.restore"), L10n(@"browser.back"), L10n(@"store.unavailable"),
                L10n(@"store.pending"), L10n(@"store.restored"), L10n(@"store.no_purchase"),
            ];
            if (campaign) [KestrelPurchases offerCampaignFrom:presenter labels:labels];
            else [KestrelPurchases offerHostingFrom:presenter labels:labels];
        });
        return NO;
    }
#endif
    return YES;
}

- (BOOL)allowLANHosting { return [self allowPaidFeatureForMission:NO]; }

- (BOOL)allowCampaignMission:(NSUInteger)index { return index < 5 || [self allowPaidFeatureForMission:YES]; }

- (BOOL)createLANGame {
    if (![self allowLANHosting]) return NO;
    if (!_serverUDP || _state == HostStateLoading || _gameCenterSession.match) return NO;
    _server.matchSettings = LANMatchSettingsCurrent();
    if (_server.publicHosting) return YES;
    [self cancelJoin];
    [_server stop];
    _server.publicHosting = YES;
    _advertisement = [[LANAdvertisement alloc] initWithName:_server.name port:_serverUDP.port];
    return YES;
}

- (void)closeMultiplayerSession {
    [_advertisement stop];
    _advertisement = nil;
    [_server closeSession];
    if (self.remote || _gameCenterSession.match) [self connectLocal];
    [_gameCenterSession.match close];
    _gameCenterSession = (typeof(_gameCenterSession)){0};
}

- (void)startLANMatch {
    if (!_server.publicHosting || _server.clientCount < 2 || _state == HostStateLoading) return;
    LANMatchSettings settings = LANMatchSettingsCurrent();
    const LevelDef *arena = LevelNamed(settings.arena);
    if (!arena || !arena->rules.deathmatch) {
        [self closeMultiplayerSession]; [_frontEnd showBrowser]; [_frontEnd setBrowserStatus:L10n(@"browser.host_failed")]; return;
    }
    _server.matchSettings = settings;
    [self loadDogfight:settings.arena];
}

- (void)loadDogfight:(NSString *)name {
    [_server stop]; [_client leaveGame]; [_clientView clearMission];
    if (_state != HostStateLoading) [self showLoadingCard:0];
    [self showDogfightLoadingTitle:_server.matchSettings];
    _server.loading = YES;
    dispatch_async(_loadQueue, ^{
        [self->_server spawnLevel:name];
        self->_server.loading = NO;
    });
}

- (BOOL)deathmatch { return [_client.configStrings[CS_MODE] isEqualToString:@"deathmatch"]; }

- (void)showDogfightLoadingTitle:(LANMatchSettings)settings {
    [_loading showTitle:L10n(@"browser.dogfight") kicker:L10n(_gameCenterSession.match ? @"menu.game_center" : @"browser.kicker")
                detail:LANMatchSummary(settings)];
}

#pragma mark - Game Center matches

- (BOOL)canMatchmake { return _booted && _state == HostStateMenus && !self.online; }

- (void)updateMatchmakingAvailability {
    BOOL allowed = self.canMatchmake;
    if (_matchmakingAllowed == allowed) return;
    _matchmakingAllowed = allowed;
    [_gameCenter setMatchmakingAllowed:allowed];
}

- (void)acceptPendingGameCenterMatch {
    GameCenterMatch *match;
    @synchronized (self) {
        match = _pendingGameCenterMatch;
        _pendingGameCenterMatch = nil;
    }
    if (!match) return;
    LANMatchSettings settings = LANMatchSettingsDefault();
    settings.arena = @"lan-dogfight";
    settings.maxPilots = GameCenterPilotCount;
    const LevelDef *arena = LevelNamed(settings.arena);
    if (!self.canMatchmake || match.isDisconnected || !arena || !arena->rules.deathmatch) {
        [match close];
        [_gameCenter showMultiplayerNotice:L10n(@"net.game_center_unavailable")];
        return;
    }
    settings.fragLimit = arena->rules.fragLimit;
    settings.matchSeconds = arena->rules.matchSeconds;
    settings.respawnSeconds = arena->rules.respawnSeconds;
    settings = LANMatchSettingsNormalize(settings);

    [self closeMultiplayerSession];
    _gameCenterSession = (typeof(_gameCenterSession)){
        .match = match, .connectDeadline = CACurrentMediaTime() + NET_TIMEOUT,
    };
    [_clientView clearMission];
    NSString *name = match.pilotName.length ? match.pilotName : PilotName();
    if (match.isHosting) {
        _server.matchSettings = settings;
        _server.matchTransport = match;
        [_client connectTo:[NetAddress loopback:1] transport:[LoopbackTransport side:0] name:name];
    } else [_client connectTo:match.opponent transport:match name:name];
    [self showLoadingCard:0];
    [self showDogfightLoadingTitle:settings];
    [self reportStage:LoadStageStart progress:0];
}

- (void)updateGameCenterMatch:(InputAction)actions {
    if (!_gameCenterSession.match || _server.loading) return;
    BOOL waiting = _gameCenterSession.connectDeadline > 0;
    BOOL host = _gameCenterSession.match.isHosting;
    if (_gameCenterSession.match.isDisconnected || (waiting && CACurrentMediaTime() >= _gameCenterSession.connectDeadline) ||
        (host && !waiting && _server.clientCount < GameCenterPilotCount)) {
        [self disconnected:L10n(@"net.game_center_connection_lost") remote:self.remote];
    } else if (waiting && (actions & InputActionBack)) {
        [self closeMultiplayerSession];
        _state = HostStateMenus;
        [_frontEnd showMainMenu];
    } else if (host && waiting && _server.clientCount == GameCenterPilotCount) {
        _gameCenterSession.connectDeadline = 0;
        [self loadDogfight:_server.matchSettings.arena];
    }
}

- (double)time { return _time; }
- (NSString *)connectedServer { return self.remote ? _client.serverAddress.string : nil; }
- (void)drawMenuBackdrop { [_clientView menuFrame:_worldTime]; }

- (LANBrowser *)makeLANBrowser { return [LANBrowser new]; }

- (BOOL)isOwnServer:(LANServer *)s {
    return _serverUDP && s.address.port == _serverUDP.port && [self isOwnAddress:s.address];
}

// Every screen change goes through here. While the loading card fades out,
// the reveal shows whatever the front end has current; straight after boot,
// the card is still up and a menu request starts that fade.
- (void)present:(SKScene *)screen {
    if (_revealing) return;
    if (_screens.shown == _loading && _booted && _state == HostStateMenus) { [self reveal:0.5]; return; }
    [self presentOverlay:screen];
}

// The menus run on the render thread; the sheet belongs to the main one.
- (BOOL)requestRating {
    dispatch_async(dispatch_get_main_queue(), ^{ StoreRatingRequest(); });
    return YES;
}

- (void)shareInviteForRetry:(BOOL)retry completion:(void (^)(BOOL shared))completion {
#if TARGET_OS_IOS
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *host = self->_view.window.rootViewController;
        if (!host.view.window || host.presentedViewController) {
            if (completion) completion(NO);
            return;
        }
        NSString *campaign = retry ? @"kestrel_retry_invite" : @"kestrel_lobby_invite";
        NSString *storeID = [NSBundle.mainBundle objectForInfoDictionaryKey:@"KestrelAppStoreID"];
        NSURL *url = storeID.length ? [NSURL URLWithString:[NSString stringWithFormat:
            @"https://apps.apple.com/app/apple-store/id%@?pt=92687906&ct=%@&mt=8", storeID, campaign]] : nil;
        NSString *message = L10n(retry ? @"invite.retry_message" : @"invite.lobby_message");
        UIActivityViewController *sheet = [[UIActivityViewController alloc]
            initWithActivityItems:(url ? @[message, url] : @[message]) applicationActivities:nil];
        sheet.excludedActivityTypes = @[UIActivityTypeAddToReadingList, UIActivityTypePrint, UIActivityTypeAssignToContact];
        sheet.popoverPresentationController.sourceView = host.view;
        sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(host.view.bounds),
            CGRectGetMidY(host.view.bounds), 1, 1);
        sheet.completionWithItemsHandler = ^(UIActivityType type, BOOL completed, NSArray *items, NSError *error) {
            if (completion) completion(completed && !error);
        };
        [host presentViewController:sheet animated:YES completion:nil];
    });
#else
    if (completion) completion(NO);
#endif
}

- (void)quitAfter:(NSTimeInterval)seconds {
#if TARGET_OS_OSX
    [_screens after:seconds then:^{
        dispatch_async(dispatch_get_main_queue(), ^{ [NSApp terminate:nil]; });
    } time:_time];
#endif
}

// Our own listen server answers our broadcast too; leave it off the list.
- (BOOL)isOwnAddress:(NetAddress *)a {
        NSMutableSet *s = [NSMutableSet set];
        struct ifaddrs *interfaces = NULL;
        if (getifaddrs(&interfaces) == 0) {
            for (struct ifaddrs *i = interfaces; i; i = i->ifa_next) {
                if (!i->ifa_addr || i->ifa_addr->sa_family != AF_INET) continue;
                char ip[NI_MAXHOST];
                if (getnameinfo(i->ifa_addr, i->ifa_addr->sa_len, ip, sizeof ip, NULL, 0, NI_NUMERICHOST) == 0)
                    [s addObject:@(ip)];
            }
            freeifaddrs(interfaces);
        }
        [s addObject:@"127.0.0.1"];
    NSString *ip = [a.string componentsSeparatedByString:@":"].firstObject;
    return [s containsObject:ip];
}

#pragma mark - Loading

- (void)reportStage:(LoadStage)stage progress:(float)progress {
    atomic_store(&_loadStage, stage);
    atomic_store(&_loadProgress, progress);
}

// Upload what the renderer built to the GPU (buffers, textures, shader
// variants) object by object, so the bar moves and the first rendered frame
// doesn't stall.
- (NSUInteger)uploadFrom:(float)p0 to:(float)p1 {
    return [_refresh upload:^(float f) { atomic_store(&self->_loadProgress, p0 + (p1 - p0) * f); }];
}

// Load queue: the whole scene, which nobody is rendering yet.
- (void)bootInBackground {
    CFTimeInterval t0 = CACurrentMediaTime();
    [self reportStage:LoadStageSky progress:0.05f];
    [_refresh buildWorld];
    [self reportStage:LoadStageShaders progress:0.7f];
    [self uploadFrom:0.7f to:1.0f];
    [self reportStage:LoadStageReady progress:1];
    NSLog(@"Boot loaded in %.2f s", CACurrentMediaTime() - t0);
    atomic_store(&_loadDone, true);
}

// Render thread, once the boot load is done and the bar is full.
- (void)finishBoot {
    _booted = YES;
    SCNView *view = _view;
    SCNScene *scene = _refresh.scene;
    SCNNode *camera = _refresh.cameraNode;
    dispatch_async(dispatch_get_main_queue(), ^{
        view.scene = scene;
        view.pointOfView = camera;
    });
    _state = HostStateMenus;
    [_frontEnd prepareAfterBoot];
    // The command line's +map, +connect, +briefing, +exec run now that there
    // is something to act on.
    [Cmd executeLateCommands];
    if (_state != HostStateLoading && !_revealing) [self reveal:0.5];
}

// Fade the loading card out, then hand the overlay to the HUD or the menus.
- (void)reveal:(double)seconds {
    _revealing = YES;
    [_loading fadeOut:seconds];
}

- (void)updateLoading:(InputAction)actions {
    if (_loadDisconnect.reason && atomic_load(&_loadDone)) {
        // Registration owns the renderer on the load queue. Let it finish
        // before clearing its assets or returning to a rendered menu.
        NSString *reason = _loadDisconnect.reason;
        BOOL lan = _loadDisconnect.lan, gameCenter = _loadDisconnect.gameCenter;
        _loadDisconnect = (typeof(_loadDisconnect)){0};
        _precaching = NO;
        atomic_store(&_loadDone, false);
        _state = HostStateMenus;
        _revealing = NO;
        [_clientView clearMission];
        if (gameCenter) {
            [_frontEnd showMainMenu];
            [_gameCenter showMultiplayerNotice:reason];
        } else if (lan) {
            [_frontEnd showBrowser];
            [_frontEnd setBrowserStatus:reason];
        } else [self returnFromLocalFlight];
        return;
    }
    [_loading setProgress:atomic_load(&_loadProgress) status:LoadStatus((LoadStage)atomic_load(&_loadStage))];
    [_loading tick:_time];
    double minimum = _booted ? kMinMissionLoadSeconds : 0;
    if (atomic_load(&_loadDone) && _loading.barFull && _time - _loadStartedAt >= minimum) {
        if (_booted && !_autoStart.boolValue && !self.online) {
            if (!_loading.readyToStart) {
                _loading.readyToStart = YES;
                return; // Discard actions from before the ready prompt appeared.
            }
            BOOL tapped = [_loading consumeStartRequest];
            if (!tapped && !(actions & InputActionConfirm)) return;
            [[GameAudio shared] play:@"ui-confirm"];
            _loading.readyToStart = NO;
        }
        atomic_store(&_loadDone, false);
        if (_booted) [self finishMission];
        else [self finishBoot];
    }
}

- (void)updateReveal {
    [_loading tick:_time];
    if (!_loading.faded) return;
    _revealing = NO;
    SKScene *next = _state == HostStateFlying ? _clientView.hud : _frontEnd.currentScreen;
    if (_state == HostStateFlying) {
        NSString *banner = self.deathmatch ? L10n(@"browser.dogfight") : _freeFlight ? L10n(@"menu.free_flight")
            : [_frontEnd bannerForLevel:_missionIndex];
        [_clientView.hud showBanner:banner color:nil];
    }
    [self presentOverlay:next];
}

#pragma mark - Missions

// Render thread: put up the loading card and build the mission off-thread.
- (void)startLevel:(NSUInteger)index { [self startLevel:index bonusTorpedoes:0]; }

- (void)startLevel:(NSUInteger)index bonusTorpedoes:(int)bonus {
    if (_state == HostStateLoading || ![self allowCampaignMission:index]) return;
    _freeFlight = nil;
    [self startLocalLevel:CampaignLevelName(index) index:index bonusTorpedoes:bonus];
}

- (void)startFreeFlight:(NSString *)level {
    if (_state == HostStateLoading || !level.length || ![FreeFlightLevels() containsObject:level]) return;
    _freeFlight = [level copy];
    [self startLocalLevel:level index:NSNotFound bonusTorpedoes:0];
}

- (void)startLocalLevel:(NSString *)level index:(NSUInteger)index bonusTorpedoes:(int)bonus {
    [self closeMultiplayerSession];
    _client.inputSuspended = NO;
    [_server stop];
    [_client leaveGame];
    [_clientView clearMission];
    [self showLoadingCard:index];
    _server.loading = YES;
    CampaignHangarLoadout loadout = !_freeFlight && ShopCatalogCurrent() ? ShopWallet.current.loadout : (CampaignHangarLoadout){0};
    dispatch_async(_loadQueue, ^{
        CFTimeInterval t0 = CACurrentMediaTime();
        [self->_server spawnLevel:level bonusTorpedoes:bonus hangar:loadout];
        self->_server.loading = NO;   // the gamestate goes out on the next frame
        NSLog(@"Server: level %@ spawned in %.2f s", level, CACurrentMediaTime() - t0);
    });
}

// Render thread: the loading card for a mission, until the client is in.
- (void)showLoadingCard:(NSUInteger)index {
    _state = HostStateLoading;
    _revealing = NO;
    _missionIndex = index;
    if (_freeFlight) [_loading showTitle:L10nExpand(LevelNamed(_freeFlight)->title)
                                 kicker:L10n(@"menu.free_flight") detail:nil];
    else [_frontEnd fillLoadingCard:_loading level:index];
    [self reportStage:LoadStageStart progress:0];
    atomic_store(&_loadDone, false);
    _loadStartedAt = _time;
    [self reportStage:LoadStageFleet progress:0.05f];
    [self presentOverlay:_loading];
}

// Render thread: the server has sent a mission (ours or a remote host's).
// Precache its assets off-thread, then begin.
- (void)gamestateArrived {
    if (_precaching) return;
    // A remote host may fly a level our campaign does not list: show it as the
    // first mission's card rather than refuse it.
    NSUInteger index = CampaignIndexOfLevel(_client.levelName);
    if (index == NSNotFound && !_freeFlight) index = 0;
    if (_state != HostStateLoading || index != _missionIndex) {
        [_clientView clearMission];
        [self showLoadingCard:index];
    }
    if (self.deathmatch) {
        _gameCenterSession.connectDeadline = 0;
        LANMatchSettings settings = _server.matchSettings;
        if (self.remote) LANMatchSettingsDecode(_client.configStrings[CS_LAN_RULES], &settings);
        [self showDogfightLoadingTitle:settings];
    }
    _precaching = YES;
    [self reportStage:LoadStageSky progress:0.2f];
    dispatch_async(_loadQueue, ^{ [self precacheInBackground]; });
}

// Load queue. The render thread only animates the loading card and pumps
// packets while this runs; the client view isn't drawn.
- (void)precacheInBackground {
    CFTimeInterval t0 = CACurrentMediaTime();
    [_clientView loadMissionAssets:^(float f) { atomic_store(&self->_loadProgress, 0.2f + 0.4f * f); }];
    [self reportStage:LoadStageUpload progress:0.6f];
    NSUInteger uploaded = [self uploadFrom:0.6f to:1.0f];
    [self reportStage:LoadStageReady progress:1];
    NSLog(@"Client: level %@ precached in %.2f s (%lu objects uploaded)", _client.levelName,
          CACurrentMediaTime() - t0, (unsigned long)uploaded);
    atomic_store(&_loadDone, true);
}

// Render thread: attach what the load queue built and start flying.
- (void)finishMission {
    _precaching = NO;
    [_clientView attachMission];
    [_client begin];
    if (!_offscreen && !self.deathmatch && !_freeFlight) [_frontEnd levelStarted:_missionIndex remote:self.remote];
    [_frontEnd flightStarted];
    _state = HostStateFlying;
    [self reveal:0.6];
}

- (void)disconnected:(NSString *)reason remote:(BOOL)remote {
    BOOL gameCenter = _gameCenterSession.match != nil;
    BOOL lan = !gameCenter && (remote || _server.publicHosting);
    BOOL gameCenterResults = _gameCenterSession.results;
    _client.inputSuspended = NO;
    _loading.readyToStart = NO;
    if (_precaching && _state == HostStateLoading) {
        _loadDisconnect = (typeof(_loadDisconnect)){.reason = L10nExpand(reason), .lan = lan, .gameCenter = gameCenter};
        [self closeMultiplayerSession];
        if (!gameCenter) [self connectLocal];
        return;
    }
    _precaching = NO;
    BOOL interruptedMission = [self inLevel] || (_state == HostStateLoading && _booted);
    if (interruptedMission) {
        _state = HostStateMenus;
        _revealing = NO;
        [_clientView clearMission];
        if (!remote && !gameCenter) [self closeMultiplayerSession];
    }
    if (gameCenter) {
        [self closeMultiplayerSession];
        if (!gameCenterResults) {
            [_frontEnd showMainMenu];
            [_gameCenter showMultiplayerNotice:L10nExpand(reason)];
        }
        return;
    }
    [self connectLocal];   // back to our own server
    if (lan) {
        [_frontEnd showBrowser];
        [_frontEnd setBrowserStatus:L10nFormat(@"browser.connection_failed", L10nExpand(reason))];
    } else if (interruptedMission) [self returnFromLocalFlight];
}

- (BOOL)endFlight:(BOOL)success {
    if (_state != HostStateFlying && _state != HostStatePaused) return NO;
    _client.inputSuspended = NO;
    [[GameAudio shared] play:success ? @"ui-success" : @"ui-alert"];
    _state = HostStateMenus;
    if (!self.remote) [_server stop];   // a remote host decides what comes next
    [_client leaveGame];
    [_clientView clearMission];
    [self drawMenuBackdrop];
    return YES;
}

- (void)missionEnded:(BOOL)success results:(NSArray<NSString *> *)results outOfAmmo:(BOOL)outOfAmmo {
    if (self.deathmatch || ![self endFlight:success]) return;
    if (_freeFlight || _offscreen) [self returnFromLocalFlight];
    else [_frontEnd levelEnded:_missionIndex success:success results:results remote:self.remote outOfAmmo:outOfAmmo];
}

- (void)matchEnded:(LANMatchResult)result {
    if (!self.deathmatch) return;
    NSString *arena = _client.levelName;
    if ([self endFlight:YES]) {
        _gameCenterSession.results = _gameCenterSession.match != nil;
        [_frontEnd showMatchResults:result arena:arena hosting:_server.publicHosting gameCenter:_gameCenterSession.results];
    }
}

- (void)pauseFlight {
    _state = HostStatePaused;
    _client.inputSuspended = YES;
#if TARGET_OS_OSX
    _resumeMouse = _input.mouseCaptured;
    _input.mouseCaptured = NO;
    [_input releaseAllKeys];
#endif
    [_pauseMenu showRemote:self.online freeFlight:_freeFlight != nil];
    [self presentOverlay:_pauseMenu];
}

- (void)updatePause:(InputAction)actions {
    switch ([_pauseMenu handle:actions]) {
        case PauseCommandResume:
            _state = HostStateFlying;
            _client.inputSuspended = NO;
            [self presentOverlay:_clientView.hud];
#if TARGET_OS_OSX
            _input.mouseCaptured = _resumeMouse;
#endif
            break;
        case PauseCommandRestart:
            _client.inputSuspended = NO;
            [self restartLocalFlight];
            break;
        case PauseCommandMissions: [self abortToMenu]; break;
        default: break;
    }
}

- (void)abortToMenu {
    BOOL network = self.remote || _server.publicHosting;
    BOOL gameCenter = _gameCenterSession.match != nil;
    _client.inputSuspended = NO;
    [[GameAudio shared] play:@"ui-back"];
    _state = HostStateMenus;
    [_server stop];
    [_client leaveGame];
    [_clientView clearMission];
    [self closeMultiplayerSession];
    if (gameCenter) [_frontEnd showMainMenu];
    else if (network) [_frontEnd showBrowser];
    else [self returnFromLocalFlight];
}

- (void)returnFromLocalFlight {
    if (!_freeFlight) { [_frontEnd levelLeft:_missionIndex]; return; }
    _freeFlight = nil;
    [_frontEnd showMainMenu];
    [_frontEnd showFreeFlights];
}

- (void)restartLocalFlight {
    if (_freeFlight) [self startFreeFlight:_freeFlight];
    else [self startLevel:_missionIndex];
}

#pragma mark - Overlays

// Frame thread. Show next once the current screen has played its exit; if
// another change arrives meanwhile, the newest one wins.
- (void)presentOverlay:(SKScene *)next { [_screens present:next time:_time]; }

#pragma mark - Loop

- (void)renderer:(id<SCNSceneRenderer>)renderer didRenderScene:(SCNScene *)scene atTime:(NSTimeInterval)time {
    [_renderTimings tick:CACurrentMediaTime()];
}

#if TARGET_OS_IOS || TARGET_OS_TV
// SpriteKit calls this on the main thread before updating and drawing the
// overlay. SceneKit's lock protects only the 3D scene; it cannot serialize
// mutations of an overlay that SceneKit renders on a different queue.
- (BOOL)view:(SKView *)view shouldRenderAtTime:(NSTimeInterval)time {
    NSAssert(NSThread.isMainThread, @"The overlay frame belongs to the main thread");
    [SCNTransaction lock];
    [self updateFrameAtTime:time];
    [SCNTransaction unlock];
    if (_booted || _localMode) [_refresh.worldScene bakeWithQueue:_view.commandQueue];
    return YES;
}
#else
// The terrain bake goes on the renderer's queue ahead of the frame.
- (void)renderer:(id<SCNSceneRenderer>)renderer updateAtTime:(NSTimeInterval)time {
    [self captureScreenshots:renderer];
    [self updateFrameAtTime:time];
    if (_booted || _localMode) [_refresh.worldScene bakeWithQueue:renderer.commandQueue];
}
#endif

- (void)applicationResignedActive {
    [_localMode applicationResignedActive];
#if TARGET_OS_IOS || TARGET_OS_TV
    if (_localMode) {
        [_input setFlightInputActive:NO];
        _localControls = NO;
        UIApplication.sharedApplication.idleTimerDisabled = NO;
    }
#endif
}

- (void)updateFrameAtTime:(NSTimeInterval)time {
    [_hostTimings tick:CACurrentMediaTime()];
    float dt = _lastTime > 0 ? (float)(time - _lastTime) : 1.0f / 60.0f;
    _lastTime = time;
    dt = clampf(dt, 0.0005f, 1.0f / 20.0f);
    _time += dt;
    if (!_worldPaused) _worldTime += dt;
    [self advanceFrame:dt];
    BOOL paused = _state == HostStatePaused && !self.online;
    if (_worldPaused != paused) {
        _worldPaused = paused;
        // The menu still renders while SceneKit holds actions and particle simulation.
        _refresh.scene.paused = paused;
    }
}

- (void)advanceFrame:(float)dt {
    if (_localMode) {
        [_refresh beginFrame:_worldTime];
        NSData *pointer = [_input.pointer drain];
        const PointerEvent *events = pointer.bytes;
        for (NSUInteger i = 0; i < pointer.length / sizeof(PointerEvent); ++i)
            ScreenInputDeliver(_localMode.overlay, events[i]);
        [_localMode step:dt controls:[_input poll:dt] actions:[_input consumeActions]];
#if TARGET_OS_IOS || TARGET_OS_TV
        BOOL desired = _localMode.requiresPlayControls;
        if (_localControls != desired) {
            _localControls = desired;
            [_input setFlightInputActive:desired];
            UIApplication.sharedApplication.idleTimerDisabled = desired;
        }
#endif
        return;
    }
    [[GameAudio shared] frame:dt flying:_state == HostStateFlying];
    NSArray<SKNode *> *covers = nil;
    @synchronized (self) { covers = _retiredCovers; _retiredCovers = nil; }
    for (SKNode *cover in covers) [cover removeFromParent];
    [_screens pump:_time];
    [Cmd executeBuffer];
    [self acceptPendingGameCenterMatch];
    [self updateMatchmakingAvailability];

    InputAction actions = [_input consumeActions] | _scriptActions;
    _scriptActions = 0;
    NSData *pointer = [_input.pointer drain];
    if (_screens.changing && _state != HostStateFlying) actions = 0, pointer = nil;   // a screen is on its way out
    // Pointer events go to the screen on show, before it handles this frame's actions.
    const PointerEvent *events = pointer.bytes;
    for (NSUInteger i = 0; i < pointer.length / sizeof(PointerEvent); i++) ScreenInputDeliver(_screens.shown, events[i]);
    ControlState controls = [_input poll:dt];
#if TARGET_OS_OSX
    if (_replaying) controls = _replayControls;
#endif
    if (_testInput.boolValue) {   // a pilot who weaves and fires, for testing prediction
        float t = (float)_worldTime;
        controls.pitch = sinf(t * 0.7f) * 0.8f;
        controls.yaw = sinf(t * 0.4f + 1) * 0.5f;
        controls.roll = sinf(t * 1.1f) * 0.6f;
        controls.throttle = 0.6f + 0.4f * sinf(t * 0.3f);
        controls.boost = fmodf(t, 9) > 7;
        controls.fire = fmodf(t, 3) > 1.5f;
    }
    if (_testHat.value >= 0 && _testHat.value < 8) controls.hat = (int)_testHat.value;
    if (_testFire.boolValue) controls.fire = YES;
    [_client readPackets];
    if (_state != HostStateFlying) {
        // Keep both ends of the connection alive while nothing is flown.
        [_client sendInput:(ControlState){ .hat = -1 } actions:0 dt:dt];
        [_server frame:dt paused:_booted && (_state == HostStateLoading || _state == HostStatePaused) && !self.online];
    }
    [self updateGameCenterMatch:actions];
    if (_state == HostStatePaused) {
        [self updatePause:actions];
        // Only online matches keep drawing new world frames behind the menu.
        if (_state == HostStatePaused && self.online)
            [_client drawWithControls:(ControlState){ .hat = -1 } time:_worldTime dt:dt];
        return;
    }
    if (_state == HostStateLoading) { [self updateLoading:actions]; return; }
    if (_revealing) {
        [self updateReveal];
        if (_state != HostStateFlying) return;
    }
    if (actions & InputActionToggleHelp) { [_clientView.hud toggleHelp]; [[GameAudio shared] play:@"ui-panel"]; }

    if (_state == HostStateMenus) {
        if (actions & InputActionMultiplayer) [self openLANBrowser];
        else [_frontEnd frame:actions];
        return;
    }
    if ((actions & InputActionRestart) && !self.online) { [self restartLocalFlight]; return; }
#if TARGET_OS_TV
    if (!_input.joystickName) { [self pauseFlight]; return; }
#endif
    if (actions & InputActionBack) { [self pauseFlight]; return; }

    [_client sendInput:controls actions:actions dt:dt];
    [_server frame:dt];
    [_client readPackets];                   // this frame's snapshot, over loopback
    if (_state != HostStateFlying) return;   // the mission ended during that frame
    [_client drawWithControls:controls time:_worldTime dt:dt];
}

@end
