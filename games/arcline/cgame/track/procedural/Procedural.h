#import <UIKit/UIKit.h>
#import <SceneKit/SceneKit.h>
#import <simd/simd.h>
#import "../Track.h"
#import "../../../../../plugins/mesh/Mesh.h"

NS_ASSUME_NONNULL_BEGIN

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

// MARK: - Texture Sampling

static inline float TextureClamp(float x, float a, float b) {
    return fminf(fmaxf(x, a), b);
}
static inline float TextureFract(float x) {
    return x - floorf(x);
}
static inline float TextureBand(float d, float half, float aa) {
    return 1 - smoothstep(half - aa, half + aa, fabsf(d));
}
static inline float TextureBox(float x, float y, float hx, float hy, float aa) {
    return TextureBand(x, hx, aa) * TextureBand(y, hy, aa);
}

typedef struct {
    float tone, wear, grain;
} TextureMetalSample;
TextureMetalSample TextureSampleMetal(Noise2D *noise, float u, float v, NSInteger cells);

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

// MARK: - CityScenery
// Builds the city around a sampled track.
@interface CityScenery : NSObject
+ (SCNNode *)buildPath:(TrackPath *)path;
@end

NS_ASSUME_NONNULL_END
