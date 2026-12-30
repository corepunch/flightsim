#import "Racing.h"
#import "App.h"

// MARK: - Arcline

@interface ArclineMode : NSObject <SceneGameMode>
@end

@implementation ArclineMode {
    MenuNavigationController *_menu;
    UIViewController *_root;
    RaceGameAudio *_audio;
}

- (instancetype)initWithGameView:(GameView *)view {
    return [self initWithGameView:view surface:nil];
}
- (instancetype)initWithMobileSurface:(MobileGameSurface *)surface {
    return [self initWithGameView:nil surface:surface];
}
- (instancetype)initWithGameView:(GameView *)view surface:(MobileGameSurface *)surface {
    if ((self = [super init])) {
        if ([TrackVideoRecorder runFromLaunchArguments]) {
            _root = [UIViewController new];
        } else {
            _audio = RaceGameAudio.shared;
            _menu = [[MenuNavigationController alloc] initWithRootViewController:[MenuViewController new]];
            _menu.gameView = view;
            _menu.surface = surface;
            _root = _menu;
        }
    }
    return self;
}

- (UIViewController *)rootViewController { return _root; }
- (void)step:(float)dt { [_menu.race advanceFrame:dt]; }
- (void)didSimulatePhysics:(id<SCNSceneRenderer>)renderer atTime:(NSTimeInterval)time {
    [_menu.race renderer:renderer didSimulatePhysicsAtTime:time];
}
- (void)applicationBecameActive {
    [_audio setSceneActive:YES];
    [_menu.driver appActive];
}
- (void)applicationResignedActive {
    [_menu.driver appInactive];
    [_audio setSceneActive:NO];
}
@end

void ArclineRegister(EngineRegistry *registry) {
    [registry addLocalGame:@"Arcline" modeClass:ArclineMode.class];
}

// MARK: - Menu navigation

@implementation MenuNavigationController {
#if !TARGET_OS_TV
    NSTimer *_gamepadMenuTimer;
    BOOL _aWasPressed;
#endif
}
- (void)viewDidLoad {
    [super viewDidLoad];
    [self setNavigationBarHidden:YES animated:NO];
#if !TARGET_OS_TV
    self.interactivePopGestureRecognizer.delegate = self;
#endif
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
}
#if !TARGET_OS_TV
// UIKit routes Apple TV's focused controls. On touch platforms, a real pad's A
// button also activates the same visible default action, once per press.
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    _aWasPressed = [self gamepadAPressed];
    if (_gamepadMenuTimer) return;
    __weak typeof(self) weak = self;
    _gamepadMenuTimer = [NSTimer timerWithTimeInterval:1.0 / 60 repeats:YES
        block:^(__unused NSTimer *timer) { [weak updateGamepadMenu]; }];
    [NSRunLoop.mainRunLoop addTimer:_gamepadMenuTimer forMode:NSRunLoopCommonModes];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_gamepadMenuTimer invalidate];
    _gamepadMenuTimer = nil;
}
- (void)dealloc {
    [_gamepadMenuTimer invalidate];
}
- (BOOL)gamepadAPressed {
    for (GCController *controller in GCController.controllers)
        if (controller.extendedGamepad.buttonA.isPressed) return YES;
    return NO;
}
- (void)updateGamepadMenu {
    BOOL pressed = [self gamepadAPressed];
    BOOL advanced = pressed && !_aWasPressed;
    _aWasPressed = pressed;
    if (!advanced || UIApplication.sharedApplication.applicationState != UIApplicationStateActive ||
        !self.viewIfLoaded.window || self.presentedViewController) return;
    UIViewController *top = self.topViewController;
    if ([top isKindOfClass:ScreenController.class]) [(ScreenController *)top activateDefaultAction];
}
#endif
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    return self.viewControllers.count > 1;
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskLandscape;
}
- (BOOL)prefersStatusBarHidden {
    return YES;
}
- (BOOL)prefersHomeIndicatorAutoHidden {
    return YES;
}
- (UIViewController *)childViewControllerForStatusBarHidden {
    return self.topViewController;
}
@end
