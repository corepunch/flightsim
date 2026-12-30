#import <TargetConditionals.h>
#if TARGET_OS_IOS || TARGET_OS_TV
#import <UIKit/UIKit.h>
#import "App.h"
#import "Common.h"
#import "Server.h"
#import "Shared.h"
#if TARGET_OS_TV
#import "UI.h"
#import <GameController/GameController.h>

// Keep the gamepad requirement visible through launch and disconnection.
// The Siri Remote remains available to leave for Apple TV Settings.
@interface TVControllerGate : SKView
- (instancetype)initWithInput:(Input *)input;
- (void)refresh;
@property (nonatomic, copy) void (^connectionChanged)(BOOL connected);
@end

@implementation TVControllerGate {
    Input *_input;
    CGSize _size;
    UIEdgeInsets _insets;
}

- (instancetype)initWithInput:(Input *)input {
    if ((self = [super initWithFrame:CGRectZero])) {
        _input = input;
        self.userInteractionEnabled = NO;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.accessibilityViewIsModal = YES;
        self.preferredFramesPerSecond = 15;
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserver:self selector:@selector(controllerChanged:) name:GCControllerDidConnectNotification object:nil];
        [center addObserver:self selector:@selector(controllerChanged:) name:GCControllerDidDisconnectNotification object:nil];
        [self refresh];
    }
    return self;
}

- (void)controllerChanged:(NSNotification *)note {
    // Input owns the connected controller and updates its snapshot first.
    dispatch_async(dispatch_get_main_queue(), ^{ [self refresh]; });
}

- (void)refresh {
    BOOL connected = _input.joystickName != nil;
    self.hidden = connected;
    self.paused = connected;
    if (self.connectionChanged) self.connectionChanged(connected);
    if (!connected) [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = TVInterfaceSize(self.bounds.size);
    UIEdgeInsets safe = TVInterfaceInsets(self.safeAreaInsets, self.bounds.size);
    if (self.hidden || CGSizeEqualToSize(size, CGSizeZero) ||
        (CGSizeEqualToSize(size, _size) && UIEdgeInsetsEqualToEdgeInsets(safe, _insets))) return;
    _size = size;
    _insets = safe;
    SKScene *scene = [[SKScene alloc] initWithSize:size];
    scene.scaleMode = SKSceneScaleModeAspectFit;
    scene.backgroundColor = UIColorWithOpacity(UIBackground, 1);
    [scene addChild:[UIScreenView screenNamed:@"controller" size:size insets:safe values:@{
        @"game": NSBundle.mainBundle.infoDictionary[@"CFBundleDisplayName"],
        @"controller": GamepadConnectionReport(),
    } delegate:nil]];
    [self presentScene:scene];
}

- (void)safeAreaInsetsDidChange {
    [super safeAreaInsetsDidChange];
    [self setNeedsLayout];
}
@end

@interface FlightControllerView : UIView
@end
@implementation FlightControllerView
- (BOOL)canBecomeFirstResponder { return YES; }
@end
#endif

#if TARGET_OS_TV
@interface FlightViewController : GCEventViewController
@property (nonatomic) BOOL gamepadConnected;
#else
@interface FlightViewController : UIViewController
#endif
@end

@implementation FlightViewController
#if TARGET_OS_TV
- (void)setGamepadConnected:(BOOL)connected {
    _gamepadConnected = connected;
    self.controllerUserInteractionEnabled = !connected;
    if (connected && self.view.window) [self.view becomeFirstResponder];
    else if (!connected && self.view.isFirstResponder) [self.view resignFirstResponder];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.gamepadConnected) [self.view becomeFirstResponder];
}
#endif
#if TARGET_OS_IOS
- (BOOL)prefersStatusBarHidden { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    // Use the same supported orientations for the system launch screen and gameplay.
    NSArray *names = [NSBundle.mainBundle objectForInfoDictionaryKey:@"UISupportedInterfaceOrientations"];
    UIInterfaceOrientationMask mask = 0;
    if ([names containsObject:@"UIInterfaceOrientationPortrait"]) mask |= UIInterfaceOrientationMaskPortrait;
    if ([names containsObject:@"UIInterfaceOrientationPortraitUpsideDown"]) mask |= UIInterfaceOrientationMaskPortraitUpsideDown;
    if ([names containsObject:@"UIInterfaceOrientationLandscapeLeft"]) mask |= UIInterfaceOrientationMaskLandscapeLeft;
    if ([names containsObject:@"UIInterfaceOrientationLandscapeRight"]) mask |= UIInterfaceOrientationMaskLandscapeRight;
    return mask ?: UIInterfaceOrientationMaskLandscape;
}
#endif
@end

@interface IOSSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) Host *host;
@property (nonatomic, strong) GameView *gameView;
@property (nonatomic, strong) MobileGameSurface *mobileSurface;
@property (nonatomic, strong) Input *input;
#if TARGET_OS_TV
@property (nonatomic, strong) TVControllerGate *controllerGate;
#endif
@end

@implementation IOSSceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session
      options:(UISceneConnectionOptions *)options {
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    UIWindowScene *windowScene = (UIWindowScene *)scene;
    self.window = [[UIWindow alloc] initWithWindowScene:windowScene];
    Input *input=self.input=[Input new];
    Class hostClass=EngineHostClass();
    NSDictionary *presentation=JSONObject(FSGameManifest(FSGame()),@"presentation");
    if ([hostClass isSubclassOfClass:LocalHost.class] &&
        (JSONBool(presentation,@"metalWorld",NO) || JSONBool(presentation,@"metalCity",NO))) {
        self.mobileSurface=[[MobileGameSurface alloc] initWithFrame:self.window.bounds device:MTLCreateSystemDefaultDevice()];
        if (self.mobileSurface) {
            self.mobileSurface.input=input;
            self.host=[(LocalHost *)[hostClass alloc] initWithMobileSurface:self.mobileSurface input:input];
            if (!self.host) {
                // A game owning its own view controller must still be able
                // to install it. Never present an unowned MTKView.
                NSLog(@"Could not initialize the Metal local game presenter");
                self.mobileSurface=nil;
            }
        }
    }
    GameView *view=nil;
    if (!self.mobileSurface) {
        view=[[GameView alloc] initWithFrame:self.window.bounds
                                   options:@{SCNPreferredRenderingAPIKey:@(SCNRenderingAPIMetal)}];
        view.input=input;
        self.gameView=view;
        self.host=[[hostClass alloc] initWithView:view input:input];
    }
    UIViewController *root = self.host.rootViewController;
    if (root) {
        self.window.rootViewController = root;
        [self.window makeKeyAndVisible];
        return;
    }
#if TARGET_OS_TV
    UIView *container = [[FlightControllerView alloc] initWithFrame:self.window.bounds];
#else
    UIView *container = [[UIView alloc] initWithFrame:self.window.bounds];
#endif
    UIView *gameView=self.mobileSurface ?: (UIView *)view;
    gameView.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    [container addSubview:gameView];
    [container addSubview:self.mobileSurface ? self.mobileSurface.overlayView : view.overlayView];
#if TARGET_OS_TV
    self.controllerGate = [[TVControllerGate alloc] initWithInput:input];
    self.controllerGate.frame = container.bounds;
    [container addSubview:self.controllerGate];
#endif
    FlightViewController *controller = [FlightViewController new];
    controller.view = container;
#if TARGET_OS_TV
    __weak FlightViewController *weakController = controller;
    self.controllerGate.connectionChanged = ^(BOOL connected) {
        weakController.gamepadConnected = connected;
    };
    [self.controllerGate refresh];
#endif
    self.window.rootViewController = controller;
    [self.window makeKeyAndVisible];
}

// Pause the HUD frame clock while inactive. Scene modes resume their own gameplay.
- (void)setRendering:(BOOL)on {
    if (self.mobileSurface) {
        if (!on) self.mobileSurface.playing=NO;
        if (!self.host.rootViewController) self.mobileSurface.overlayView.paused=!on;
        return;
    }
    GameView *view = self.gameView;
    if (self.host.rootViewController && on) return; // The mode may still be in a menu or paused.
    if (!self.host.rootViewController) view.overlayView.paused = !on;
    view.rendersContinuously = on;
    view.playing = on;
}

- (void)sceneDidBecomeActive:(UIScene *)scene {
    [self setRendering:YES];
#if TARGET_OS_TV
    [self.input setApplicationActive:YES];
    [self.controllerGate refresh];
#endif
    [self.host applicationBecameActive];
}
- (void)sceneWillResignActive:(UIScene *)scene {
#if TARGET_OS_TV
    [self.input setApplicationActive:NO];
#endif
    [self.host applicationResignedActive];
    [self setRendering:NO];
}
- (void)sceneDidDisconnect:(UIScene *)scene {
    [self setRendering:NO];
    if (self.mobileSurface) self.mobileSurface.overlayView.delegate=nil;
    else if (!self.host.rootViewController) self.gameView.overlayView.delegate=nil;
}
@end

@interface IOSAppDelegate : UIResponder <UIApplicationDelegate>
@end
@implementation IOSAppDelegate
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        // Console: +set <cvar> <value> ... +map 3 as scheme or simctl launch
        // arguments. Sets apply now; the rest once the game has booted.
        [Cmd setArguments:NSProcessInfo.processInfo.arguments];
        [Cmd executeEarlyCommands];
        EngineRegisterPackages(EngineRegistry.shared);
        GameLoaderSelectGame();
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(IOSAppDelegate.class));
    }
}
#endif
