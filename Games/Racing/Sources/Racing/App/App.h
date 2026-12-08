#import <UIKit/UIKit.h>
#import <GameController/GameController.h>

NS_ASSUME_NONNULL_BEGIN

@class RaceConfig, RaceResult, ResultLine, NetResult, TrackDefinition, CareerRaceStory;

// MARK: - AppDelegate
// Receives application lifecycle events.
@interface AppDelegate : UIResponder<UIApplicationDelegate>
@end

// MARK: - AppSceneDelegate
// Creates the scene window and starts the menu or offline recorder.
@interface AppSceneDelegate : UIResponder<UIWindowSceneDelegate>
@property(nonatomic, strong, nullable) UIWindow *window;
@end

// MARK: - MenuNavigationController
// Provides system menu navigation with a hidden bar and edge-swipe back.
@interface MenuNavigationController : UINavigationController<UIGestureRecognizerDelegate>
@end

// MARK: - GameAudio
// Owns the soundtrack and the player's effects on the main thread.
@interface GameAudio : NSObject
@property(class, nonatomic, readonly) GameAudio *shared;
@property(nonatomic) BOOL isEnabled;
- (void)setSceneActive:(BOOL)active;
- (void)startRace;
- (void)endRace;
- (void)setRacePaused:(BOOL)paused;
- (void)updateCarSpeed:(float)speed
              skidding:(float)skidding
              boosting:(BOOL)boosting
         engineRunning:(BOOL)engineRunning;
- (void)playImpactStrength:(float)strength;
@end

// MARK: - GameViewController
// Hosts the race scene, controls, HUD and results.
@interface GameViewController : GCEventViewController
@property(nonatomic, copy, nullable) NSArray<ResultLine *> * (^onFinish)(RaceResult *result);
@property(nonatomic, strong, nullable) CareerRaceStory *careerStory;
@property(nonatomic) BOOL allowsRetry;
@property(nonatomic, copy, nullable) NSArray<ResultLine *> * (^onOnlineResults)(NSArray<NetResult *> *results)
    ;
@property(nonatomic, copy, nullable) void (^onLeave)(void);
@property(nonatomic) BOOL autoDrive;
@property(nonatomic, copy, nullable) NSNumber *debugDriver;
- (instancetype)initWithConfig:(RaceConfig *)config;
- (void)startIn:(UIWindow *)window;
- (void)connectionLost:(NSString *)reason;
@end

// MARK: - TrackVideoRecorder
// Renders offline track videos and stills.
@interface TrackVideoRecorder : NSObject
+ (BOOL)runFromLaunchArguments;
+ (BOOL)record:(TrackDefinition *)definition
         index:(NSInteger)index
           dir:(NSURL *)dir
       seconds:(double)seconds
          size:(CGSize)size
           fps:(int32_t)fps
         error:(NSError *_Nullable *_Nullable)error;
@end

NS_ASSUME_NONNULL_END
