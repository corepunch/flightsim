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

@implementation MenuNavigationController
- (void)viewDidLoad {
    [super viewDidLoad];
    [self setNavigationBarHidden:YES animated:NO];
    self.interactivePopGestureRecognizer.delegate = self;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
}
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
