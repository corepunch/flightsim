#import <SceneKit/SceneKit.h>

NS_ASSUME_NONNULL_BEGIN
/// The curtain starts at local y=0. Subdivide it horizontally at slat boundaries.
@interface LCRollingShutter : NSObject
@property(nonatomic, readonly) SCNNode *node;
- (instancetype)initWithNode:(SCNNode *)node height:(float)height;
- (void)setOpen:(float)fraction NS_SWIFT_NAME(setOpen(_:));
@end
NS_ASSUME_NONNULL_END
