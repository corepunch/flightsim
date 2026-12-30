#import <UIKit/UIKit.h>
#import <SceneKit/SceneKit.h>
#import <simd/simd.h>
#import "../net/Net.h"
#import "../../../../plugins/procedural/Procedural.h"

NS_ASSUME_NONNULL_BEGIN
@class TrackPath, MeshBuilder, MeshShadowHull, TextureSet;

// MARK: - Car Textures

@interface ProceduralTextures (CarTextures)
@property(class, nonatomic, readonly) TextureSet *carPanels, *carMetal, *brushedSteel;
@property(class, nonatomic, readonly) UIImage *canopy, *studio;
+ (UIImage *)carLiveryPaint:(simd_float3)paint graphics:(simd_float3)graphics style:(NSInteger)style;
@end

extern const simd_float2 ProceduralTexturesCarTile, ProceduralTexturesCarBlank;
extern const float ProceduralTexturesCarFlank;
extern const NSInteger ProceduralTexturesCarLiveryStyles;

// MARK: - CarSlot
// The locations where garage parts and paint are installed.
typedef NS_ENUM(NSInteger, CarSlot) {
    CarSlotFrame,
    CarSlotFront,
    CarSlotRear,
    CarSlotMotor,
    CarSlotWheels,
    CarSlotSplitter,
    CarSlotWing
};
NSString *CarSlotString(CarSlot slot);
BOOL CarSlotFromString(NSString *string, CarSlot *slot);
NSString *CarSlotJSONObject(CarSlot slot);
BOOL CarSlotFromJSONObject(id _Nullable json, CarSlot *slot);
NSArray<NSNumber *> *CarSlotAllCases(void);
NSArray<NSNumber *> *CarSlotPrimary(void);
NSString *CarSlotTitle(CarSlot slot);
BOOL CarSlotParent(CarSlot slot, CarSlot *_Nullable parent);

// MARK: - WheelPosition
// The four independently paintable wheels.
typedef NS_ENUM(NSInteger, WheelPosition) {
    WheelPositionFrontLeft,
    WheelPositionFrontRight,
    WheelPositionRearLeft,
    WheelPositionRearRight
};
NSArray<NSNumber *> *WheelPositionAllCases(void);
NSString *WheelPositionString(WheelPosition position);
BOOL WheelPositionFromString(NSString *string, WheelPosition *position);
NSString *WheelPositionJSONObject(WheelPosition position);
BOOL WheelPositionFromJSONObject(id _Nullable json, WheelPosition *position);
BOOL WheelPositionIsFront(WheelPosition position);
float WheelPositionSide(WheelPosition position);

// MARK: - GaragePaint
// A garage paint colour stored as 24-bit RGB.
typedef struct {
    uint32_t hex;
} GaragePaint;
GaragePaint GaragePaintMake(uint32_t hex);
GaragePaint GaragePaintMakeRGB(simd_float3 rgb);
simd_float3 GaragePaintRGB(GaragePaint paint);
NSDictionary *GaragePaintJSONObject(GaragePaint paint);
BOOL GaragePaintFromJSONObject(id _Nullable json, GaragePaint *paint);
GaragePaint CarSlotFactoryPaint(CarSlot slot);

// MARK: - CarPart
// Stable part identifiers keep saved builds independent of catalogue order.
typedef NS_ENUM(NSInteger, CarPart) {
    CarPartSprint,
    CarPartVector,
    CarPartAtlas,
    CarPartNeedle,
    CarPartPlow,
    CarPartFork,
    CarPartCutTail,
    CarPartFlightDeck,
    CarPartTwinTail,
    CarPartPulse,
    CarPartTwinJet,
    CarPartReactor,
    CarPartSlick,
    CarPartAero,
    CarPartWideTrack,
    CarPartBlade,
    CarPartDivePlanes,
    CarPartBridge,
    CarPartDoubleDeck
};
NSArray<NSNumber *> *CarPartAllCases(void);
NSString *CarPartString(CarPart part);
BOOL CarPartFromString(NSString *string, CarPart *part);
NSString *CarPartJSONObject(CarPart part);
BOOL CarPartFromJSONObject(id _Nullable json, CarPart *part);
CarSlot CarPartSlot(CarPart part);
NSString *CarPartTitle(CarPart part);
BOOL CarPartAttachment(CarPart part, CarSlot *slot);

// MARK: - GarageBuild
// The parts and paint installed on a garage car.
@interface GarageBuild : NSObject<NSCopying>
- (nullable instancetype)initWithJSONObject:(id)object;
- (NSDictionary *)JSONObject;
- (BOOL)hasMountForSlot:(CarSlot)slot;
- (BOOL)partAt:(CarSlot)slot result:(CarPart *)result;
- (void)equip:(nullable NSNumber *)part at:(CarSlot)slot;
- (GaragePaint)paintFor:(CarSlot)slot wheel:(nullable NSNumber *)wheel;
- (void)paint:(GaragePaint)color at:(CarSlot)slot wheel:(nullable NSNumber *)wheel;
+ (instancetype)loadFrom:(NSUserDefaults *)defaults;
- (void)saveTo:(NSUserDefaults *)defaults;
@end
NSDictionary *GarageBuildJSONObject(GarageBuild *build);
GarageBuild *_Nullable GarageBuildFromJSONObject(id _Nullable json);

// MARK: - CarSpec
// What a car can do, including menu ratings and physics parameters.
@interface CarSpec : NSObject<NSCopying>
@property(nonatomic) float topSpeed, thrust, steeringLock, grip, armor;
@property(nonatomic, copy) NSArray<NSNumber *> *ratings;
@property(class, nonatomic, readonly, copy) NSArray<NSString *> *statNames;
- (instancetype)initWithRatings:(NSArray<NSNumber *> *)ratings;
@end

// MARK: - GarageDimensions
// The same dimensions drive visible parts, wheel placement and collisions.
@interface GarageDimensions : NSObject
@property(nonatomic, readonly) CarPart wheelPart;
@property(nonatomic, readonly) float axle, bodyWidth, deckHeight, track, frontRadius, rearRadius, tyreWidth;
@property(nonatomic, readonly) float frontExtent, rearExtent, bodyHalfWidth, end;
@property(nonatomic, readonly) CarSpec *spec;
- (instancetype)initWithBuild:(GarageBuild *)build;
@end

// MARK: - CarLivery
// The optional style and colour of a car's racing graphics.
typedef struct {
    NSInteger style;
    simd_float3 color;
} CarLivery;

// MARK: - CarDesign
// A complete car's numbers, parts, paint and racing graphics.
@interface CarDesign : NSObject<NSCopying>
@property(nonatomic, readonly) uint64_t seed;
@property(nonatomic, copy) NSString *name;
@property(nonatomic, readonly, copy) NSString *className, *maker;
@property(nonatomic, readonly) NSInteger number;
@property(nonatomic, strong) CarSpec *spec;
@property(nonatomic, readonly) GarageBuild *build;
@property(nonatomic, readonly) BOOL hasLivery;
@property(nonatomic, readonly) CarLivery livery;
@property(nonatomic, readonly) simd_float3 primary, accent, glow;
@property(nonatomic, readonly) float halfWidth, axle, frontCollisionExtent, rearCollisionExtent, length;
- (instancetype)initWithGarage:(GarageBuild *)garage;
- (instancetype)initWithSeed:(uint64_t)seed focus:(NSInteger)focus hue:(float)hue budget:(float)budget;
@end

// MARK: - CarRoster
// Six generated cars spanning the available driving styles.
@interface CarRoster : NSObject
@property(class, nonatomic, readonly, copy) NSArray<CarDesign *> *all;
@end

// MARK: - CarInput
// The throttle, brake, steering and handbrake inputs for a racer.
typedef struct CarInput {
    float steer, brake, throttle;
    BOOL handbrake;
} CarInput;
CarInput CarInputMake(float steer, float brake, float throttle, BOOL handbrake);
CarInput CarInputDefault(void);

// MARK: - PhysicsCategory
// SceneKit collision categories for cars and track.
extern const NSInteger PhysicsCategoryCar, PhysicsCategoryTrack;

// MARK: - RacePhysicsDiagnostics
// Whether race physics diagnostics are enabled.
BOOL RacePhysicsDiagnosticsEnabled(void);

// MARK: - CarMeshSlot
// Material slots used by car bodywork.
typedef NS_ENUM(NSInteger, CarMeshSlot) {
    CarMeshSlotPaint,
    CarMeshSlotAccent,
    CarMeshSlotMetal,
    CarMeshSlotGlass,
    CarMeshSlotGlow,
    CarMeshSlotStainless,
    CarMeshSlotCount
};

NSArray<NSNumber *> *CarMeshSlotAllCases(void);
NSValue *CarMeshBoxPoint(simd_float3 point);
simd_float3 CarMeshUnboxPoint(NSValue *value);

// MARK: - CarMeshHeadlightMount
// The position and size of one headlight.
typedef struct {
    simd_float3 centre, size;
} CarMeshHeadlightMount;

// MARK: - CarMeshFace
// One flat-ish face of a lofted body.
typedef struct {
    simd_float3 centre, normal;
    float length, rise;
} CarMeshFace;
CarMeshFace CarMeshFaceMake(NSArray<NSValue *> *a, NSArray<NSValue *> *b, NSInteger i, NSInteger j);
CarMeshFace CarMeshFaceRoof(NSArray<NSValue *> *a, NSArray<NSValue *> *b);

// MARK: - CarMeshMarkings
// The maker's name and race number carried by a car.
@interface CarMeshMarkings : NSObject
@property(nonatomic, readonly, copy) NSString *maker;
@property(nonatomic, readonly) NSInteger number;
- (instancetype)initWithMaker:(NSString *)maker number:(NSInteger)number;
@end

// MARK: - CarModel
// A built chassis and its four direct-child wheel nodes.
@interface CarModel : NSObject
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly, copy) NSArray<SCNNode *> *wheels;
@property(nonatomic, readonly, copy) NSArray<NSNumber *> *radii;
@property(nonatomic, readonly, copy) NSArray<NSValue *> *headlightMounts;
- (instancetype)initWithNode:(SCNNode *)node
                      wheels:(NSArray<SCNNode *> *)wheels
                       radii:(NSArray<NSNumber *> *)radii
             headlightMounts:(NSArray<NSValue *> *)headlightMounts;
@end

// MARK: - CarMeshShell
// Builds outward-facing shell geometry and surface lettering.
@interface CarMeshShell : NSObject
@property(nonatomic, strong) MeshBuilder *mesh;
@property(nonatomic) simd_float3 origin;
@property(nonatomic) BOOL plain;
@property(nonatomic, copy, nullable) simd_float2 (^mapping)
    (simd_float3 point, simd_float3 normal, simd_float3 centre);
@property(nonatomic, copy, nullable) NSString *occlusionKey;
// Consumes the shell's mesh and smooths its normals once.
- (SCNNode *)finishNodeWithMaterials:(NSArray<SCNMaterial *> *)materials;
- (void)decal:(NSString *)text
        color:(simd_float3)color
        plate:(const simd_float3 *_Nullable)plate
       centre:(simd_float3)centre
       normal:(simd_float3)normal
           up:(simd_float3)up
       height:(float)height
     maxWidth:(float)maxWidth;
- (void)tri:(CarMeshSlot)slot a:(simd_float3)a b:(simd_float3)b c:(simd_float3)c from:(simd_float3)origin;
- (void)quad:(CarMeshSlot)slot
           a:(simd_float3)a
           b:(simd_float3)b
           c:(simd_float3)c
           d:(simd_float3)d
        from:(simd_float3)origin;
- (void)loft:(CarMeshSlot)slot
       rings:(NSArray<NSArray<NSValue *> *> *)rings
      endCap:(nullable NSNumber *)endCap;
- (void)slab:(CarMeshSlot)slot
        rootA:(simd_float3)rootA
        rootB:(simd_float3)rootB
         tipA:(simd_float3)tipA
         tipB:(simd_float3)tipB
    thickness:(simd_float3)thickness;
- (void)box:(CarMeshSlot)slot centre:(simd_float3)centre size:(simd_float3)size;
@end

// Shared by the game and the offline occlusion baker. Only frame geometry varies with wheel size.
NSString *GarageShellKey(CarPart part, GarageDimensions *size);
CarMeshShell *GaragePartShell(CarPart part, GarageDimensions *size, GaragePaint paint,
                              CarMeshMarkings *_Nullable markings, simd_float3 ink);

// MARK: - CarMesh
// Builds car models, bodywork, materials, lights and exhaust effects.
@interface CarMesh : NSObject
+ (CarModel *)build:(CarDesign *)design;
+ (NSArray<NSValue *> *)sectionX:(float)x
                               z:(float)z
                       halfWidth:(float)halfWidth
                             top:(float)top
                          bottom:(float)bottom
                           chine:(float)chine
                            roof:(float)roof;
+ (SCNNode *)makeFlames:(NSArray<NSValue *> *)exhausts glow:(simd_float3)glow;
+ (SCNNode *)makeTailLights:(NSArray<NSValue *> *)lamps;
+ (void)setBrake:(float)amount on:(SCNNode *)car;
+ (void)setThrust:(float)amount on:(SCNNode *)car;
// Bodywork mirrors the studio until a scene hands it another equirectangular probe.
+ (void)setReflections:(UIImage *)probe gain:(CGFloat)gain on:(SCNNode *)car;
+ (SCNMaterial *)glassTint:(simd_float3)light;
+ (simd_float3)legible:(simd_float3)ink on:(simd_float3)surface;
+ (UIColor *)color:(simd_float3)color;
+ (NSArray<SCNMaterial *> *)materialsPaint:(simd_float3)paint
                                    accent:(simd_float3)accent
                                     light:(simd_float3)light
                                  detailed:(BOOL)detailed
                                    livery:(const CarLivery *_Nullable)livery;
@end
extern const float CarMeshAxleHeight;
extern const simd_float3 CarMeshTailColor;
// The two tuple arrays above box these plain values in NSValue.
typedef struct {
    simd_float3 position;
    float radius;
} CarMeshExhaust;
typedef struct {
    simd_float3 centre, size;
} CarMeshLamp;

// MARK: - GarageMesh
// Builds procedural garage cars and individual part previews.
typedef struct {
    float z, bottom, top, floorWidth, roofWidth;
} CarShadowSection;

typedef struct {
    CarShadowSection body[6], cabin[4], wings[2][3];
    NSUInteger wingCount;
} CarShadowProfile;

@interface GarageMesh : NSObject
+ (CarModel *)build:(GarageBuild *)build
               glow:(simd_float3)glow
           markings:(nullable CarMeshMarkings *)markings
             livery:(const CarLivery *_Nullable)livery;
+ (SCNNode *)preview:(CarPart)part;
+ (CarShadowProfile)shadowProfileForBuild:(GarageBuild *)build model:(CarModel *)model;
@end

// MARK: - Car
// One racer, simulated as a SceneKit vehicle and tracked in circuit coordinates.
@interface Car : NSObject
@property(nonatomic, readonly) CarDesign *design;
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly) MeshShadowHull *shadowHull;
@property(nonatomic, readonly) float s, progress, d, speed, heading, yaw, lateralSpeed, yawRate, upright,
    boost, landingSpeed, lockedWheelSkid;
@property(nonatomic, readonly) simd_float3 worldPosition, worldForward;
@property(nonatomic, readonly) BOOL scraping;
@property(nonatomic) float pendingHit, lapStart, lane, pace, skill, avoid;
@property(nonatomic) BOOL pendingBoost;
@property(nonatomic, copy, nullable) NSNumber *finishTime, *bestLap, *lastLap;
@property(nonatomic, readonly) NetCarState netState;
- (instancetype)initWithDesign:(CarDesign *)design;
- (void)installHeadlights;
- (void)installIn:(SCNPhysicsWorld *)world;
- (void)setDemo:(BOOL)enabled;
- (void)setRemote;
- (void)applyRemote:(RemoteCarSample)sample track:(TrackPath *)track dt:(float)dt;
- (void)placeProgress:(float)progress lateral:(float)lateral on:(TrackPath *)track;
- (void)glideTo:(float)distance speed:(float)speed track:(TrackPath *)track;
- (void)giveBoostMultiplier:(float)multiplier;
- (float)enforceGroundOn:(TrackPath *)track;
- (void)stepDt:(float)dt
         input:(CarInput)input
         track:(TrackPath *)track
          hold:(BOOL)hold
     wallGuard:(float)wallGuard;
@end
extern const CGFloat CarMass;
extern const float CarBoostTime;

// MARK: - RivalDriver
// Calculates steering and corner speeds for rival cars.
@interface RivalDriver : NSObject
+ (float)cornerSpeedFor:(Car *)car track:(TrackPath *)track grip:(float)grip;
+ (CarInput)inputFor:(Car *)car track:(TrackPath *)track;
+ (CarInput)filmingInputFor:(Car *)car track:(TrackPath *)track;
@end

NS_ASSUME_NONNULL_END
