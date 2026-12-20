#import "Capture.h"

// MARK: - Offline timing

CaptureTimeline CaptureInterval(double start, double seconds, int32_t fps) {
    return (CaptureTimeline){llround(start * fps), llround(seconds * fps), fps};
}

double CaptureSampleTime(CaptureTimeline timeline, int64_t frame) {
    return (double)(timeline.firstFrame + frame + 1) / timeline.fps;
}

// MARK: - Offline writing

static BOOL Failure(NSError **error, NSError *underlying, NSString *message) {
    if (error) *error = underlying ?: [NSError errorWithDomain:@"Capture" code:1
                                                    userInfo:@{NSLocalizedDescriptionKey:message}];
    return NO;
}

BOOL CaptureWaitForInput(AVAssetWriterInput *input, AVAssetWriter *writer, NSError **error) {
    while (writer.status == AVAssetWriterStatusWriting) {
        if (input.readyForMoreMediaData) return YES;
        [NSThread sleepForTimeInterval:0.002];
    }
    return Failure(error, writer.error, @"Encoder stopped writing");
}

BOOL CaptureFinishWriting(AVAssetWriter *writer, NSError **error) {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    return writer.status == AVAssetWriterStatusCompleted || Failure(error, writer.error, @"Encoding failed");
}

@implementation CaptureVideo {
    AVAssetWriter *_writer;
    AVAssetWriterInputPixelBufferAdaptor *_adaptor;
    CGSize _size;
    int32_t _fps;
    int64_t _frames;
}

- (instancetype)initWithURL:(NSURL *)url size:(CGSize)size fps:(int32_t)fps
                compression:(NSDictionary *)compression colors:(NSDictionary *)colors error:(NSError **)error {
    if (!(self = [super init])) return nil;
    if (!(size.width > 0 && size.height > 0 && fps > 0)) {
        Failure(error, nil, @"Video dimensions and frame rate must be positive");
        return nil;
    }
    _size = size;
    _fps = fps;
    _writer = [[AVAssetWriter alloc] initWithURL:url fileType:AVFileTypeMPEG4 error:error];
    if (!_writer) return nil;
    NSNumber *width = @((NSInteger)size.width), *height = @((NSInteger)size.height);
    NSMutableDictionary *settings = [@{AVVideoCodecKey:AVVideoCodecTypeH264, AVVideoWidthKey:width,
                                       AVVideoHeightKey:height} mutableCopy];
    settings[AVVideoCompressionPropertiesKey] = compression;
    settings[AVVideoColorPropertiesKey] = colors;
    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo
                                                                 outputSettings:settings];
    input.expectsMediaDataInRealTime = NO;
    _adaptor = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input
        sourcePixelBufferAttributes:@{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA),
                                      (id)kCVPixelBufferWidthKey:width, (id)kCVPixelBufferHeightKey:height}];
    if (![_writer canAddInput:input]) {
        Failure(error, nil, @"H.264 encoder cannot accept this format");
        return nil;
    }
    [_writer addInput:input];
    if (![_writer startWriting]) {
        Failure(error, _writer.error, @"Cannot start video encoder");
        return nil;
    }
    [_writer startSessionAtSourceTime:kCMTimeZero];
    return self;
}

- (BOOL)appendFrame:(CaptureFillFrame)fill error:(NSError **)error {
    if (!CaptureWaitForInput(_adaptor.assetWriterInput, _writer, error)) return NO;
    CVPixelBufferPoolRef pool = _adaptor.pixelBufferPool;
    CVPixelBufferRef buffer = NULL;
    if (!pool || CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &buffer) != kCVReturnSuccess)
        return Failure(error, nil, @"Cannot allocate a video frame");
    @try {
        if (CVPixelBufferLockBaseAddress(buffer, 0) != kCVReturnSuccess)
            return Failure(error, nil, @"Cannot lock video frame");
        @try {
            void *pixels = CVPixelBufferGetBaseAddress(buffer);
            if (!pixels) return Failure(error, nil, @"Video frame has no pixel storage");
            if (!fill(pixels, CVPixelBufferGetBytesPerRow(buffer), error)) return NO;
        } @finally {
            CVPixelBufferUnlockBaseAddress(buffer, 0);
        }
        if (![_adaptor appendPixelBuffer:buffer withPresentationTime:CMTimeMake(_frames, _fps)])
            return Failure(error, _writer.error, @"Cannot append video frame");
        ++_frames;
        return YES;
    } @finally {
        CVPixelBufferRelease(buffer);
    }
}

- (BOOL)appendImage:(CGImageRef)image error:(NSError **)error {
    if (!image) return Failure(error, nil, @"Missing frame image");
    return [self appendFrame:^BOOL(void *pixels, size_t stride, NSError **frameError) {
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef context = CGBitmapContextCreate(pixels, (size_t)self->_size.width, (size_t)self->_size.height,
            8, stride, space, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
        CGColorSpaceRelease(space);
        if (!context) return Failure(frameError, nil, @"Cannot draw video frame");
        CGContextDrawImage(context, (CGRect){CGPointZero, self->_size}, image);
        CGContextRelease(context);
        return YES;
    } error:error];
}

- (BOOL)finish:(NSError **)error {
    [_writer endSessionAtSourceTime:CMTimeMake(_frames, _fps)];
    [_adaptor.assetWriterInput markAsFinished];
    return CaptureFinishWriting(_writer, error);
}

- (void)cancel {
    if (_writer.status == AVAssetWriterStatusWriting) [_writer cancelWriting];
}

- (void)dealloc {
    [self cancel];
}
@end

#if TARGET_OS_IOS || TARGET_OS_TV
#import <SceneKit/SceneKit.h>
#import <UIKit/UIKit.h>

UIImage *CaptureSnapshot(SCNRenderer *renderer, double time, CGSize size) {
    return [renderer snapshotAtTime:time withSize:size antialiasingMode:SCNAntialiasingModeMultisampling4X];
}

BOOL CaptureWritePNG(UIImage *image, NSURL *url, NSError **error) {
    NSData *png = UIImagePNGRepresentation(image);
    if (!png) return Failure(error, nil, @"Cannot encode PNG");
    return [png writeToURL:url options:0 error:error];
}
#endif
