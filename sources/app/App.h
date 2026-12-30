#pragma once

#import <SceneKit/SceneKit.h>
#import <SpriteKit/SpriteKit.h>
#import <TargetConditionals.h>
#import "Input.h"
#import "Net.h"

#if TARGET_OS_OSX
/// AppKit keyboard, pointer, gestures and focus. The same logical overlay
/// receives input whether SceneKit or the final-drawable backend displays it.
@interface DesktopControlsView : NSView
@property(nonatomic,strong) Input *input;
@property(nonatomic,strong) id inputScreen;
- (void)releaseMouse;
@end
#endif

// MARK: - GameView

// SCNView that routes platform controls to Input and taps/clicks to the front end.
@interface GameView : SCNView
@property (nonatomic, strong) Input *input;
#if TARGET_OS_IOS || TARGET_OS_TV
// SpriteKit owns the overlay's main-thread update and draw cycle separately
// from SceneKit's background rendering queue.
@property (nonatomic, readonly) SKView *overlayView;
@property (nonatomic, strong) SKScene *overlayScene;
- (UIImage *)snapshotWithOverlay;   // main thread: captures both rendering views
// Gives a front-end screen or the HUD this view's safe area. Main thread.
- (void)applySafeAreaTo:(SKScene *)scene;
#else
- (void)releaseMouse;
#endif
@end

#if TARGET_OS_IOS || TARGET_OS_TV
@class SceneKitRefresh, WorldScene;
@interface MobileGameControls : UIView
@property(nonatomic,strong) Input *input;
@property(nonatomic,readonly) SKView *overlayView;
@property(nonatomic,strong) SKScene *overlayScene;
- (void)applySafeAreaTo:(SKScene *)scene;
@end

@interface MobileGameSurface : MobileGameControls
- (instancetype)initWithFrame:(CGRect)frame device:(id<MTLDevice>)device;
@property(nonatomic,readonly) id<MTLDevice> device;
@property(nonatomic,readonly) id<MTLCommandQueue> commandQueue;
@property(nonatomic,weak) SceneKitRefresh *refresh;
@property(nonatomic,readonly) SCNRenderer *worldRenderer;
// Set supportsWorldPass on the world before assigning it here.
@property(nonatomic,weak) WorldScene *worldScene;
// Scene modes own playback. LocalGameMode frames come from the overlay clock.
@property(nonatomic,getter=isPlaying) BOOL playing;
@property(nonatomic,copy) void (^advance)(NSTimeInterval time,CGSize points,CGSize pixels);
- (void)drawWorldAtTime:(NSTimeInterval)time;
@end
#endif

// MARK: - Game Center

@class GKMatch;

// One private GameKit connection. The frame thread polls datagrams and the
// disconnect flag while GameKit delivers them from its delegate callbacks.
enum { GameCenterPilotCount = 2 };
@interface GameCenterMatch : NSObject <NetTransport>
- (instancetype)initWithMatch:(GKMatch *)match;
@property (nonatomic, readonly) NetAddress *opponent;
@property (nonatomic, readonly) NSString *pilotName;
@property (nonatomic, readonly, getter=isHosting) BOOL hosting;
@property (atomic, readonly, getter=isDisconnected) BOOL disconnected;
- (void)close;
@end

// Owns Game Center authentication, dashboards and matchmaking on the main thread.
@interface GameCenter : NSObject
- (instancetype)initWithView:(SCNView *)view;
- (BOOL)available;
- (void)start;
- (void)showLeaderboard;
- (void)showMatchmaker;
- (void)setMatchmakingAllowed:(BOOL)allowed;
- (void)showMultiplayerNotice:(NSString *)message;
@property (nonatomic, copy) void (^matchFound)(GameCenterMatch *match);
// The names of the friends who have reached each campaign mission, by mission,
// from their Pilot Score entries; nil until they are read. Any thread may read it.
@property (atomic, copy) NSArray<NSArray<NSString *> *> *missionFriends;
@end

// Synchronizes progress with the signed-in player's iCloud Documents storage.
// The GameKit session and callbacks are owned by the main thread.
@interface CloudSaves : NSObject
- (void)requestSync;
@end

// MARK: - Store receipt

// Extracts active product identifiers from a receipt or its ASN.1 payload.
NSSet<NSString *> *StoreReceiptProducts(NSData *receipt);
NSSet<NSString *> *StoreReceiptPayloadProducts(NSData *payload);

// MARK: - Store purchases

#if TARGET_OS_IOS
// Observes App Store transactions and delivers purchases on the main thread.
@interface KestrelPurchases : NSObject
+ (void)start;
+ (void)startWithCreditDelivery:(BOOL (^)(NSInteger amount, uint64_t transaction))delivery;
+ (void)startWithCreditIdentifierDelivery:(BOOL (^)(NSInteger amount, NSString *identifier))delivery;
+ (void)refresh;
+ (BOOL)ownsCampaign;
+ (BOOL)ownsHosting;
+ (void)buyCreditsFrom:(UIViewController *)presenter completion:(void (^)(NSInteger result))completion;
+ (void)creditPriceWithCompletion:(void (^)(NSString *price))completion;
+ (void)offerCampaignFrom:(UIViewController *)presenter labels:(NSArray<NSString *> *)labels;
+ (void)offerHostingFrom:(UIViewController *)presenter labels:(NSArray<NSString *> *)labels;
@end
#endif

// MARK: - Store rating

// Asks the system for the App Store's own rating sheet over the game. The
// system decides whether it shows (at most three times a year, never in
// TestFlight) and does not say, so NO only means there was no window to ask in.
BOOL StoreRatingRequest(void);

// MARK: - Local mode
@class SceneKitRefresh, DesktopFinalSurface;
@protocol FXPolygonHUD;
// Native single-player modes share the platform view, input, overlays and
// render backend, and own only their simulation and presentation.
@protocol LocalGameMode <NSObject>
- (instancetype)initWithRefresh:(SceneKitRefresh *)refresh size:(CGSize)size;
@property(nonatomic, readonly) SKScene<ScreenInput> *overlay;
@property(nonatomic, readonly) BOOL requiresPlayControls;
#if TARGET_OS_IOS
@property(nonatomic, readonly) InputTouchLayout touchLayout;
#endif
- (void)step:(float)dt controls:(ControlState)controls actions:(InputAction)actions;
- (void)applicationResignedActive;
#if TARGET_OS_OSX
@optional
@property(nonatomic, readonly) BOOL usesRelativeMouseLook;
- (instancetype)initWithPolygonRefresh:(SceneKitRefresh *)refresh size:(CGSize)size;
@property(nonatomic, readonly) id<FXPolygonHUD,ScreenInput> polygonHUD;
#endif
@end

#if TARGET_OS_IOS || TARGET_OS_TV
// UIKit games with SceneKit physics step on the renderer queue. The host owns
// the clock and view, while the mode supplies navigation and the active scene.
@protocol SceneGameMode <NSObject>
- (instancetype)initWithGameView:(GameView *)view;
@property(nonatomic, readonly) UIViewController *rootViewController;
- (void)step:(float)dt;
- (void)didSimulatePhysics:(id<SCNSceneRenderer>)renderer atTime:(NSTimeInterval)time;
- (void)applicationResignedActive;
- (void)applicationBecameActive;
@optional
- (instancetype)initWithMobileSurface:(MobileGameSurface *)surface;
@end
#endif

// MARK: - Host

// Bounded timing samples keep the render callback cheap. Reports distinguish
// host/HUD cadence from SceneKit submissions; GPU timing still comes from Metal.
@interface FrameTimings : NSObject
- (void)tick:(double)time;
- (void)report:(NSString *)name reset:(BOOL)reset;
@end

// Both app hosts share the platform callbacks, frame clock and offscreen playback.
@interface Host : NSObject <SCNSceneRendererDelegate, SKViewDelegate> {
    __weak SCNView *_view;
    Input *_input;
    SceneKitRefresh *_refresh;
    FrameTimings *_hostTimings, *_renderTimings;
    double _time, _worldTime;
    BOOL _booted, _offscreen;
    InputAction _scriptActions;
#if TARGET_OS_OSX
    ControlState _replayControls;
    BOOL _replaying;
#endif
}
- (instancetype)initWithView:(SCNView *)view input:(Input *)input;
- (void)advanceFrame:(float)dt;
- (void)applicationResignedActive;
- (BOOL)worldPaused;
#if TARGET_OS_IOS || TARGET_OS_TV
@property(nonatomic, readonly) UIViewController *rootViewController;
- (void)applicationBecameActive;
#endif
#if TARGET_OS_OSX
+ (int)renderPlay:(CGSize)size firstFrame:(int)first count:(int)count;
+ (int)runDedicated:(int)mission;
+ (id<NSApplicationDelegate>)previewDelegate:(int)argc arguments:(const char **)argv;
- (void)captureScreenshots:(id<SCNSceneRenderer>)renderer;
- (void)prepareReplay;
- (void)finishReplay;
- (BOOL)readyForReplay;
- (SKScene *)currentOverlay;
#endif
@end

@interface LocalHost : Host
#if TARGET_OS_IOS || TARGET_OS_TV
- (instancetype)initWithMobileSurface:(MobileGameSurface *)surface input:(Input *)input;
#endif
#if TARGET_OS_OSX
+ (BOOL)canUseFinalColorHUD;
+ (BOOL)usesPolygonHUD;
- (instancetype)initWithSurface:(DesktopFinalSurface *)surface controls:(DesktopControlsView *)controls input:(Input *)input;
#endif
@end

@interface CampaignHost : Host
@end

// Generated alongside EngineRegisterPackages. The reference is resolved at link time.
Class EngineHostClass(void);
