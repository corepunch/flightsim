#import "../Capture.h"
#import <assert.h>

static void CheckTimeline(void) {
    CaptureTimeline clip = CaptureInterval(1.25, 2, 30);
    assert(clip.firstFrame == 38 && clip.frameCount == 60);
    assert(CaptureSampleTime(clip, 0) == 39.0 / 30);
    assert(CaptureSampleTime(clip, 59) == 98.0 / 30);
    assert(CaptureInterval(0, 0, 60).frameCount == 0);
}

// Small, synthetic BGRA buffers exercise the offline writer without a scene or game.
static BOOL CheckVideo(NSURL *url, NSError **error) {
    CaptureVideo *video = [[CaptureVideo alloc] initWithURL:url size:CGSizeMake(128, 128) fps:30
        compression:@{AVVideoAverageBitRateKey:@120000} colors:nil error:error];
    if (!video) return NO;
    for (int i = 0; i < 2; ++i) {
        if (![video appendFrame:^BOOL(void *pixels, size_t stride, NSError **frameError) {
            (void)frameError;
            if (stride < 128 * 4) return NO;
            memset(pixels, 40 * i, stride * 128);
            return YES;
        } error:error]) return NO;
    }
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, 128, 128, 8, 0, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context) return NO;
    CGImageRef image = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    if (!image) return NO;
    BOOL appended = [video appendImage:image error:error];
    CGImageRelease(image);
    if (!appended || ![video finish:error]) return NO;

    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
    dispatch_semaphore_t loaded = dispatch_semaphore_create(0);
    __block AVAssetTrack *track;
    [asset loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray<AVAssetTrack *> *tracks, NSError *failure) {
        if (failure) NSLog(@"Cannot read video track: %@", failure);
        track = tracks.firstObject;
        dispatch_semaphore_signal(loaded);
    }];
    if (dispatch_semaphore_wait(loaded, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)) || !track) return NO;
    AVAssetReader *reader = [[AVAssetReader alloc] initWithAsset:asset error:error];
    if (!reader) return NO;
    AVAssetReaderTrackOutput *output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track
        outputSettings:@{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA)}];
    [reader addOutput:output];
    if (![reader startReading]) return NO;
    unsigned seen = 0;
    CMSampleBufferRef sample;
    while ((sample = [output copyNextSampleBuffer])) {
        CMTime time = CMSampleBufferGetPresentationTimeStamp(sample);
        CFRelease(sample);
        int64_t frame = CMTimeConvertScale(time, 30, kCMTimeRoundingMethod_Default).value;
        if (frame < 0 || frame >= 3 || CMTimeCompare(time, CMTimeMake(frame, 30))) return NO;
        if (seen & (1u << frame)) return NO;
        seen |= 1u << frame;
    }
    return reader.status == AVAssetReaderStatusCompleted && seen == 7;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        CheckTimeline();
        if (argc == 1) return 0;
        if (argc != 2 || strcmp(argv[1], "--video")) return 2;
        NSURL *url = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:
            [NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"mp4"]];
        NSError *error = nil;
        BOOL ok = NO;
        @try {
            ok = CheckVideo(url, &error);
        } @finally {
            if ([NSFileManager.defaultManager fileExistsAtPath:url.path] &&
                ![NSFileManager.defaultManager removeItemAtURL:url error:&error]) ok = NO;
        }
        if (!ok) NSLog(@"Capture check failed: %@", error);
        return ok ? 0 : 1;
    }
}
