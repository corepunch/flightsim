#import "../Racing.h"

@implementation TrackVideoRecorder
+ (BOOL)runFromLaunchArguments {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *dir = [defaults stringForKey:@"recordVideos"];
    if (!dir) return NO;
    double seconds = [defaults doubleForKey:@"recordSeconds"];
    if (seconds <= 0) seconds = 40;
    NSString *tracks = [defaults stringForKey:@"recordTracks"];
    NSMutableSet<NSNumber *> *only = tracks ? [NSMutableSet set] : nil;
    for (NSString *part in [tracks componentsSeparatedByString:@","]) {
        NSScanner *scanner = [NSScanner scannerWithString:part];
        NSInteger index;
        if ([scanner scanInteger:&index] && scanner.isAtEnd) [only addObject:@(index)];
    }
    BOOL stillsOnly = [defaults boolForKey:@"recordStillsOnly"];
    [NSThread detachNewThreadWithBlock:^{
        NSURL *out = [NSURL fileURLWithPath:dir isDirectory:YES];
        [NSFileManager.defaultManager createDirectoryAtURL:out
                               withIntermediateDirectories:YES
                                                attributes:nil
                                                     error:nil];
        [TrackLibrary.all
            enumerateObjectsUsingBlock:^(TrackDefinition *definition, NSUInteger index, BOOL *stop) {
                if (only && ![only containsObject:@(index)]) return;
                @autoreleasepool {
                    NSError *error = nil;
                    if (![self record:definition
                                index:(NSInteger)index
                                  dir:out
                              seconds:stillsOnly ? 0 : seconds
                                 size:CGSizeMake(1280, 720)
                                  fps:30
                                error:&error])
                        NSLog(@"[record] %@ failed: %@", definition.name, error);
                }
            }];
        NSLog(@"[record] done");
        dispatch_async(dispatch_get_main_queue(), ^{ exit(0); });
    }];
    return YES;
}
+ (BOOL)writeImage:(UIImage *)image name:(NSString *)name dir:(NSURL *)dir error:(NSError **)error {
    NSData *png = UIImagePNGRepresentation(image);
    return !png || [png writeToURL:[dir URLByAppendingPathComponent:name] options:0 error:error];
}
+ (BOOL)record:(TrackDefinition *)definition
         index:(NSInteger)index
           dir:(NSURL *)dir
       seconds:(double)seconds
          size:(CGSize)size
           fps:(int32_t)fps
         error:(NSError **)error {
    NSDate *start = NSDate.date;
    GameScene *game = [[GameScene alloc] initWithDefinition:definition audio:NO];
    game.autoDrive = YES;
    NSLog(@"[record] %@ built in %.2fs (lap %.0f m)", definition.name, -start.timeIntervalSinceNow,
          game.track.totalLength);
    SCNRenderer *renderer = [SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];
    renderer.scene = game.scene;
    NSString *slug = [definition.name.lowercaseString stringByReplacingOccurrencesOfString:@" "
                                                                                withString:@"-"];
    NSString *base = [NSString stringWithFormat:@"%ld-%@", (long)index + 1, slug];
    SCNNode *overview = [SCNNode node];
    SCNCamera *camera = [SCNCamera camera];
    camera.usesOrthographicProjection = YES;
    simd_float2 extent = game.track.boundsMax - game.track.boundsMin;
    camera.orthographicScale = fmaxf(extent.x, extent.y) * 0.6;
    camera.zFar = 3000;
    overview.camera = camera;
    simd_float2 mid = (game.track.boundsMax + game.track.boundsMin) / 2;
    overview.simdPosition = (simd_float3){mid.x, 1200, mid.y};
    overview.simdEulerAngles = (simd_float3){-M_PI_2, 0, 0};
    [game.scene.rootNode addChildNode:overview];
    renderer.pointOfView = overview;
    CGFloat fog = game.scene.fogEndDistance;
    game.scene.fogEndDistance = 0;
    UIImage *map = [renderer snapshotAtTime:0
                                   withSize:CGSizeMake(1200, 1200)
                           antialiasingMode:SCNAntialiasingModeMultisampling4X];
    game.scene.fogEndDistance = fog;
    if (![self writeImage:map name:[base stringByAppendingString:@"-overview.png"] dir:dir error:error])
        return NO;
    [overview removeFromParentNode];
    SCNNode *startCam = [SCNNode node];
    startCam.camera = [SCNCamera camera];
    startCam.camera.fieldOfView = 70;
    startCam.camera.zFar = 900;
    PathSample behind =
        [game.track sampleAt:-(NSInteger)(32 / (game.track.totalLength / game.track.stepCount))];
    startCam.simdPosition = behind.position + behind.right * 3 + (simd_float3){0, 4.5, 0};
    [startCam simdLookAt:game.track.samples[0].position + (simd_float3){0, 4, 0}];
    [game.scene.rootNode addChildNode:startCam];
    renderer.pointOfView = startCam;
    UIImage *shot = [renderer snapshotAtTime:0
                                    withSize:size
                            antialiasingMode:SCNAntialiasingModeMultisampling4X];
    if (![self writeImage:shot name:[base stringByAppendingString:@"-start.png"] dir:dir error:error])
        return NO;
    [startCam removeFromParentNode];
    renderer.pointOfView = game.cameraNode;
    [game renderer:renderer updateAtTime:0];
    NSInteger frameCount = (NSInteger)(seconds * fps), stillEvery = MAX(1, frameCount / 6);
    AVAssetWriter *writer = nil;
    AVAssetWriterInput *input = nil;
    AVAssetWriterInputPixelBufferAdaptor *adaptor = nil;
    if (frameCount > 0) {
        NSURL *url = [dir URLByAppendingPathComponent:[base stringByAppendingString:@".mp4"]];
        [NSFileManager.defaultManager removeItemAtURL:url error:nil];
        writer = [[AVAssetWriter alloc] initWithURL:url fileType:AVFileTypeMPEG4 error:error];
        if (!writer) return NO;
        input = [AVAssetWriterInput
            assetWriterInputWithMediaType:AVMediaTypeVideo
                           outputSettings:@{
                               AVVideoCodecKey : AVVideoCodecTypeH264,
                               AVVideoWidthKey : @((NSInteger)size.width),
                               AVVideoHeightKey : @((NSInteger)size.height),
                               AVVideoCompressionPropertiesKey : @{AVVideoAverageBitRateKey : @14000000}
                           }];
        input.expectsMediaDataInRealTime = NO;
        adaptor = [AVAssetWriterInputPixelBufferAdaptor
            assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input
                                       sourcePixelBufferAttributes:@{
                                           (id)
                                           kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA),
                                           (id)kCVPixelBufferWidthKey : @((NSInteger)size.width),
                                           (id)kCVPixelBufferHeightKey : @((NSInteger)size.height)
                                       }];
        [writer addInput:input];
        [writer startWriting];
        [writer startSessionAtSourceTime:kCMTimeZero];
    }
    double t = 0;
    NSDate *renderStart = NSDate.date;
    if (frameCount == 0) {
        NSArray<NSNumber *> *times = @[ @2, @9, @16, @23, @30, @37 ];
        for (NSUInteger k = 0; k < times.count; k++) {
            while (t < times[k].doubleValue) {
                t += 1.0 / fps;
                [game renderer:renderer updateAtTime:t];
            }
            UIImage *image = [renderer snapshotAtTime:t
                                             withSize:size
                                     antialiasingMode:SCNAntialiasingModeMultisampling4X];
            if (![self writeImage:image
                             name:[NSString stringWithFormat:@"%@-still%lu.png", base, (unsigned long)k]
                              dir:dir
                            error:error])
                return NO;
        }
        return YES;
    }
    for (NSInteger f = 0; f < frameCount; f++) {
        @autoreleasepool {
            t = (double)(f + 1) / fps;
            [game renderer:renderer updateAtTime:t];
            UIImage *image = [renderer snapshotAtTime:t
                                             withSize:size
                                     antialiasingMode:SCNAntialiasingModeMultisampling4X];
            if (f % stillEvery == stillEvery / 2 &&
                ![self writeImage:image
                             name:[NSString stringWithFormat:@"%@-still%ld.png", base, (long)(f / stillEvery)]
                              dir:dir
                            error:error])
                return NO;
            CVPixelBufferPoolRef pool = adaptor.pixelBufferPool;
            CGImageRef cg = image.CGImage;
            if (!pool || !cg) continue;
            while (!input.readyForMoreMediaData) [NSThread sleepForTimeInterval:0.002];
            CVPixelBufferRef buffer = NULL;
            CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &buffer);
            if (!buffer) continue;
            CVPixelBufferLockBaseAddress(buffer, 0);
            CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
            CGContextRef context =
                CGBitmapContextCreate(CVPixelBufferGetBaseAddress(buffer), (size_t)size.width,
                                      (size_t)size.height, 8, CVPixelBufferGetBytesPerRow(buffer), space,
                                      kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
            if (context) {
                CGContextDrawImage(context, (CGRect){CGPointZero, size}, cg);
                CGContextRelease(context);
            }
            CGColorSpaceRelease(space);
            CVPixelBufferUnlockBaseAddress(buffer, 0);
            [adaptor appendPixelBuffer:buffer withPresentationTime:CMTimeMake(f, fps)];
            CVPixelBufferRelease(buffer);
            if (f % 150 == 0)
                NSLog(@"[record] %@ frame %ld/%ld (%.1f fps)", definition.name, (long)f, (long)frameCount,
                      (f + 1) / -renderStart.timeIntervalSinceNow);
        }
    }
    [input markAsFinished];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    if (writer.error) {
        if (error) *error = writer.error;
        return NO;
    }
    NSLog(@"[record] wrote %@.mp4", base);
    return YES;
}
@end
