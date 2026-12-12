#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "../Car/Car.h"

NS_ASSUME_NONNULL_BEGIN

// MARK: - RacePrizes
// Awards fixed credits for LAN finishes.
NSInteger RacePrizesLAN(NSInteger position, BOOL finished);

// MARK: - CarClass
// Performance index classes cap races to comparable cars.
typedef NS_ENUM(NSInteger, CarClass) { CarClassD, CarClassC, CarClassB, CarClassA, CarClassS };
NSArray<NSNumber *> *CarClassAllCases(void);
NSInteger CarClassCap(CarClass carClass);
NSString *CarClassLetter(CarClass carClass);
simd_float3 CarClassColor(CarClass carClass);
CarClass CarClassFromIndex(NSInteger index);
float CarClassBudget(CarClass carClass);

// MARK: - CarSpec
// Adds performance index and class to car specifications.
@interface CarSpec (Economy)
@property(nonatomic, readonly) NSInteger index;
@property(nonatomic, readonly) CarClass carClass;
@end

// MARK: - UpgradeKind
// The four performance upgrades, one per rating.
typedef NS_ENUM(NSInteger, UpgradeKind) {
    UpgradeKindDrive,
    UpgradeKindCore,
    UpgradeKindGrip,
    UpgradeKindPlating
};
NSArray<NSNumber *> *UpgradeKindAllCases(void);
extern const NSInteger UpgradeKindMaxLevel;
extern const float UpgradeKindStep;
NSString *UpgradeKindTitle(UpgradeKind kind);
NSString *UpgradeKindDetail(UpgradeKind kind);
NSString *UpgradeKindSymbol(UpgradeKind kind);
NSInteger UpgradeKindStat(UpgradeKind kind);
NSInteger UpgradeKindPrice(UpgradeKind kind, NSInteger level);

// MARK: - Blueprint
// Everything needed to generate a car design.
typedef struct {
    uint64_t seed;
    NSInteger focus;
    float hue, budget;
} Blueprint;
Blueprint BlueprintMake(uint64_t seed, NSInteger focus, float hue, float budget);
CarDesign *BlueprintDesign(Blueprint blueprint);

// MARK: - Loadout
// A generated car or a custom build with performance upgrades.
@interface Loadout : NSObject<NSCopying>
@property(nonatomic) BOOL hasBlueprint;
@property(nonatomic) Blueprint blueprint;
@property(nonatomic, strong, nullable) GarageBuild *build;
@property(nonatomic, copy) NSArray<NSNumber *> *upgrades;
@property(nonatomic, readonly) CarDesign *baseDesign, *design;
@property(nonatomic, readonly) float soloBoostMultiplier;
@property(nonatomic, readonly) NSInteger upgradeSpend, resale;
+ (instancetype)generated:(Blueprint)blueprint;
+ (instancetype)custom:(GarageBuild *)build;
- (NSInteger)level:(UpgradeKind)kind;
- (NSData *)encoded;
+ (nullable instancetype)decode:(NSData *)data;
@end
// The saved and network JSON of a loadout, in the Swift Codable shape.
NSDictionary *LoadoutJSONObject(Loadout *loadout);
Loadout *_Nullable LoadoutFromJSONObject(id _Nullable object);

// MARK: - Economy
// Prices cars and parts and formats the player's credits.
extern const NSInteger EconomyStartingCredits;
NSInteger EconomyRound(float value);
NSInteger EconomyPrice(NSInteger index);
NSInteger EconomyBuildValue(GarageBuild *build);
NSString *EconomyCredits(NSInteger credits);

// MARK: - CarPart
// Adds shop prices to the stable part identifiers.
NSInteger CarPartPrice(CarPart part);

// MARK: - DealerCar
// A dealer catalogue entry with its generated design and price.
typedef struct {
    Blueprint blueprint;
} DealerCar;
DealerCar DealerCarMake(Blueprint blueprint);
CarDesign *DealerCarDesign(DealerCar car);
NSInteger DealerCarPrice(DealerCar car);

// MARK: - Dealer
// The catalogue of generated cars available to buy.
NSArray<NSValue *> *DealerCatalog(void);

// MARK: - EventRival
// A generated driver and car in a circuit event.
@interface EventRival : NSObject
@property(nonatomic, readonly, copy) NSString *driver;
@property(nonatomic, readonly) CarDesign *design;
- (instancetype)initWithDriver:(NSString *)driver design:(CarDesign *)design;
@end

// MARK: - Career story
// The returning drivers, their dialogue, and the story beats attached to a circuit.
@class EventChapter;

@interface CareerCharacter : NSObject
@property(nonatomic, readonly, copy) NSString *name, *role, *portrait;
@property(nonatomic, readonly) float hue;
@end

@interface CareerLine : NSObject
@property(nonatomic, strong, readonly) CareerCharacter *speaker;
@property(nonatomic, readonly, copy) NSString *text;
@end

@interface CareerRaceStory : NSObject
@property(nonatomic, readonly, copy) NSArray<CareerLine *> *briefing;
@property(nonatomic, readonly, copy) NSArray<CareerCharacter *> *rivals;
@property(nonatomic, strong, readonly, nullable) CareerLine *win;
@end

@interface CareerStory : NSObject
@property(class, nonatomic, readonly) CareerStory *shared;
@property(nonatomic, readonly, copy) NSArray<EventChapter *> *chapters;
@property(nonatomic, strong, readonly, nullable) CareerLine *retry;
- (nullable CareerRaceStory *)race:(NSString *)identifier;
@end

// MARK: - CircuitEvent
// A sanctioned race with free entry and fixed podium prizes.
@interface CircuitEvent : NSObject
@property(nonatomic, readonly, copy) NSString *id, *name;
@property(nonatomic, strong, readonly, nullable) CareerRaceStory *story;
@property(nonatomic, readonly, copy, nullable) NSString *previous;
@property(nonatomic, readonly) NSInteger track, laps, purse, difficulty, rivalsCount, rivalPerformance;
@property(nonatomic, readonly) CarClass carClass;
@property(nonatomic, readonly, copy) NSArray<EventRival *> *rivals;
- (instancetype)initWithID:(NSString *)eventID
                      name:(NSString *)name
                     track:(NSInteger)track
                  carClass:(CarClass)carClass
                      laps:(NSInteger)laps
                     purse:(NSInteger)purse
                difficulty:(NSInteger)difficulty
               rivalsCount:(NSInteger)rivalsCount
          rivalPerformance:(NSInteger)rivalPerformance
                  previous:(nullable NSString *)previous;
- (NSInteger)payoutPosition:(NSInteger)position;
@end

// MARK: - EventChapter
// The title and briefing for a chapter of circuit events.
@interface EventChapter : NSObject
@property(nonatomic, readonly, copy) NSString *title, *briefing;
- (instancetype)initWithTitle:(NSString *)title briefing:(NSString *)briefing;
@end

// MARK: - Events
// The circuit event chapters and event catalogue.
@interface Events : NSObject
@property(class, nonatomic, readonly, copy) NSArray<EventChapter *> *chapters;
@property(class, nonatomic, readonly, copy) NSArray<CircuitEvent *> *all;
@end

// MARK: - Challenger
// A free head-to-head challenge on the street board.
@interface Challenger : NSObject
@property(nonatomic, readonly, copy) NSString *driver;
@property(nonatomic, readonly) Blueprint blueprint;
@property(nonatomic, readonly) NSInteger track;
@property(nonatomic, readonly) BOOL isKing;
@property(nonatomic, readonly) CarDesign *design;
@property(nonatomic, readonly) NSInteger victoryPrize;
- (instancetype)initWithDriver:(NSString *)driver
                     blueprint:(Blueprint)blueprint
                         track:(NSInteger)track
                        isKing:(BOOL)isKing;
@end

// MARK: - Street
// Generates the street challenge board and the King.
@interface Street : NSObject
@property(class, nonatomic, readonly) Challenger *king;
+ (NSArray<Challenger *> *)boardRound:(NSInteger)round playerIndex:(NSInteger)playerIndex;
@end
extern const NSInteger StreetWinsForKing;

// MARK: - Drivers
// Generates stable rival driver names.
NSString *DriversName(NSInteger index);

// MARK: - NSString
// Provides the stable FNV-1a hash used to seed event rivals.
@interface NSString (ArclineStableHash)
@property(nonatomic, readonly) NSInteger hashValueStable;
@end

// MARK: - OwnedCar
// A car in the player's garage.
@interface OwnedCar : NSObject<NSCopying>
@property(nonatomic, copy) NSUUID *id;
@property(nonatomic, strong) Loadout *loadout;
@property(nonatomic, readonly) CarDesign *design;
- (instancetype)initWithLoadout:(Loadout *)loadout;
@end

// MARK: - ProfilePrize
// The race prize and first-win bonus booked by the profile.
typedef struct {
    NSInteger prize, bonus;
} ProfilePrize;

// MARK: - Profile
// The player's earnings and garage, saved together in one atomic JSON file.
@interface Profile : NSObject
@property(class, nonatomic, readonly) Profile *shared;
@property(nonatomic, readonly) BOOL hasCreditPurchases;
@property(nonatomic, copy) NSString *driver;
@property(nonatomic, readonly) NSInteger credits, wins, races, earnings, streetRound, selectedIndex;
@property(nonatomic, readonly) BOOL kingBeaten;
@property(nonatomic) BOOL assist, haptics;
@property(nonatomic, readonly, copy) NSArray<OwnedCar *> *cars;
@property(nonatomic, readonly) OwnedCar *selectedCar;
- (BOOL)deliverPurchasedCredits:(NSInteger)amount transaction:(NSString *)transaction;
- (void)reset;
@property(nonatomic, readonly) BOOL hasStartedRace;
- (void)markRaceStarted;
- (void)select:(NSUUID *)identifier;
- (BOOL)owns:(CarPart)part;
- (BOOL)ownsBlueprint:(Blueprint)blueprint;
- (BOOL)hasWon:(CircuitEvent *)event;
- (BOOL)hasWonID:(NSString *)identifier;
- (void)earn:(NSInteger)amount;
- (BOOL)buy:(DealerCar)car;
- (nullable NSNumber *)sell:(NSUUID *)identifier;
- (BOOL)upgrade:(NSUUID *)identifier kind:(UpgradeKind)kind;
- (BOOL)apply:(GarageBuild *)build to:(NSUUID *)identifier;
+ (NSInteger)costOf:(GarageBuild *)build owned:(NSSet<NSNumber *> *)owned;
- (NSInteger)costOf:(GarageBuild *)build;
- (ProfilePrize)recordEvent:(CircuitEvent *)event position:(NSInteger)position;
- (NSInteger)recordChallenger:(Challenger *)challenger won:(BOOL)won;
- (NSInteger)recordOnlinePosition:(NSInteger)position finished:(BOOL)finished;
@end
extern NSNotificationName const ProfileDidChange;

// MARK: - ArclineStore
// Purchases credit packs and delivers StoreKit transactions to the profile.
@interface ArclineStore : NSObject
@property(class, nonatomic, readonly) ArclineStore *shared;
- (void)start;
- (void)buyCreditsFrom:(UIViewController *)presenter completion:(void (^)(void))completion;
@end

NS_ASSUME_NONNULL_END
