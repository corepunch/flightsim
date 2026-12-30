#import "../Racing.h"
#import "../../../../plugins/capture/Capture.h"

#import "TrackRecordingCamera.h"

typedef struct {
    CGSize size;
    double seconds, start;
    BOOL race, clip, clean;
    TrackRecordingCamera camera;
} TrackRecording;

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
    NSString *capture = [defaults stringForKey:@"recordCapture"];
    if (capture.length && [capture isEqualToString:capture.lastPathComponent] &&
        ![capture isEqualToString:@"."] && ![capture isEqualToString:@".."]) {
        NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory
                                                             inDomains:NSUserDomainMask].firstObject;
        dir = [[caches URLByAppendingPathComponent:capture isDirectory:YES] path];
    }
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
                    UIImage *still = CaptureSnapshot(camera, i * 7.0, size);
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
    return CaptureWritePNG(image, [dir URLByAppendingPathComponent:name], error);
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
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    SCNRenderer *renderer = device ? [SCNRenderer rendererWithDevice:device options:nil] : nil;
    id<MTLCommandQueue> queue = renderer.commandQueue ?: [device newCommandQueue];
    if (!renderer || !queue) {
        if (error) *error = [NSError errorWithDomain:@"ArclineCapture" code:1
                                            userInfo:@{NSLocalizedDescriptionKey:@"Metal capture is unavailable"}];
        return NO;
    }
    RaceConfig *config;
    if (event) {
        CarDesign *player = BlueprintDesign(BlueprintMake(1401, 0, .54, CarClassBudget(event.carClass)));
        config = [[RaceConfig alloc] initWithDefinition:definition player:player event:event];
    } else {
        config = [[RaceConfig alloc] initWithDefinition:definition carIndex:0];
    }
    GameScene *game = [[GameScene alloc] initWithConfig:config commandQueue:queue];
    if (!game) {
        if (error) *error = [NSError errorWithDomain:@"ArclineCapture" code:2
                                            userInfo:@{NSLocalizedDescriptionKey:@"Cannot initialize the Metal race"}];
        return NO;
    }
    if (race) {
        game.debugDriver = @(recording.clean ? GameSceneDebugDriverFilming : GameSceneDebugDriverRival);
        if (recording.clean) [game restart];
    } else {
        game.autoDrive = YES;
    }
    NSLog(@"[record] %@ built in %.2fs (lap %.0f m)", definition.name, -start.timeIntervalSinceNow,
          game.track.totalLength);
    renderer.scene = game.scene;
    CaptureWorld *capture = [[CaptureWorld alloc] initWithRenderer:renderer world:game.worldScene];
    if (!capture) {
        if (error) *error = [NSError errorWithDomain:@"ArclineCapture" code:3
                                            userInfo:@{NSLocalizedDescriptionKey:@"Cannot initialize world capture"}];
        return NO;
    }
    NSString *slug = [definition.name.lowercaseString stringByReplacingOccurrencesOfString:@" "
                                                                                withString:@"-"];
    NSString *base = [NSString stringWithFormat:@"%ld-%@", (long)index + 1, slug];
    if (!recording.clip) {
        if (![self writeReferenceFrames:renderer capture:capture game:game size:size name:base dir:dir error:error])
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
    CaptureTimeline interval = CaptureInterval(recording.start, recording.seconds, fps);
    if (!interval.frameCount)
        return [self writeStills:renderer capture:capture game:game trackside:trackside race:race
                              fps:fps size:size name:base dir:dir error:error];
    for (NSInteger f = 1; f <= interval.firstFrame; f++) {
        [self advance:renderer game:game race:race toTime:(double)f / fps];
    }
    if (recording.clip) [game drainEvents];
    return [self writeVideo:renderer capture:capture game:game trackside:trackside recording:recording
                interval:interval name:base dir:dir error:error];
}
+ (void)advance:(SCNRenderer *)renderer game:(GameScene *)game race:(BOOL)race toTime:(double)time {
    if (race) [renderer updateAtTime:time];
    else [game renderer:renderer updateAtTime:time];
}
+ (BOOL)writeReferenceFrames:(SCNRenderer *)renderer
                     capture:(CaptureWorld *)capture
                        game:(GameScene *)game
                        size:(CGSize)size
                        name:(NSString *)base
                         dir:(NSURL *)dir
                       error:(NSError **)error {
    SCNNode *overview = [SCNNode node];
    SCNCamera *camera = [SCNCamera camera];
    simd_float2 extent = game.track.boundsMax - game.track.boundsMin;
    camera.projectionDirection = SCNCameraProjectionDirectionHorizontal;
    camera.fieldOfView = 60;
    CGFloat altitude = fmaxf(extent.x, extent.y) * 0.6f / tanf((float)M_PI / 6);
    camera.zNear = 1;
    camera.zFar = altitude + 2000;
    overview.camera = camera;
    simd_float2 mid = (game.track.boundsMax + game.track.boundsMin) / 2;
    overview.simdPosition = (simd_float3){mid.x, altitude, mid.y};
    overview.simdEulerAngles = (simd_float3){-M_PI_2, 0, 0};
    [game.scene.rootNode addChildNode:overview];
    renderer.pointOfView = overview;
    CGFloat fog = game.scene.fogEndDistance;
    id<TrackCourseRenderer> course = (id<TrackCourseRenderer>)game.worldScene.renderer;
    BOOL worldFog = course.isFogEnabled;
    game.scene.fogEndDistance = 0;
    course.fogEnabled = NO;
    UIImage *map = [capture snapshotAtTime:0 size:CGSizeMake(1200, 1200) error:error];
    course.fogEnabled = worldFog;
    game.scene.fogEndDistance = fog;
    if (!map) return NO;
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
    UIImage *shot = [capture snapshotAtTime:0 size:size error:error];
    if (!shot) return NO;
    if (![self writeImage:shot name:[base stringByAppendingString:@"-start.png"] dir:dir error:error])
        return NO;
    [startCam removeFromParentNode];
    return YES;
}
+ (BOOL)writeStills:(SCNRenderer *)renderer
             capture:(CaptureWorld *)capture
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
        UIImage *image = [capture snapshotAtTime:t size:size error:error];
        if (!image) return NO;
        if (![self writeImage:image name:[NSString stringWithFormat:@"%@-still%lu.png", base, (unsigned long)k]
                          dir:dir error:error]) return NO;
        if (race) {
            FollowTrackside(trackside, game, k % 2 ? -1 : 1);
            renderer.pointOfView = trackside;
            UIImage *pass = [capture snapshotAtTime:t size:size error:error];
            if (!pass) return NO;
            if (![self writeImage:pass name:[NSString stringWithFormat:@"%@-pass%lu.png", base, (unsigned long)k]
                              dir:dir error:error]) return NO;
            renderer.pointOfView = game.cameraNode;
        }
    }
    return YES;
}
+ (BOOL)writeVideo:(SCNRenderer *)renderer
            capture:(CaptureWorld *)capture
               game:(GameScene *)game
          trackside:(SCNNode *)trackside
          recording:(TrackRecording)recording
           interval:(CaptureTimeline)interval
               name:(NSString *)base
                dir:(NSURL *)dir
              error:(NSError **)error {
    CGSize size = recording.size;
    NSURL *url = [dir URLByAppendingPathComponent:[base stringByAppendingString:@".mp4"]];
    [NSFileManager.defaultManager removeItemAtURL:url error:nil];
    CaptureVideo *video = [[CaptureVideo alloc] initWithURL:url size:size fps:interval.fps
        compression:@{AVVideoAverageBitRateKey:@14000000} colors:nil error:error];
    if (!video) return NO;
    NSInteger frameCount = interval.frameCount;
    NSInteger stillEvery = MAX(1, frameCount / 6);
    NSDate *renderStart = NSDate.date;
    BOOL sideCamera = recording.race && recording.camera != TrackCameraChase;
    NSMutableArray *driveAudio = recording.clip ? [NSMutableArray arrayWithCapacity:frameCount] : nil;
    for (NSInteger f = 0; f < frameCount; f++) {
        @autoreleasepool {
            double t = CaptureSampleTime(interval, f);
            [self advance:renderer game:game race:recording.race toTime:t];
            if (sideCamera) {
                FollowBroadcast(trackside, game, recording.camera, f == 0);
                renderer.pointOfView = trackside;
            }
            UIImage *image = [capture snapshotAtTime:t size:size error:error];
            if (sideCamera) renderer.pointOfView = game.cameraNode;
            if (!image) return NO;
            if (!recording.clip && f % stillEvery == stillEvery / 2 &&
                ![self writeImage:image
                             name:[NSString stringWithFormat:@"%@-still%ld.png", base, (long)(f / stillEvery)]
                              dir:dir
                            error:error])
                return NO;
            if (![video appendImage:image.CGImage error:error]) return NO;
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
    if (![video finish:error]) return NO;
    if (driveAudio) {
        NSData *data = [NSJSONSerialization dataWithJSONObject:driveAudio options:0 error:error];
        NSURL *telemetry = [url.URLByDeletingPathExtension URLByAppendingPathExtension:@"json"];
        if (!data || ![data writeToURL:telemetry options:NSDataWritingAtomic error:error]) return NO;
    }
    NSLog(@"[record] wrote %@.mp4", base);
    return YES;
}
@end
