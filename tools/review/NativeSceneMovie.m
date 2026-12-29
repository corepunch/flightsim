#import "NativeSceneMovie.h"
#import <CoreVideo/CoreVideo.h>
#import <QuartzCore/QuartzCore.h>

@implementation NativeSceneMovie {
    AVAssetWriter *_writer;
    AVAssetWriterInput *_input;
    AVAssetWriterInputPixelBufferAdaptor *_adaptor;
    CGSize _size;
    NSUInteger _fps;
}
- (instancetype)initWithURL:(NSURL *)url size:(CGSize)size framesPerSecond:(NSUInteger)fps {
    if (!url.isFileURL || [NSFileManager.defaultManager fileExistsAtPath:url.path] ||
        size.width < 2 || size.height < 2 || size.width != floor(size.width) || size.height != floor(size.height) ||
        ((NSUInteger)size.width%2) || ((NSUInteger)size.height%2) || fps < 1 || fps > 60) return nil;
    NSError *error=nil;
    AVAssetWriter *writer=[[AVAssetWriter alloc]initWithURL:url fileType:AVFileTypeMPEG4 error:&error];
    if (!writer) { NSLog(@"Native review movie: %@",error);return nil; }
    NSDictionary *video=@{AVVideoCodecKey:AVVideoCodecTypeH264,AVVideoWidthKey:@(size.width),AVVideoHeightKey:@(size.height),
        AVVideoCompressionPropertiesKey:@{AVVideoAverageBitRateKey:@(MAX(2000000,(NSUInteger)(size.width*size.height*fps*.25))),
                                         AVVideoExpectedSourceFrameRateKey:@(fps),AVVideoMaxKeyFrameIntervalKey:@(fps)}};
    AVAssetWriterInput *input=[AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:video];
    input.expectsMediaDataInRealTime=NO;
    AVAssetWriterInputPixelBufferAdaptor *adaptor=[AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input
        sourcePixelBufferAttributes:@{(__bridge NSString *)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA),
            (__bridge NSString *)kCVPixelBufferWidthKey:@(size.width),(__bridge NSString *)kCVPixelBufferHeightKey:@(size.height),
            (__bridge NSString *)kCVPixelBufferCGImageCompatibilityKey:@YES,
            (__bridge NSString *)kCVPixelBufferCGBitmapContextCompatibilityKey:@YES}];
    if (![writer canAddInput:input]) return nil;
    [writer addInput:input];
    if (![writer startWriting]) return nil;
    [writer startSessionAtSourceTime:kCMTimeZero];
    if ((self=[super init])) {
        _writer=writer;_input=input;_adaptor=adaptor;_size=size;_fps=fps;
    }
    return self;
}
- (BOOL)appendImage:(NSImage *)image {
    if (!image || _writer.status!=AVAssetWriterStatusWriting) return NO;
    CGRect rect=CGRectMake(0,0,_size.width,_size.height);
    CGImageRef source=[image CGImageForProposedRect:&rect context:nil hints:nil];
    if (!source) return NO;
    // The encoder queue is deliberately bounded. A stalled video sink must
    // not hang an otherwise completed gameplay proof indefinitely.
    CFAbsoluteTime deadline=CFAbsoluteTimeGetCurrent()+15;
    while (!_input.readyForMoreMediaData && _writer.status==AVAssetWriterStatusWriting && CFAbsoluteTimeGetCurrent()<deadline)
        [NSThread sleepForTimeInterval:.002];
    if (!_input.readyForMoreMediaData || _writer.status!=AVAssetWriterStatusWriting) return NO;
    CVPixelBufferRef buffer=NULL;
    if (!_adaptor.pixelBufferPool || CVPixelBufferPoolCreatePixelBuffer(NULL,_adaptor.pixelBufferPool,&buffer)!=kCVReturnSuccess || !buffer) return NO;
    CVPixelBufferLockBaseAddress(buffer,0);
    CGColorSpaceRef color=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context=CGBitmapContextCreate(CVPixelBufferGetBaseAddress(buffer),CVPixelBufferGetWidth(buffer),
        CVPixelBufferGetHeight(buffer),8,CVPixelBufferGetBytesPerRow(buffer),color,
        kCGImageAlphaPremultipliedFirst|kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(color);
    if (context) {
        CGContextSetBlendMode(context,kCGBlendModeCopy);
        CGContextDrawImage(context,CGRectMake(0,0,_size.width,_size.height),source);
        CGContextRelease(context);
    }
    CVPixelBufferUnlockBaseAddress(buffer,0);
    BOOL ok=context!=NULL && [_adaptor appendPixelBuffer:buffer withPresentationTime:CMTimeMake((int64_t)_frameCount,(int32_t)_fps)];
    CVPixelBufferRelease(buffer);
    if (ok) ++_frameCount;
    return ok;
}
- (BOOL)finish {
    if (!_frameCount || _writer.status!=AVAssetWriterStatusWriting) return NO;
    [_input markAsFinished];
    [_writer endSessionAtSourceTime:CMTimeMake((int64_t)_frameCount,(int32_t)_fps)];
    dispatch_semaphore_t done=dispatch_semaphore_create(0);
    [_writer finishWritingWithCompletionHandler:^{dispatch_semaphore_signal(done);}];
    if (dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,30*NSEC_PER_SEC))) return NO;
    if (_writer.status!=AVAssetWriterStatusCompleted) { NSLog(@"Native review movie: %@",_writer.error);return NO; }
    return YES;
}
@end
