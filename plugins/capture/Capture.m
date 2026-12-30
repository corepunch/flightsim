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
#import <Metal/Metal.h>
#include <math.h>
#import "../../sources/world/World.h"

UIImage *CaptureSnapshot(SCNRenderer *renderer, double time, CGSize size) {
    return [renderer snapshotAtTime:time withSize:size antialiasingMode:SCNAntialiasingModeMultisampling4X];
}

static void CaptureReleaseBuffer(void *info, const void *data, size_t size) {
    (void)data; (void)size;
    CFRelease(info);
}

@implementation CaptureWorld {
    SCNRenderer *_renderer;
    WorldScene *_world;
    id<MTLCommandQueue> _queue;
    id<MTLTexture> _color, _depth;
    id<MTLBuffer> _pixels;
    NSUInteger _width, _height, _row;
}

- (instancetype)initWithRenderer:(SCNRenderer *)renderer world:(WorldScene *)world {
    if (!renderer.device || !world || !world.supportsWorldPass) return nil;
    if ((self = [super init])) {
        _renderer = renderer;
        _world = world;
        _queue = world.commandQueue ?: renderer.commandQueue ?: [renderer.device newCommandQueue];
        if (!_queue) return nil;
        _renderer.usesReverseZ = YES;
    }
    return self;
}

- (BOOL)prepareSize:(CGSize)size error:(NSError **)error {
    if (!(size.width >= 1 && size.height >= 1 && size.width <= 8192 && size.height <= 8192) ||
        floor(size.width) != size.width || floor(size.height) != size.height)
        return Failure(error, nil, @"Invalid world capture dimensions");
    NSUInteger width = (NSUInteger)size.width, height = (NSUInteger)size.height;
    if (_color && width == _width && height == _height) return YES;
    id<MTLDevice> device = _queue.device;
    MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB
        width:width height:height mipmapped:NO];
    desc.storageMode = MTLStorageModePrivate;
    desc.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    id<MTLTexture> color = [device newTextureWithDescriptor:desc];
    desc.pixelFormat = MTLPixelFormatDepth32Float;
    id<MTLTexture> depth = [device newTextureWithDescriptor:desc];
    NSUInteger row = (width * 4 + 255) & ~(NSUInteger)255;
    id<MTLBuffer> pixels = [device newBufferWithLength:row * height options:MTLResourceStorageModeShared];
    if (!color || !depth || !pixels) return Failure(error, nil, @"Cannot allocate world capture targets");
    _color = color; _depth = depth; _pixels = pixels;
    _width = width; _height = height; _row = row;
    return YES;
}

- (UIImage *)snapshotAtTime:(double)time size:(CGSize)size error:(NSError **)error {
    if (!_renderer.pointOfView.camera) { Failure(error, nil, @"World capture needs a camera"); return nil; }
    if (_renderer.pointOfView.camera.usesOrthographicProjection) {
        Failure(error, nil, @"The native world renderer does not support orthographic capture"); return nil;
    }
    if (![self prepareSize:size error:error]) return nil;
    [_world updateForCamera:_renderer.pointOfView viewport:size time:time];
    [_world bakeWithQueue:_queue];
    id<MTLCommandBuffer> commands = [_queue commandBuffer];
    if (!commands) { Failure(error, nil, @"Cannot create world capture command buffer"); return nil; }
    MTLRenderPassDescriptor *pass = MTLRenderPassDescriptor.renderPassDescriptor;
    pass.colorAttachments[0].texture = _color;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    pass.depthAttachment.texture = _depth;
    pass.depthAttachment.loadAction = MTLLoadActionClear;
    pass.depthAttachment.clearDepth = 0;
    pass.depthAttachment.storeAction = MTLStoreActionStore;
    [_world renderAtTime:time renderer:_renderer bounds:(CGRect){CGPointZero,size}
                commands:commands pass:pass sceneUpdated:YES];
    id<MTLBlitCommandEncoder> blit = [commands blitCommandEncoder];
    if (!blit) { Failure(error, nil, @"Cannot copy world capture pixels"); return nil; }
    [blit copyFromTexture:_color sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
               sourceSize:MTLSizeMake(_width,_height,1) toBuffer:_pixels destinationOffset:0
   destinationBytesPerRow:_row destinationBytesPerImage:_row*_height];
    [blit endEncoding];
    [commands commit];
    [commands waitUntilCompleted];
    if (commands.status != MTLCommandBufferStatusCompleted) {
        Failure(error, commands.error, @"World capture rendering failed"); return nil;
    }
    void *owner = (__bridge_retained void *)_pixels;
    CGDataProviderRef provider = CGDataProviderCreateWithData(owner, _pixels.contents, _pixels.length, CaptureReleaseBuffer);
    if (!provider) { CFRelease(owner); Failure(error, nil, @"Cannot create world capture provider"); return nil; }
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image = CGImageCreate(_width, _height, 8, 32, _row, space,
        kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst, provider, NULL, false, kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    if (!image) { Failure(error, nil, @"Cannot create world capture image"); return nil; }
    UIImage *result = [UIImage imageWithCGImage:image];
    CGImageRelease(image);
    return result;
}
@end

BOOL CaptureWritePNG(UIImage *image, NSURL *url, NSError **error) {
    NSData *png = UIImagePNGRepresentation(image);
    if (!png) return Failure(error, nil, @"Cannot encode PNG");
    return [png writeToURL:url options:0 error:error];
}
#endif
