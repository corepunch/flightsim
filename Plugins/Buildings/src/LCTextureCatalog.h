#import "LCPlatform.h"
#import <SceneKit/SceneKit.h>
#import "LCRandom.h"

NS_ASSUME_NONNULL_BEGIN

/// How a photo is used on a building. Panels keep their aspect ratio.
/// Strips stack as floor bands. Walls tile on the hidden sides.
typedef NS_ENUM(NSInteger, LCTextureRole) {
    LCTextureRoleShop = 0,
    LCTextureRoleShutter,
    LCTextureRoleUpper,
    LCTextureRoleStrip,
    LCTextureRoleOffice,
    LCTextureRoleIndustrial,
    LCTextureRoleIndustrialSide,
    LCTextureRoleWall,
    LCTextureRoleChurch,
    LCTextureRolePub,
    LCTextureRoleCivic,
    LCTextureRoleAd,
    LCTextureRoleCount
};

/// A feature drawn on a facade photo. u runs left to right. v is SceneKit's,
/// 0 at the bottom of the image. The rect is the part that extrudes.
typedef NS_ENUM(int, LCFeatureKind) {
    LCFeatureWindow = 0,
    LCFeatureBalcony,
    LCFeatureDoor,
    LCFeatureMarquee,
    LCFeatureGarage
};

typedef struct {
    float u0;
    float v0;
    float u1;
    float v1;
    float depth;
    int kind;
} LCFeatureMark;

@interface LCTexture : NSObject
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly) LCTextureRole role;
/// Preferred tile width in meters. 0 means "not a side tile".
@property (nonatomic, readonly) float tileMeters;
/// Display aspect of one used slice. Shop atlases report the strip, not the whole file.
@property (nonatomic, readonly) float aspect;
/// Shop and garage atlases stack this many strips. 1 means the whole picture.
@property (nonatomic, readonly) int rows;
@property (nonatomic, readonly, copy) LCColor *averageColor;
@property (nonatomic, readonly) SCNMaterial *material;
@property (nonatomic, readonly) int featureCount;
- (LCFeatureMark)featureAtIndex:(int)index;
- (BOOL)hasFeatureKind:(LCFeatureKind)kind;
@end

@interface LCTextureCatalog : NSObject
@property (nonatomic, readonly) NSUInteger count;
+ (nullable instancetype)catalogFromDirectory:(NSString *)path;
- (BOOL)hasRole:(LCTextureRole)role;
- (nullable LCTexture *)textureWithRole:(LCTextureRole)role random:(LCRandom *)rng;
- (nullable LCTexture *)textureNamed:(NSString *)name;
- (NSString *)summary;
@end

NS_ASSUME_NONNULL_END
