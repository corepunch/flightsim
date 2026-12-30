#import <Foundation/Foundation.h>
#import <SceneKit/SceneKit.h>
#import "../car/Car.h"
#import "../track/Track.h"
#import "../net/Net.h"

NS_ASSUME_NONNULL_BEGIN

@class CircuitEvent;

// MARK: - Entrant
// Someone on the grid besides the player.
@interface Entrant : NSObject<NSCopying>
@property(nonatomic, copy) NSString *name;
@property(nonatomic, strong) CarDesign *design;
- (instancetype)initWithName:(NSString *)name design:(CarDesign *)design;
@end

// MARK: - OnlineRaceEntry
// One network racer in grid order.
@interface OnlineRaceEntry : NSObject<NSCopying>
@property(nonatomic) uint8_t id;
@property(nonatomic, copy) NSString *name;
@property(nonatomic, strong) CarDesign *design;
@property(nonatomic) BOOL remote;
- (instancetype)initWithID:(uint8_t)identifier
                      name:(NSString *)name
                    design:(CarDesign *)design
                    remote:(BOOL)remote;
@end

// MARK: - OnlineRace
// A networked race, with entries ordered by car id.
@interface OnlineRace : NSObject
@property(nonatomic, readonly) RaceClient *client;
@property(nonatomic, readonly, copy) NSArray<OnlineRaceEntry *> *entries;
- (instancetype)initWithClient:(RaceClient *)client entries:(NSArray<OnlineRaceEntry *> *)entries;
@end

// MARK: - RaceConfig
// The circuit, racers, rules and assists for a race.
@interface RaceConfig : NSObject<NSCopying>
@property(nonatomic, strong) TrackDefinition *definition;
@property(nonatomic, strong) CarDesign *player;
@property(nonatomic, copy) NSString *playerName;
@property(nonatomic, copy) NSArray<Entrant *> *rivals;
@property(nonatomic) NSInteger laps, difficulty;
@property(nonatomic) BOOL isStreetRace, assist;
@property(nonatomic) float playerBoostMultiplier;
@property(nonatomic, strong, nullable) OnlineRace *online;
- (instancetype)initWithDefinition:(TrackDefinition *)definition carIndex:(NSInteger)carIndex;
- (instancetype)initWithDefinition:(TrackDefinition *)definition
                            player:(CarDesign *)player
                            rivals:(NSArray<Entrant *> *)rivals;
- (instancetype)initWithDefinition:(TrackDefinition *)definition
                            player:(CarDesign *)player
                             event:(CircuitEvent *)event;
@end

// MARK: - RaceStanding
// A racer's finish time and display colour.
@interface RaceStanding : NSObject<NSCopying>
@property(nonatomic, copy) NSString *name;
@property(nonatomic) simd_float3 color;
@property(nonatomic) BOOL isPlayer;
@property(nonatomic, copy, nullable) NSNumber *time;
- (instancetype)initWithName:(NSString *)name
                       color:(simd_float3)color
                    isPlayer:(BOOL)isPlayer
                        time:(nullable NSNumber *)time;
@end

// MARK: - RaceResult
// The player's finish and race standings.
@interface RaceResult : NSObject<NSCopying>
@property(nonatomic) NSInteger position;
@property(nonatomic) float time;
@property(nonatomic, copy, nullable) NSNumber *bestLap;
@property(nonatomic) BOOL isRecord;
@property(nonatomic, copy) NSArray<RaceStanding *> *standings;
- (instancetype)initWithPosition:(NSInteger)position
                            time:(float)time
                         bestLap:(nullable NSNumber *)bestLap
                        isRecord:(BOOL)isRecord
                       standings:(NSArray<RaceStanding *> *)standings;
@end

// MARK: - RaceEvent
// A countdown, collision, landing, boost, lap or finished-race event.
typedef NS_ENUM(NSInteger, RaceEventKind) {
    RaceEventKindCountdown,
    RaceEventKindCollision,
    RaceEventKindHardLanding,
    RaceEventKindBoost,
    RaceEventKindLap,
    RaceEventKindFinished
};
@interface RaceEvent : NSObject
@property(nonatomic, readonly) RaceEventKind kind;
@property(nonatomic, readonly) NSInteger countdown, lapsLeft;
@property(nonatomic, readonly) float strength, time;
@property(nonatomic, readonly) BOOL best;
@property(nonatomic, readonly, nullable) RaceResult *result;
+ (instancetype)countdown:(NSInteger)value;
+ (instancetype)collision:(float)strength;
+ (instancetype)hardLanding:(float)strength;
+ (instancetype)boost;
+ (instancetype)lapTime:(float)time best:(BOOL)best lapsLeft:(NSInteger)lapsLeft;
+ (instancetype)finished:(RaceResult *)result;
@end

// MARK: - HUDDot
// A minimap dot in normalized coordinates.
typedef struct {
    simd_float2 position;
    simd_float3 color;
    BOOL isPlayer;
} HUDDot;

// MARK: - HUDState
// What the HUD shows, copied out once a frame.
@interface HUDState : NSObject<NSCopying>
@property(nonatomic) float speedKMH, skidding, raceTime, lapTime;
@property(nonatomic) NSInteger lap, laps, position, count;
@property(nonatomic) BOOL engineRunning, boosting, racing;
@property(nonatomic, copy, nullable) NSNumber *bestLap;
@property(nonatomic, copy) NSData *dots;
@end

// MARK: - Records
// Best laps per circuit, kept in user defaults.
NSNumber *_Nullable RecordsBestLapFor(TrackDefinition *definition);
void RecordsSetBestLap(float time, TrackDefinition *definition);

// MARK: - GameSceneDebugDriver
// Debug stand-ins for the player, with periodic telemetry.
typedef NS_ENUM(NSInteger, GameSceneDebugDriver) {
    GameSceneDebugDriverRival,
    GameSceneDebugDriverHandsOff,
    GameSceneDebugDriverCasual,
    GameSceneDebugDriverFilming
};
NSString *GameSceneDebugDriverString(GameSceneDebugDriver driver);
BOOL GameSceneDebugDriverFromString(NSString *string, GameSceneDebugDriver *driver);

// MARK: - GameScene
// Owns the scene, cars, camera and race, running from SceneKit's render callback.
@class WorldScene;
@interface GameScene : NSObject<SCNSceneRendererDelegate, SCNPhysicsContactDelegate>
@property(nonatomic, readonly) SCNScene *scene;
@property(nonatomic, readonly) WorldScene *worldScene;
@property(nonatomic, readonly) TrackPath *track;
@property(nonatomic, readonly) RaceConfig *config;
@property(nonatomic, readonly, copy) NSArray<Car *> *cars;
@property(nonatomic, readonly) SCNNode *cameraNode;
@property(nonatomic) CarInput controls;
@property(nonatomic) BOOL autoDrive;
@property(nonatomic, copy, nullable) NSNumber *debugDriver;
@property(nonatomic, readonly) HUDState *hud;
- (NSArray<RaceEvent *> *)drainEvents;
- (instancetype)initWithConfig:(RaceConfig *)config;
- (instancetype)initWithConfig:(RaceConfig *)config commandQueue:(nullable id<MTLCommandQueue>)queue;
- (instancetype)initWithDefinition:(TrackDefinition *)definition audio:(BOOL)audio;
- (void)advanceFrame:(float)dt;
- (void)restart;
- (void)setActive:(BOOL)active;
@end

NS_ASSUME_NONNULL_END
