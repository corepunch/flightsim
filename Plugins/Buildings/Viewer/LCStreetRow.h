#import <SceneKit/SceneKit.h>

@class LCTextureCatalog;
@class LCPalette;

NS_ASSUME_NONNULL_BEGIN

@interface LCStreetRow : NSObject
@property (nonatomic, readonly) SCNNode *root;
@property (nonatomic, readonly) uint32_t seed;
@property (nonatomic, readonly, copy) NSString *summary;
@property (nonatomic, readonly) SCNVector3 lookTarget;

+ (instancetype)rowWithSeed:(uint32_t)seed
                    catalog:(LCTextureCatalog *)catalog
                    palette:(LCPalette *)palette;
- (void)placeCamera:(SCNNode *)camera aspect:(CGFloat)aspect;
@end

NS_ASSUME_NONNULL_END
