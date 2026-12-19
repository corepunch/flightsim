#import "LCPlatform.h"
#import <SceneKit/SceneKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface LCPalette : NSObject

@property (nonatomic, readonly) SCNMaterial *tar;
@property (nonatomic, readonly) SCNMaterial *canopy;
@property (nonatomic, readonly) SCNMaterial *sidewalk;
@property (nonatomic, readonly) SCNMaterial *earth;
@property (nonatomic, readonly) SCNMaterial *curb;
@property (nonatomic, readonly) SCNMaterial *fireEscape;
@property (nonatomic, readonly) SCNMaterial *iron;
@property (nonatomic, readonly) SCNMaterial *wood;
@property (nonatomic, readonly) SCNMaterial *steel;
@property (nonatomic, readonly) SCNMaterial *concrete;
@property (nonatomic, readonly) SCNMaterial *door;
@property (nonatomic, readonly) SCNMaterial *antenna;
@property (nonatomic, readonly) SCNMaterial *hydrant;
@property (nonatomic, readonly) SCNMaterial *bin;
@property (nonatomic, readonly) SCNMaterial *lineYellow;
@property (nonatomic, readonly) SCNMaterial *lineWhite;
@property (nonatomic, readonly) SCNMaterial *lampPole;
@property (nonatomic, readonly) SCNMaterial *lampHead;
@property (nonatomic, readonly) SCNMaterial *fallback;
@property (nonatomic, readonly, copy) NSArray<SCNMaterial *> *awnings;
@property (nonatomic, readonly, copy) NSArray<SCNMaterial *> *billboards;

+ (LCColor *)horizon;
+ (LCColor *)skyTop;
+ (LCColor *)fogColor;
#if TARGET_OS_OSX
- (LCImage *)skyImage;
#endif
- (SCNMaterial *)masonryTinted:(nullable LCColor *)facade;
/// Photo roofing and canopy sheet, loaded from the texture directory.
- (void)loadSurfacesFromDirectory:(nullable NSString *)directory;

@end

NS_ASSUME_NONNULL_END
