#pragma once

#import <AVFoundation/AVFoundation.h>

// MARK: - Offline timing

// Simulate through each frame before sampling. The first exported frame is presented at zero.
typedef struct {
    int64_t firstFrame, frameCount;
    int32_t fps;
} CaptureTimeline;

CaptureTimeline CaptureInterval(double start, double seconds, int32_t fps);
double CaptureSampleTime(CaptureTimeline timeline, int64_t frame);

// MARK: - Offline writing

// Call from an offline worker. Audio and video writers use the same backpressure and completion rules.
BOOL CaptureWaitForInput(AVAssetWriterInput *input, AVAssetWriter *writer, NSError **error);
BOOL CaptureFinishWriting(AVAssetWriter *writer, NSError **error);

// A synchronous producer fills the locked BGRA buffer, respecting the encoder's row stride.
typedef BOOL (^CaptureFillFrame)(void *pixels, size_t stride, NSError **error);

@interface CaptureVideo : NSObject
- (instancetype)initWithURL:(NSURL *)url size:(CGSize)size fps:(int32_t)fps
                compression:(NSDictionary *)compression colors:(NSDictionary *)colors error:(NSError **)error;
- (BOOL)appendFrame:(CaptureFillFrame)fill error:(NSError **)error;
- (BOOL)appendImage:(CGImageRef)image error:(NSError **)error;
- (BOOL)finish:(NSError **)error;
- (void)cancel;
@end

#if TARGET_OS_IOS || TARGET_OS_TV
// MARK: - SceneKit stills

@class SCNRenderer, UIImage;
UIImage *CaptureSnapshot(SCNRenderer *renderer, double time, CGSize size);
BOOL CaptureWritePNG(UIImage *image, NSURL *url, NSError **error);

// Render the same native world, SceneKit actors, and resolve passes as the
// display. The targets are reused; consume each image before requesting the
// next frame. The caller advances the scene before capturing.
@class WorldScene;
@interface CaptureWorld : NSObject
- (instancetype)initWithRenderer:(SCNRenderer *)renderer world:(WorldScene *)world;
- (UIImage *)snapshotAtTime:(double)time size:(CGSize)size error:(NSError **)error;
@end
#endif
