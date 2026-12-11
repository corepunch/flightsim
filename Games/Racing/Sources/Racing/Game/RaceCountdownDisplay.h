#import <SceneKit/SceneKit.h>

NS_ASSUME_NONNULL_BEGIN

// Scene content driven by the race clock; it works in gameplay and offline capture.
@interface RaceCountdownDisplay : NSObject
- (instancetype)initWithCameraNode:(SCNNode *)camera;
- (void)showTick:(NSInteger)tick;
- (void)advance:(float)dt;
- (void)clear;
@end

NS_ASSUME_NONNULL_END
