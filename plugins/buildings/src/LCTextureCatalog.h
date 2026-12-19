#import "LCPlatform.h"
#import <SceneKit/SceneKit.h>
#import "LCRandom.h"
#import "LCPhotoRecord.h"

NS_ASSUME_NONNULL_BEGIN

@interface LCTexture : LCPhotoRecord
/// Display aspect of one used slice. Shop atlases report the strip, not the whole file.
@property (nonatomic, readonly) float aspect;
@property (nonatomic, readonly, copy) LCColor *averageColor;
@property (nonatomic, readonly) SCNMaterial *material;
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
