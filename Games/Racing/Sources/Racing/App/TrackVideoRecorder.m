#import "../Racing.h"

typedef NS_ENUM(NSInteger, TrackRecordingCamera) {
    TrackCameraChase, TrackCameraLeft, TrackCameraRight, TrackCameraTrackside, TrackCameraDrone
};

typedef struct {
    CGSize size;
    double seconds, start;
    BOOL race, clip, clean;
    TrackRecordingCamera camera;
} TrackRecording;

static void FollowTrackside(SCNNode *camera, GameScene *game, float side) {
    Car *car = game.cars.firstObject;
    PathSample track = [game.track frameAt:car.s];
    camera.simdPosition = car.worldPosition + track.forward * 7 +
                          track.right * (side * 6) + track.up * 3.4f;
    [camera simdLookAt:car.worldPosition + track.forward * 1.7f + track.up * .65f];
}

static void FollowBroadcast(SCNNode *camera, GameScene *game, TrackRecordingCamera angle, BOOL first) {
    Car *car = game.cars.firstObject;
    PathSample track = [game.track frameAt:car.s];
    if (angle == TrackCameraLeft || angle == TrackCameraRight) {
        FollowTrackside(camera, game, angle == TrackCameraLeft ? -1 : 1);
        return;
    }
    if (angle == TrackCameraTrackside) {
        if (first) {
            PathSample anchor = [game.track frameAt:car.s + fmaxf(24, car.speed * 1.25f)];
            camera.simdPosition = anchor.position + anchor.right * (anchor.halfWidth - .7f) + anchor.up * 5.2f;
        }
        [camera simdLookAt:car.worldPosition + track.forward * 4 + track.up * .5f];
        return;
    }
    simd_float3 position = car.worldPosition - track.forward * 21 - track.right * 14 + track.up * 23;
    if (!first) position = simd_mix(camera.simdPosition, position, (simd_float3){.13f, .13f, .13f});
    camera.simdPosition = position;
    [camera simdLookAt:car.worldPosition + track.forward * 14 + track.right * 1.5f];
}

static BOOL CleanFrame(GameScene *game) {
    Car *player = game.cars.firstObject;
    BOOL clean = YES;
    for (RaceEvent *event in [game drainEvents])
        if (event.kind == RaceEventKindCollision) clean = NO;
    for (Car *car in game.cars)
        if (simd_distance(car.worldPosition, player.worldPosition) < 38 && (car.scraping || car.upright < .60f))
            clean = NO;
    return clean;
}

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
    BOOL race = [defaults boolForKey:@"recordRace"];
    NSArray<TrackDefinition *> *library = TrackLibrary.all;
    if (race && only.count)
        library = [library arrayByAddingObjectsFromArray:TrackLibrary.career];
    NSInteger width = [defaults integerForKey:@"recordWidth"];
    NSInteger height = [defaults integerForKey:@"recordHeight"];
    CGSize size = width >= 320 && width <= 4096 && height >= 240 && height <= 4096
                      ? CGSizeMake(width, height)
                      : CGSizeMake(1280, 720);
    NSString *camera = [defaults stringForKey:@"recordCamera"] ?: @"chase";
    NSUInteger angle = [@[ @"chase", @"left", @"right", @"trackside", @"drone" ] indexOfObject:camera];
    TrackRecording recording = {
        .size = size, .seconds = stillsOnly ? 0 : seconds,
        .start = fmax(0, [defaults doubleForKey:@"recordStart"]),
        .race = race, .clip = [defaults boolForKey:@"recordClip"], .clean = [defaults boolForKey:@"recordClean"],
        .camera = angle == NSNotFound ? TrackCameraChase : (TrackRecordingCamera)angle,
    };
    [NSThread detachNewThreadWithBlock:^{
        NSURL *out = [NSURL fileURLWithPath:dir isDirectory:YES];
        [NSFileManager.defaultManager createDirectoryAtURL:out
                               withIntermediateDirectories:YES
                                                attributes:nil
                                                     error:nil];
        if (stillsOnly && [defaults boolForKey:@"recordShowroom"]) {
            dispatch_sync(dispatch_get_main_queue(), ^{
                ShowroomView *room = [[ShowroomView alloc] initWithShowsStudio:NO];
                room.frame = (CGRect){CGPointZero, size};
                [room setCars:@[Profile.shared.selectedCar.design] selected:0];
                SCNRenderer *camera = [SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];
                camera.scene = room.scene;
                camera.pointOfView = room.pointOfView;
                for (int i = 0; i < 2; i++) {
                    UIImage *still = [camera snapshotAtTime:i * 7.0 withSize:size
                                           antialiasingMode:SCNAntialiasingModeMultisampling4X];
                    NSString *name = [NSString stringWithFormat:@"showroom-%d.png", i];
                    if (![self writeImage:still name:name dir:out error:nil]) NSLog(@"[record] failed %@", name);
                }
                room.playing = NO;
            });
        }
        [library
            enumerateObjectsUsingBlock:^(TrackDefinition *definition, NSUInteger index, BOOL *stop) {
                if (only && ![only containsObject:@(index)]) return;
                @autoreleasepool {
                    NSError *error = nil;
                    if (![self record:definition
                                index:(NSInteger)index
                                  dir:out
                            recording:recording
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
    if (!png) return NO;
    return [png writeToURL:[dir URLByAppendingPathComponent:name] options:0 error:error];
}
+ (BOOL)record:(TrackDefinition *)definition
         index:(NSInteger)index
           dir:(NSURL *)dir
       seconds:(double)seconds
          size:(CGSize)size
           fps:(int32_t)fps
         error:(NSError **)error {
    TrackRecording recording = {.size = size, .seconds = seconds};
    return [self record:definition index:index dir:dir recording:recording fps:fps error:error];
}
+ (BOOL)record:(TrackDefinition *)definition
         index:(NSInteger)index
           dir:(NSURL *)dir
     recording:(TrackRecording)recording
           fps:(int32_t)fps
         error:(NSError **)error {
    CGSize size = recording.size;
    BOOL race = recording.race;
    NSDate *start = NSDate.date;
    NSInteger careerIndex = index - (NSInteger)TrackLibrary.all.count;
    CircuitEvent *event =
        race && careerIndex >= 0 && careerIndex < (NSInteger)Events.all.count ? Events.all[careerIndex] : nil;
    GameScene *game;
    if (event) {
        CarDesign *player = BlueprintDesign(BlueprintMake(1401, 0, .54, CarClassBudget(event.carClass)));
        RaceConfig *config = [[RaceConfig alloc] initWithDefinition:definition player:player event:event];
        game = [[GameScene alloc] initWithConfig:config];
    } else {
        game = [[GameScene alloc] initWithDefinition:definition audio:NO];
    }
    if (race) {
        game.debugDriver = @(recording.clean ? GameSceneDebugDriverFilming : GameSceneDebugDriverRival);
        if (recording.clean) [game restart];
    } else {
        game.autoDrive = YES;
    }
    NSLog(@"[record] %@ built in %.2fs (lap %.0f m)", definition.name, -start.timeIntervalSinceNow,
          game.track.totalLength);
    SCNRenderer *renderer = [SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];
    renderer.scene = game.scene;
    NSString *slug = [definition.name.lowercaseString stringByReplacingOccurrencesOfString:@" "
                                                                                withString:@"-"];
    NSString *base = [NSString stringWithFormat:@"%ld-%@", (long)index + 1, slug];
    if (!recording.clip) {
        if (![self writeReferenceFrames:renderer game:game size:size name:base dir:dir error:error])
            return NO;
    }
    renderer.pointOfView = game.cameraNode;
    if (race) {
        [SCNTransaction flush];
        renderer.delegate = game;
        renderer.playing = YES;
    }
    [self advance:renderer game:game race:race toTime:0];
    SCNNode *trackside = [SCNNode node];
    trackside.camera = [game.cameraNode.camera copy];
    trackside.camera.fieldOfView = recording.camera == TrackCameraDrone ? 68 : 61;
    trackside.camera.zFar = 1400;
    if (race) [game.scene.rootNode addChildNode:trackside];
    NSInteger frameCount = (NSInteger)llround(recording.seconds * fps);
    if (!frameCount)
        return [self writeStills:renderer game:game trackside:trackside race:race
                              fps:fps size:size name:base dir:dir error:error];
    NSInteger firstFrame = (NSInteger)llround(recording.start * fps);
    for (NSInteger f = 1; f <= firstFrame; f++) {
        [self advance:renderer game:game race:race toTime:(double)f / fps];
    }
    if (recording.clip) [game drainEvents];
    return [self writeVideo:renderer game:game trackside:trackside recording:recording firstFrame:firstFrame
                  frameCount:frameCount fps:fps name:base dir:dir error:error];
}
+ (void)advance:(SCNRenderer *)renderer game:(GameScene *)game race:(BOOL)race toTime:(double)time {
    if (race) [renderer updateAtTime:time];
    else [game renderer:renderer updateAtTime:time];
}
+ (BOOL)writeReferenceFrames:(SCNRenderer *)renderer
                        game:(GameScene *)game
                        size:(CGSize)size
                        name:(NSString *)base
                         dir:(NSURL *)dir
                       error:(NSError **)error {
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
    return YES;
}
+ (BOOL)writeStills:(SCNRenderer *)renderer
                game:(GameScene *)game
           trackside:(SCNNode *)trackside
                race:(BOOL)race
                 fps:(int32_t)fps
                size:(CGSize)size
                name:(NSString *)base
                 dir:(NSURL *)dir
               error:(NSError **)error {
    double t = 0;
    NSArray<NSNumber *> *times = @[ @2, @9, @16, @23, @30, @37 ];
    for (NSUInteger k = 0; k < times.count; k++) {
        while (t < times[k].doubleValue) {
            t += 1.0 / fps;
            [self advance:renderer game:game race:race toTime:t];
        }
        UIImage *image = [renderer snapshotAtTime:t withSize:size antialiasingMode:SCNAntialiasingModeMultisampling4X];
        if (![self writeImage:image name:[NSString stringWithFormat:@"%@-still%lu.png", base, (unsigned long)k]
                          dir:dir error:error]) return NO;
        if (race) {
            FollowTrackside(trackside, game, k % 2 ? -1 : 1);
            renderer.pointOfView = trackside;
            UIImage *pass = [renderer snapshotAtTime:t withSize:size antialiasingMode:SCNAntialiasingModeMultisampling4X];
            if (![self writeImage:pass name:[NSString stringWithFormat:@"%@-pass%lu.png", base, (unsigned long)k]
                              dir:dir error:error]) return NO;
            renderer.pointOfView = game.cameraNode;
        }
    }
    return YES;
}
+ (BOOL)writeVideo:(SCNRenderer *)renderer
               game:(GameScene *)game
          trackside:(SCNNode *)trackside
          recording:(TrackRecording)recording
         firstFrame:(NSInteger)firstFrame
         frameCount:(NSInteger)frameCount
                fps:(int32_t)fps
               name:(NSString *)base
                dir:(NSURL *)dir
              error:(NSError **)error {
    CGSize size = recording.size;
    NSURL *url = [dir URLByAppendingPathComponent:[base stringByAppendingString:@".mp4"]];
    [NSFileManager.defaultManager removeItemAtURL:url error:nil];
    AVAssetWriter *writer = [[AVAssetWriter alloc] initWithURL:url fileType:AVFileTypeMPEG4 error:error];
    if (!writer) return NO;
    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{
        AVVideoCodecKey : AVVideoCodecTypeH264,
        AVVideoWidthKey : @((NSInteger)size.width),
        AVVideoHeightKey : @((NSInteger)size.height),
        AVVideoCompressionPropertiesKey : @{AVVideoAverageBitRateKey : @14000000},
    }];
    input.expectsMediaDataInRealTime = NO;
    AVAssetWriterInputPixelBufferAdaptor *adaptor = [AVAssetWriterInputPixelBufferAdaptor
        assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input sourcePixelBufferAttributes:@{
            (id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA),
            (id)kCVPixelBufferWidthKey : @((NSInteger)size.width),
            (id)kCVPixelBufferHeightKey : @((NSInteger)size.height),
        }];
    [writer addInput:input];
    if (![writer startWriting]) {
        if (error) *error = writer.error;
        return NO;
    }
    [writer startSessionAtSourceTime:kCMTimeZero];
    NSInteger stillEvery = MAX(1, frameCount / 6);
    NSDate *renderStart = NSDate.date;
    BOOL sideCamera = recording.race && recording.camera != TrackCameraChase;
    NSMutableArray *driveAudio = recording.clip ? [NSMutableArray arrayWithCapacity:frameCount] : nil;
    if (sideCamera) renderer.pointOfView = trackside;
    for (NSInteger f = 0; f < frameCount; f++) {
        @autoreleasepool {
            double t = (double)(firstFrame + f + 1) / fps;
            [self advance:renderer game:game race:recording.race toTime:t];
            if (sideCamera) FollowBroadcast(trackside, game, recording.camera, f == 0);
            UIImage *image = [renderer snapshotAtTime:t
                                             withSize:size
                                     antialiasingMode:SCNAntialiasingModeMultisampling4X];
            if (!recording.clip && f % stillEvery == stillEvery / 2 &&
                ![self writeImage:image
                             name:[NSString stringWithFormat:@"%@-still%ld.png", base, (long)(f / stillEvery)]
                              dir:dir
                            error:error])
                return NO;
            CVPixelBufferPoolRef pool = adaptor.pixelBufferPool;
            CGImageRef cg = image.CGImage;
            if (!pool || !cg) continue;
            while (!input.readyForMoreMediaData && writer.status == AVAssetWriterStatusWriting)
                [NSThread sleepForTimeInterval:0.002];
            if (writer.status != AVAssetWriterStatusWriting) {
                if (error) *error = writer.error;
                return NO;
            }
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
            BOOL appended = [adaptor appendPixelBuffer:buffer withPresentationTime:CMTimeMake(f, fps)];
            CVPixelBufferRelease(buffer);
            if (!appended) {
                if (error) *error = writer.error;
                return NO;
            }
            if (driveAudio) {
                HUDState *hud = game.hud;
                float speed = fminf(1, fabsf(hud.speedKMH) / (3.6f * game.config.player.spec.topSpeed));
                [driveAudio addObject:@[@(speed), @(hud.skidding), @(hud.boosting), @(CleanFrame(game))]];
            }
            if (f % 150 == 0)
                NSLog(@"[record] %@ frame %ld/%ld (%.1f fps)", base, (long)f, (long)frameCount,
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
    if (driveAudio) {
        NSData *data = [NSJSONSerialization dataWithJSONObject:driveAudio options:0 error:error];
        NSURL *telemetry = [url.URLByDeletingPathExtension URLByAppendingPathExtension:@"json"];
        if (!data || ![data writeToURL:telemetry options:NSDataWritingAtomic error:error]) return NO;
    }
    NSLog(@"[record] wrote %@.mp4", base);
    return YES;
}
@end
