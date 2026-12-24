#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN
// Test/review utility: one actual native image per simulation presentation.
// Writes an H.264 video track only; never records or creates audio.
@interface NativeSceneMovie : NSObject
@property(nonatomic,readonly) NSUInteger frameCount;
- (nullable instancetype)initWithURL:(NSURL *)url size:(CGSize)size framesPerSecond:(NSUInteger)fps;
- (BOOL)appendImage:(NSImage *)image;
- (BOOL)finish;
@end
NS_ASSUME_NONNULL_END
