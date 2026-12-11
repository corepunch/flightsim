#import <UIKit/UIKit.h>
#import <SceneKit/SceneKit.h>
#import <simd/simd.h>
#import "../Track.h"

NS_ASSUME_NONNULL_BEGIN

// MARK: - MeshBuilder
// Accumulates vertices and per-material triangle lists, then emits an SCNGeometry.
@interface MeshBuilder : NSObject<NSCopying>
@property(nonatomic, strong) NSMutableData *positions, *normals, *uvs, *colors, *uvs2;
@property(nonatomic) BOOL useColors, useUV2;
@property(nonatomic, readonly, copy) NSArray<NSData *> *indices;
@property(nonatomic, readonly) BOOL isEmpty;
- (instancetype)initWithMaterialCount:(NSInteger)materialCount colors:(BOOL)colors secondUV:(BOOL)secondUV;
- (uint32_t)vertex:(simd_float3)position
            normal:(simd_float3)normal
                uv:(simd_float2)uv
             color:(simd_float3)color
               uv2:(simd_float2)uv2;
- (void)triangle:(NSInteger)slot a:(uint32_t)a b:(uint32_t)b c:(uint32_t)c;
- (void)quad:(NSInteger)slot a:(uint32_t)a b:(uint32_t)b c:(uint32_t)c d:(uint32_t)d;
- (void)flatQuad:(NSInteger)slot
               a:(simd_float3)a
               b:(simd_float3)b
               c:(simd_float3)c
               d:(simd_float3)d
        uvOrigin:(simd_float2)uvOrigin
           color:(simd_float3)color;
- (void)box:(NSInteger)slot
     origin:(simd_float3)origin
      basis:(simd_float3x3)basis
       size:(simd_float3)size
      color:(simd_float3)color
        top:(BOOL)top
    topSlot:(nullable NSNumber *)topSlot
    vOffset:(float)vOffset;
- (void)smoothNormalsCreaseCosine:(float)creaseCosine;
- (SCNGeometry *)collisionGeometry;
- (SCNGeometry *)geometryMaterials:(NSArray<SCNMaterial *> *)materials skipping:(NSSet<NSNumber *> *)skipping;
@end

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

// MARK: - Texel
// One shaded point of a generated surface.
typedef struct {
    simd_float3 albedo;
    float metal, rough;
    simd_float3 emission;
    float height;
} Texel;
Texel TexelMake(void);
void TexelPaint(Texel *texel, simd_float3 color, float alpha);
void TexelGlow(Texel *texel, simd_float3 color, float mask);

// MARK: - TextureSet
// The PBR maps baked from one texel shader.
@interface TextureSet : NSObject
@property(nonatomic, readonly) UIImage *albedo, *surface, *emission;
@property(nonatomic, readonly, nullable) UIImage *normal;
- (instancetype)initWithAlbedo:(UIImage *)albedo
                       surface:(UIImage *)surface
                      emission:(UIImage *)emission
                        normal:(nullable UIImage *)normal;
- (SCNMaterial *)materialName:(NSString *)name tile:(simd_float2)tile glow:(CGFloat)glow;
- (void)overlayOn:(SCNMaterial *)material tile:(simd_float2)tile;
@end

// MARK: - TextMask
// Antialiased lettering coverage sampled by the texture shaders.
@interface TextMask : NSObject
@property(nonatomic, readonly) NSInteger width, height;
@property(nonatomic, readonly) float aspect;
- (instancetype)initWithText:(NSString *)text height:(NSInteger)height tracking:(CGFloat)tracking;
- (float)sample:(float)s t:(float)t;
- (float)coverage:(simd_float2)point center:(simd_float2)center size:(float)size;
@end

// MARK: - ProceduralTexturesLettering
// An image of lettering and its width over its height.
@interface ProceduralTexturesLettering : NSObject
@property(nonatomic, readonly) UIImage *image;
@property(nonatomic, readonly) float aspect;
- (instancetype)initWithImage:(UIImage *)image aspect:(float)aspect;
@end

// MARK: - ProceduralTextures
// CPU-generated seeded tileable textures for tracks and cars.
@interface ProceduralTextures : NSObject
@property(class, nonatomic, readonly) TextureSet *carPanels, *carMetal, *brushedSteel, *tyreTread, *tyreLugs;
@property(class, nonatomic, readonly) UIImage *canopy, *studio;
+ (UIImage *)imageWidth:(NSInteger)width
                 height:(NSInteger)height
                  shade:(simd_float3 (^)(float u, float v))shade;
+ (TextureSet *)bakeWidth:(NSInteger)width
                   height:(NSInteger)height
                     bump:(float)bump
                    shade:(Texel (^)(float u, float v))shade;
+ (ProceduralTexturesLettering *)sign:(NSString *)text color:(simd_float3)color height:(NSInteger)height;
+ (TextureSet *)deck:(DeckPattern)pattern theme:(TrackTheme)theme seed:(uint64_t)seed;
+ (TextureSet *)apronBoostTheme:(TrackTheme)theme seed:(uint64_t)seed;
+ (TextureSet *)wall:(WallPattern)pattern theme:(TrackTheme)theme seed:(uint64_t)seed label:(NSString *)label;
+ (TextureSet *)hullTheme:(TrackTheme)theme seed:(uint64_t)seed;
+ (TextureSet *)bellyTheme:(TrackTheme)theme seed:(uint64_t)seed;
+ (UIImage *)carLiveryPaint:(simd_float3)paint graphics:(simd_float3)graphics style:(NSInteger)style;
+ (ProceduralTexturesLettering *)lettering:(NSString *)text
                                     color:(simd_float3)color
                                     plate:(const simd_float3 *_Nullable)plate;
+ (TextureSet *)tunnelWallTheme:(TrackTheme)theme seed:(uint64_t)seed;
+ (TextureSet *)tunnelLightTheme:(TrackTheme)theme seed:(uint64_t)seed;
+ (TextureSet *)facadeVariant:(NSInteger)variant theme:(TrackTheme)theme seed:(uint64_t)seed;
+ (TextureSet *)cityFloorTheme:(TrackTheme)theme seed:(uint64_t)seed;
+ (UIImage *)skyTheme:(TrackTheme)theme seed:(uint64_t)seed;
+ (UIImage *)raceReflections:(TrackTheme)theme;
@end
extern const simd_float2 ProceduralTexturesCarTile, ProceduralTexturesCarBlank;
extern const float ProceduralTexturesCarFlank;
// The length of tread, in metres, that one tile of each tyre texture covers.
extern const float ProceduralTexturesTyreTreadPitch, ProceduralTexturesTyreLugPitch;
extern const NSInteger ProceduralTexturesCarLiveryStyles;

// MARK: - CityScenery
// Builds the city around a sampled track.
@interface CityScenery : NSObject
+ (SCNNode *)buildPath:(TrackPath *)path;
@end

NS_ASSUME_NONNULL_END
