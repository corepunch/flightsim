#pragma once

#import <Foundation/Foundation.h>
#import <simd/simd.h>

NS_ASSUME_NONNULL_BEGIN

// MARK: - CurveDeformer
// One distortion of the master circuit curve.
typedef NS_ENUM(NSInteger, CurveDeformerKind) {
    CurveDeformerLobes,
    CurveDeformerPinch,
    CurveDeformerHills,
    CurveDeformerJitter,
    CurveDeformerStretch,
    CurveDeformerShear,
    CurveDeformerWarp
};
typedef struct {
    CurveDeformerKind kind;
    union {
        struct {
            NSInteger count;
            float amount, phase;
        } lobes;
        struct {
            float angle, amount, width;
        } pinch;
        struct {
            NSInteger count;
            float height, phase;
        } hills;
        struct {
            float amount;
            uint64_t seed;
        } jitter;
        struct {
            float x, z;
        } stretch;
        float shear;
        struct {
            float amount, scale;
            uint64_t seed;
        } warp;
    } value;
} CurveDeformer;

// MARK: - TrackCurve
// Describes the control points and ordered deformations of a circuit.
@interface TrackCurve : NSObject<NSCopying>
@property(nonatomic) float radius, altitude;
@property(nonatomic) NSInteger pointCount;
@property(nonatomic, copy, nullable) NSNumber *cornerCut;
// SIMD point arrays and deformer arrays are contiguous native values.
@property(nonatomic, copy, nullable) NSData *corners;
@property(nonatomic, copy) NSData *deformers;
- (instancetype)initWithRadius:(float)radius
                    pointCount:(NSInteger)pointCount
                      altitude:(float)altitude
                     cornerCut:(nullable NSNumber *)cornerCut
                       corners:(nullable NSData *)corners
                     deformers:(NSData *)deformers;
- (NSData *)controlPoints;
- (BOOL)isClearGap:(float)gap;
+ (instancetype)circuitSeed:(uint64_t)seed;
+ (instancetype)randomSeed:(uint64_t)seed;
@end

// MARK: - TrackTheme
// Colours drive every generated texture, the sky and the lighting.
typedef NS_ENUM(NSInteger, TrackThemeEdge) { TrackThemeEdgeSawtooth, TrackThemeEdgeKerb };
typedef NS_ENUM(NSInteger, TrackLandmark) {
    TrackLandmarkBeacon, TrackLandmarkRing, TrackLandmarkCableBridge, TrackLandmarkSpire
};
typedef struct {
    TrackLandmark landmark;
    TrackThemeEdge edge;
    simd_float3 skyZenith, skyHorizon, skyGlow;
    float stars;
    CGFloat fogStart, fogEnd;
    simd_float3 neonA, neonB, paint, metal, hull, window;
    float rust;
    simd_float3 sunColor;
    CGFloat sunIntensity;
    simd_float2 sunAngles;
    CGFloat ambient, environment;
} TrackTheme;
TrackTheme TrackThemeStreetNight(TrackTheme theme);
TrackTheme TrackThemeNeonNight(void);
TrackTheme TrackThemeEmber(void);
TrackTheme TrackThemeCryo(void);
TrackTheme TrackThemeAcid(void);
NSData *TrackThemeAll(void);

// MARK: - Enclosure
// A roofed stretch of the lap, given as lap fractions.
typedef NS_ENUM(NSInteger, EnclosureKind) { EnclosureKindTunnel, EnclosureKindHall };
typedef struct {
    float margin, height, chamfer;
} EnclosureShape;
typedef struct {
    EnclosureKind kind;
    float start, length;
} Enclosure;
EnclosureShape EnclosureKindShape(EnclosureKind kind);
Enclosure EnclosureMake(EnclosureKind kind, float start, float length);
NSData *EnclosureRandom(uint64_t seed);

// MARK: - TrackDefinition
// A circuit's curve, seed, theme, dimensions and enclosures.
@interface TrackDefinition : NSObject<NSCopying>
@property(nonatomic, copy) NSString *name;
@property(nonatomic) uint64_t seed;
@property(nonatomic, strong) TrackCurve *curve;
@property(nonatomic) TrackTheme theme;
@property(nonatomic) float halfWidth, widthVariation, banking;
@property(nonatomic, copy, nullable) NSData *enclosures;
- (instancetype)initWithName:(NSString *)name
                        seed:(uint64_t)seed
                       curve:(TrackCurve *)curve
                       theme:(TrackTheme)theme
                   halfWidth:(float)halfWidth
              widthVariation:(float)widthVariation
                     banking:(float)banking
                  enclosures:(nullable NSData *)enclosures;
@end

// MARK: - DeckPattern
// Deck texture of one track section.
typedef NS_ENUM(NSInteger, DeckPattern) {
    DeckPatternPlain,
    DeckPatternChevrons,
    DeckPatternBands,
    DeckPatternHazard,
    DeckPatternGrate,
    DeckPatternBoost,
    DeckPatternBarcode,
    DeckPatternStart
};

NSArray<NSNumber *> *DeckPatternAllCases(void);

// MARK: - WallPattern
// Barrier texture of one track section.
typedef NS_ENUM(NSInteger, WallPattern) {
    WallPatternStrip,
    WallPatternBlocks,
    WallPatternHazard,
    WallPatternLabel
};

NSArray<NSNumber *> *WallPatternAllCases(void);

// MARK: - TrackSection
// Texture and enclosure choices for one section of the track.
typedef struct {
    DeckPattern deck;
    WallPattern wall;
    BOOL hasEnclosure;
    EnclosureKind enclosure;
    BOOL portalIn, portalOut;
} TrackSection;

// MARK: - PathSample
// One sampled frame of the track centre line.
typedef struct {
    simd_float3 position, forward, right, up;
    float arcLength, halfWidth, curvature;
} PathSample;
typedef struct {
    simd_float3 left, right;
} PathDeckEdges;
PathDeckEdges PathSampleDeckEdges(PathSample sample);

// MARK: - TrackPath
// Samples a circuit into banked frames for physics, rendering and the minimap.
@interface TrackPath : NSObject
@property(nonatomic, readonly) TrackDefinition *definition;
@property(nonatomic, readonly) const PathSample *samples;
@property(nonatomic, readonly) float totalLength, step;
@property(nonatomic, readonly) NSInteger stepCount, sectionCount;
@property(nonatomic, readonly) simd_float2 boundsMin, boundsMax;
- (instancetype)initWithDefinition:(TrackDefinition *)definition spacing:(float)spacing;
- (NSInteger)closestSampleIndexTo:(simd_float3)world;
- (PathSample)sampleAt:(NSInteger)index;
- (BOOL)groundAt:(simd_float3)position
            near:(float)distance
       clearance:(float *)clearance
          normal:(simd_float3 *)normal;
- (PathSample)frameAt:(float)distance;
- (simd_float2)minimapPositionFor:(simd_float3)world;
@end
extern const NSInteger TrackPathSectionSamples;

// MARK: - TrackSections
// Chooses deck and wall textures from the sampled curve.
NSData *TrackSectionsPlan(TrackPath *path);
extern const float TrackSectionsBendCurvature;

extern const float TrackMeshBuilderBarrierOffset, TrackMeshBuilderKeelDepth, TrackMeshBuilderShoulder;
// Top of the guardrail in track-local coordinates, measured from the deck edge.
extern const float TrackRailInnerOffset, TrackRailOuterOffset, TrackRailHeight;

// MARK: - SplitMix64
// A deterministic 64-bit random number generator.
typedef struct {
    uint64_t state;
} SplitMix64;
SplitMix64 SplitMix64Make(uint64_t seed);
uint64_t SplitMix64Next(SplitMix64 *rng);
float SplitMix64Float(SplitMix64 *rng, float minimum, float maximum);

// MARK: - Noise2D
// Seeded 2-D gradient noise with optional lattice wrapping for tileable textures.
typedef struct {
    float f1, f2;
    NSInteger id;
} Noise2DCellular;
@interface Noise2D : NSObject
- (instancetype)initWithSeed:(uint64_t)seed;
- (NSInteger)hash:(NSInteger)x y:(NSInteger)y;
- (float)noise:(float)x y:(float)y period:(NSInteger)period;
- (float)fbm:(float)x y:(float)y octaves:(NSInteger)octaves period:(NSInteger)period gain:(float)gain;
- (float)ridged:(float)x y:(float)y octaves:(NSInteger)octaves period:(NSInteger)period;
- (Noise2DCellular)cellular:(float)x y:(float)y cells:(NSInteger)cells;
@end
float smoothstep(float e0, float e1, float x);
float mix(float a, float b, float t);

NS_ASSUME_NONNULL_END
