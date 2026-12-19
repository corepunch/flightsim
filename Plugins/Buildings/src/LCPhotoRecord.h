#import <Foundation/Foundation.h>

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

/// The same measured photograph drives wall cuts, damage and materials.
@interface LCPhotoRecord : NSObject
+ (NSArray<LCPhotoRecord *> *)recordsInDirectory:(NSString *)path NS_SWIFT_NAME(records(in:));
- (instancetype)initWithRecord:(LCPhotoRecord *)record;
@property (nonatomic, readonly, copy) NSString *path;
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly) LCTextureRole role;
/// Preferred tile width in meters. 0 means "not a side tile".
@property (nonatomic, readonly) float tileMeters;
/// Shop and garage atlases stack this many strips. 1 means the whole picture.
@property (nonatomic, readonly) int rows;
@property (nonatomic, readonly) int featureCount;
- (LCFeatureMark)featureAtIndex:(int)index;
- (BOOL)hasFeatureKind:(LCFeatureKind)kind;
@end

NS_ASSUME_NONNULL_END
