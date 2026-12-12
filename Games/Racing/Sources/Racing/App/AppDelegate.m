#import "../Racing.h"

@implementation AppDelegate
@end

@implementation AppSceneDelegate {
    GameAudio *_audio;
}
- (void)scene:(UIScene *)scene
    willConnectToSession:(UISceneSession *)session
                 options:(UISceneConnectionOptions *)options {
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    UIWindow *window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    if ([TrackVideoRecorder runFromLaunchArguments]) {
        window.rootViewController = [UIViewController new];
    } else {
        _audio = GameAudio.shared;
        [ArclineStore.shared start];
        window.rootViewController =
            [[MenuNavigationController alloc] initWithRootViewController:[MenuViewController new]];
    }
    self.window = window;
    [window makeKeyAndVisible];
}
- (void)sceneDidBecomeActive:(UIScene *)scene {
    [_audio setSceneActive:YES];
}
- (void)sceneWillResignActive:(UIScene *)scene {
    [_audio setSceneActive:NO];
}
@end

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
