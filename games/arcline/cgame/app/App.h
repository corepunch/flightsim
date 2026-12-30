#import <UIKit/UIKit.h>
#import <SceneKit/SceneKit.h>
#import <GameController/GameController.h>

NS_ASSUME_NONNULL_BEGIN

@class RaceConfig, RaceResult, ResultLine, NetResult, TrackDefinition, CareerRaceStory;

@class GameScene, GameViewController, MobileGameSurface;

// MARK: - MenuNavigationController
// Provides system menu navigation with a hidden bar and edge-swipe back.
@interface MenuNavigationController : UINavigationController<UIGestureRecognizerDelegate>
@property(nonatomic, strong, nullable) SCNView *gameView;
@property(nonatomic, strong, nullable) MobileGameSurface *surface;
@property(atomic, weak, nullable) GameScene *race;
@property(nonatomic, weak, nullable) GameViewController *driver;
@end

// MARK: - RaceGameAudio
// Owns the soundtrack and the player's effects on the main thread.
@interface RaceGameAudio : NSObject
@property(class, nonatomic, readonly) RaceGameAudio *shared;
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
- (void)appActive;
- (void)appInactive;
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
