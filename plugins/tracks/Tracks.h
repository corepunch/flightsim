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
    BOOL compactSurfaces; // Independent kerb tile and compact road and barrier maps.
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

// MARK: - Trackside architecture
// Half-open lap intervals. A street through a covered section frames its interior.
typedef NS_ENUM(uint8_t, TracksideKind) { TracksideOpen, TracksideStreet, TracksideBridge };
typedef struct {
    float start, end;
    TracksideKind kind;
} TracksideSpan;

// MARK: - TrackDefinition
// A circuit's curve, seed, theme, dimensions and enclosures.
@interface TrackDefinition : NSObject<NSCopying>
@property(nonatomic, copy) NSString *name;
@property(nonatomic) uint64_t seed;
@property(nonatomic, strong) TrackCurve *curve;
@property(nonatomic) TrackTheme theme;
@property(nonatomic) float halfWidth, widthVariation, banking;
@property(nonatomic, copy, nullable) NSData *enclosures;
// Authored TracksideSpan[] replaces the ambient city. Nil keeps the generated skyline and ground.
@property(nonatomic, copy, nullable) NSData *tracksideSpans;
// Optional 256-square road tile with a sibling trim.png for kerbs and walls.
@property(nonatomic, copy, nullable) NSString *asphaltImage;
// Optional bundle-relative PNGs for the two upper walls and the service base, in that order.
@property(nonatomic, copy, nullable) NSArray<NSString *> *facadeImages;
// Optional bundle directory with boards, sponsors, gantry and digit atlases.
@property(nonatomic, copy, nullable) NSString *signDirectory;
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
// Compact decks share one asphalt material between the starting apron and boost pads.
static inline DeckPattern TrackDeckSurface(DeckPattern deck, BOOL compact) {
    return compact && deck != DeckPatternBoost && deck != DeckPatternStart ? DeckPatternPlain : deck;
}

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
    TracksideKind trackside;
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

// MARK: - Race weather
// One value drives rain density and road wetness. Zero is a dry race.
float TrackRainIntensity(uint64_t seed);
enum { TrackRainBandCount = 4 };
typedef struct {
    simd_float4 start, end; // Centre positions, with stable section index in start.w
    simd_float4 startEdge, endEdge; // Half-width vectors
} TrackRainBand;
unsigned TrackRainBands(TrackPath *path, const TrackSection *sections, float distance,
                        TrackRainBand *bands);

extern const float TrackMeshBuilderBarrierOffset, TrackMeshBuilderKeelDepth, TrackMeshBuilderShoulder;
// Top of the guardrail in track-local coordinates, measured from the deck edge.
extern const float TrackRailInnerOffset, TrackRailOuterOffset, TrackRailHeight;

NS_ASSUME_NONNULL_END
