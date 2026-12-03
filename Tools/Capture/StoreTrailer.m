#import <AVFoundation/AVFoundation.h>
#import <CoreVideo/CoreVideo.h>
#import <errno.h>
#import <unistd.h>

static const int frameRate = 30;
static void Fail(NSString *message) { @throw [NSException exceptionWithName:@"TrailerError" reason:message userInfo:nil]; }
static void Check(BOOL condition, NSError *error, NSString *message) { if (!condition) Fail(error.localizedDescription ?: message); }
static CMTime MediaTime(double value) { return CMTimeMakeWithSeconds(value, 48000); }
static void WaitForInput(AVAssetWriterInput *input, AVAssetWriter *writer) {
    while (!input.readyForMoreMediaData) {
        Check(writer.status == AVAssetWriterStatusWriting, writer.error, @"Encoder stopped writing");
        [NSThread sleepForTimeInterval:0.002];
    }
}
static void Finish(AVAssetWriter *writer) {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    Check(writer.status == AVAssetWriterStatusCompleted, writer.error, @"Encoding failed");
}
static void ReadExact(int fd, void *base, size_t bytes) {
    size_t offset = 0;
    while (offset < bytes) {
        ssize_t received = read(fd, (char *)base + offset, bytes - offset);
        if (!received) Fail(@"Renderer ended before the last complete frame");
        if (received < 0) { if (errno == EINTR) continue; Fail([NSString stringWithFormat:@"Reading a renderer frame failed (errno %d)", errno]); }
        offset += received;
    }
}
static void AppendShot(NSDictionary *shot, NSURL *definition, NSURL *app, int width, int height, int startingAt, AVAssetWriter *writer, AVAssetWriterInputPixelBufferAdaptor *adaptor) {
    NSPipe *pipe = [NSPipe pipe]; NSTask *process = [NSTask new];
    process.executableURL = app;
    process.arguments = @[@"--render-frames", definition.path, @(width).stringValue, @(height).stringValue, [shot[@"firstFrame"] stringValue], [shot[@"count"] stringValue]];
    process.standardOutput = pipe;
    NSError *error = nil;
    BOOL started = [process launchAndReturnError:&error];
    Check(started, error, @"Cannot start renderer");
    [pipe.fileHandleForWriting closeFile];
    @try {
        int fd = pipe.fileHandleForReading.fileDescriptor;
        int count = [shot[@"count"] intValue];
        for (int frame = 0; frame < count; frame++) @autoreleasepool {
            WaitForInput(adaptor.assetWriterInput, writer);
            CVPixelBufferRef buffer = NULL;
            Check(adaptor.pixelBufferPool && CVPixelBufferPoolCreatePixelBuffer(NULL, adaptor.pixelBufferPool, &buffer) == kCVReturnSuccess, nil, @"Cannot allocate a video frame");
            @try {
                Check(CVPixelBufferLockBaseAddress(buffer, 0) == kCVReturnSuccess, nil, @"Cannot lock video frame");
                @try {
                    void *base = CVPixelBufferGetBaseAddress(buffer);
                    Check(base != NULL, nil, @"Video frame has no pixel storage");
                    size_t stride = CVPixelBufferGetBytesPerRow(buffer), rowBytes = width * 4;
                    if (stride == rowBytes) ReadExact(fd, base, rowBytes * height);
                    else for (int row = 0; row < height; row++) ReadExact(fd, (char *)base + row * stride, rowBytes);
                } @finally { CVPixelBufferUnlockBaseAddress(buffer, 0); }
                Check([adaptor appendPixelBuffer:buffer withPresentationTime:CMTimeMake(startingAt + frame, frameRate)], writer.error, [NSString stringWithFormat:@"Cannot encode video frame %d", startingAt + frame]);
            } @finally { CVPixelBufferRelease(buffer); }
        }
        [process waitUntilExit];
        Check(process.terminationStatus == 0, nil, [@"Renderer failed in " stringByAppendingString:shot[@"name"]]);
    } @finally {
        [pipe.fileHandleForReading closeFile];
        if (process.running) { [process terminate]; [process waitUntilExit]; }
    }
}
static NSURL *EncodeVideo(NSArray *shots, NSURL *app, NSURL *capture, NSURL *directory, int width, int height, int bitRate, NSString *profile) {
    NSURL *video = [directory URLByAppendingPathComponent:@"video.mp4"];
    NSError *error = nil;
    AVAssetWriter *writer = [[AVAssetWriter alloc] initWithURL:video fileType:AVFileTypeMPEG4 error:&error];
    Check(writer != nil, error, @"Cannot create video encoder");
    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{
        AVVideoCodecKey: AVVideoCodecTypeH264, AVVideoWidthKey: @(width), AVVideoHeightKey: @(height),
        AVVideoCompressionPropertiesKey: @{AVVideoAverageBitRateKey: @(bitRate), AVVideoProfileLevelKey: profile, AVVideoExpectedSourceFrameRateKey: @(frameRate), AVVideoMaxKeyFrameIntervalKey: @(frameRate)},
        AVVideoColorPropertiesKey: @{AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2}}];
    AVAssetWriterInputPixelBufferAdaptor *adaptor = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input sourcePixelBufferAttributes:@{
        (NSString *)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA), (NSString *)kCVPixelBufferWidthKey: @(width), (NSString *)kCVPixelBufferHeightKey: @(height)}];
    Check([writer canAddInput:input], nil, @"H.264 encoder cannot accept this format"); [writer addInput:input];
    Check([writer startWriting], writer.error, @"Cannot start video encoder"); [writer startSessionAtSourceTime:kCMTimeZero];
    NSURL *staged = [directory URLByAppendingPathComponent:@"shot.json"];
    int firstFrame = 0;
    @try {
        for (NSUInteger index = 0; index < shots.count; index++) {
            NSDictionary *shot = shots[index];
            printf("[%lu/%lu] %s\n", (unsigned long)index + 1, (unsigned long)shots.count, [shot[@"name"] UTF8String]); fflush(stdout);
            NSDictionary *source = shot[@"source"]; NSURL *definition;
            if (source[@"preset"]) definition = [[capture URLByAppendingPathComponent:source[@"preset"]] URLByAppendingPathExtension:@"json"];
            else {
                NSData *json = [NSJSONSerialization dataWithJSONObject:source[@"staged"] options:0 error:&error];
                Check(json != nil, error, @"Cannot encode staged shot");
                BOOL ok = [json writeToURL:staged options:0 error:&error]; Check(ok, error, @"Cannot write staged shot"); definition = staged;
            }
            AppendShot(shot, definition, app, width, height, firstFrame, writer, adaptor);
            firstFrame += [shot[@"count"] intValue];
        }
    } @catch (NSException *exception) { [writer cancelWriting]; @throw; }
    [writer endSessionAtSourceTime:CMTimeMake(firstFrame, frameRate)]; [input markAsFinished]; Finish(writer); return video;
}
static AVMutableAudioMixInputParameters *AddAudio(NSString *name, double sourceStart, double start, double length, float gain, double fadeIn, double fadeOut, NSURL *library, AVMutableComposition *composition) {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[[library URLByAppendingPathComponent:name] URLByAppendingPathExtension:@"mp3"] options:nil];
    double duration = MIN(CMTimeGetSeconds(asset.duration) - sourceStart, length);
    AVAssetTrack *source = [asset tracksWithMediaType:AVMediaTypeAudio].firstObject;
    AVMutableCompositionTrack *track = [composition addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
    Check(duration > 0 && source && track, nil, [@"Cannot mix " stringByAppendingString:name]);
    NSError *error = nil; BOOL ok = [track insertTimeRange:CMTimeRangeMake(MediaTime(sourceStart), MediaTime(duration)) ofTrack:source atTime:MediaTime(start) error:&error];
    Check(ok, error, [@"Cannot mix " stringByAppendingString:name]);
    AVMutableAudioMixInputParameters *parameters = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:track];
    float level = gain * 0.60; [parameters setVolume:level atTime:MediaTime(start)];
    if (fadeIn > 0) [parameters setVolumeRampFromStartVolume:0 toEndVolume:level timeRange:CMTimeRangeMake(MediaTime(start), MediaTime(fadeIn))];
    double tail = MIN(fadeOut, duration);
    [parameters setVolumeRampFromStartVolume:level toEndVolume:0 timeRange:CMTimeRangeMake(MediaTime(start + duration - tail), MediaTime(tail))];
    return parameters;
}
static NSURL *EncodeAudio(NSArray *shots, NSURL *library, NSURL *directory) {
    int frames = 0; for (NSDictionary *shot in shots) frames += [shot[@"count"] intValue];
    double duration = (double)frames / frameRate;
    AVMutableComposition *composition = [AVMutableComposition composition];
    NSMutableArray *inputs = [NSMutableArray arrayWithObject:AddAudio(@"lancer-flight", 36.5, 0, duration, 0.67, 0.18, 1.1, library, composition)];
    double start = 0;
    for (NSDictionary *shot in shots) {
        double length = [shot[@"count"] doubleValue] / frameRate;
        for (NSDictionary *cue in shot[@"cues"]) {
            double time = [cue[@"time"] doubleValue];
            [inputs addObject:AddAudio(cue[@"audio"], 0, start + time, length - time, [cue[@"gain"] floatValue], 0, 0.3, library, composition)];
        }
        start += length;
    }
    AVMutableAudioMix *mix = [AVMutableAudioMix audioMix]; mix.inputParameters = inputs;
    NSError *error = nil; AVAssetReader *reader = [[AVAssetReader alloc] initWithAsset:composition error:&error];
    Check(reader != nil, error, @"Cannot read audio mix");
    AVAssetReaderAudioMixOutput *output = [[AVAssetReaderAudioMixOutput alloc] initWithAudioTracks:[composition tracksWithMediaType:AVMediaTypeAudio] audioSettings:@{
        AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @48000, AVNumberOfChannelsKey: @2, AVLinearPCMBitDepthKey: @16, AVLinearPCMIsFloatKey: @NO}];
    output.audioMix = mix; Check([reader canAddOutput:output], nil, @"Cannot read the audio mix"); [reader addOutput:output];
    NSURL *audio = [directory URLByAppendingPathComponent:@"audio.m4a"];
    AVAssetWriter *writer = [[AVAssetWriter alloc] initWithURL:audio fileType:AVFileTypeAppleM4A error:&error]; Check(writer != nil, error, @"Cannot create audio writer");
    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:@{
        AVFormatIDKey: @(kAudioFormatMPEG4AAC), AVEncoderBitRateKey: @256000, AVSampleRateKey: @48000, AVNumberOfChannelsKey: @2}];
    Check([writer canAddInput:input], nil, @"Cannot write the audio mix"); [writer addInput:input];
    Check([reader startReading], reader.error, @"Cannot start reading the audio mix");
    Check([writer startWriting], writer.error, @"Cannot start encoding the audio mix"); [writer startSessionAtSourceTime:kCMTimeZero];
    CMSampleBufferRef sample;
    while ((sample = [output copyNextSampleBuffer])) {
        WaitForInput(input, writer); BOOL ok = [input appendSampleBuffer:sample]; CFRelease(sample);
        Check(ok, writer.error, @"Cannot encode an audio sample");
    }
    Check(reader.status == AVAssetReaderStatusCompleted, reader.error, @"Audio reading ended early");
    [writer endSessionAtSourceTime:MediaTime(duration)]; [input markAsFinished]; Finish(writer); return audio;
}
static void Mux(NSURL *video, NSURL *audio, NSURL *output) {
    AVMutableComposition *composition = [AVMutableComposition composition];
    NSArray *urls = @[video, audio], *types = @[AVMediaTypeVideo, AVMediaTypeAudio];
    for (NSUInteger i = 0; i < urls.count; i++) {
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:urls[i] options:nil];
        AVAssetTrack *source = [asset tracksWithMediaType:types[i]].firstObject;
        AVMutableCompositionTrack *track = [composition addMutableTrackWithMediaType:types[i] preferredTrackID:kCMPersistentTrackID_Invalid];
        Check(source && track, nil, [NSString stringWithFormat:@"Missing %@ track in %@", types[i], [urls[i] lastPathComponent]]);
        NSError *error = nil; BOOL ok = [track insertTimeRange:source.timeRange ofTrack:source atTime:kCMTimeZero error:&error]; Check(ok, error, @"Cannot combine tracks");
    }
    AVAssetExportSession *exporter = [[AVAssetExportSession alloc] initWithAsset:composition presetName:AVAssetExportPresetPassthrough];
    Check(exporter != nil, nil, @"Cannot create a trailer export session");
    exporter.shouldOptimizeForNetworkUse = YES; exporter.outputURL = output; exporter.outputFileType = AVFileTypeMPEG4;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [exporter exportAsynchronouslyWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    Check(exporter.status == AVAssetExportSessionStatusCompleted, exporter.error, @"Trailer export failed");
}
int main(int argc, const char *argv[]) {
    @autoreleasepool { @try {
        NSString *format = argc == 3 ? @(argv[2]) : @"iphone";
        NSDictionary *formats = @{@"iphone": @[@1920, @886, @11000000], @"ipad": @[@1600, @1200, @11000000], @"mac": @[@1920, @1080, @11000000], @"header": @[@3840, @1646, @26000000], @"search": @[@1920, @1280, @11000000], @"draft": @[@960, @444, @4000000]};
        if (argc < 2 || argc > 3 || ![@(argv[1]) hasSuffix:@".mp4"] || !formats[format]) Fail(@"Usage from the repo root: StoreTrailer <output.mp4> [iphone|ipad|mac|header|search|draft]");
        NSFileManager *files = NSFileManager.defaultManager;
        NSURL *root = [NSURL fileURLWithPath:files.currentDirectoryPath isDirectory:YES];
        NSURL *app = [root URLByAppendingPathComponent:@"build/KestrelFrontier.app/Contents/MacOS/KestrelFrontier"];
        Check([files isExecutableFileAtPath:app.path], nil, @"Build the macOS app with make macos first");
        NSURL *output = [NSURL fileURLWithPath:@(argv[1])];
        NSURL *directory = [[output URLByDeletingLastPathComponent] URLByAppendingPathComponent:[@".trailer-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        NSError *error = nil; BOOL ok = [files createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:&error]; Check(ok, error, @"Cannot create temporary directory");
        @try {
            NSURL *capture = [root URLByAppendingPathComponent:@"Tools/Capture"];
            NSData *data = [NSData dataWithContentsOfURL:[capture URLByAppendingPathComponent:@"trailer-shots.json"] options:0 error:&error];
            Check(data != nil, error, @"Cannot read trailer shots");
            NSArray *shots = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error]; Check([shots isKindOfClass:NSArray.class], error, @"Cannot parse trailer shots");
            NSArray *dimensions = formats[format];
            NSString *profile = [format isEqualToString:@"header"] || [format isEqualToString:@"search"] ? AVVideoProfileLevelH264HighAutoLevel : AVVideoProfileLevelH264High40;
            NSURL *video = EncodeVideo(shots, app, capture, directory, [dimensions[0] intValue], [dimensions[1] intValue], [dimensions[2] intValue], profile);
            puts("Mixing game music and effects");
            NSURL *audio = EncodeAudio(shots, [root URLByAppendingPathComponent:@"Resources/Audio"], directory);
            NSURL *result = [directory URLByAppendingPathComponent:@"trailer.mp4"]; Mux(video, audio, result);
            if (rename(result.fileSystemRepresentation, output.fileSystemRepresentation) != 0) Fail([NSString stringWithFormat:@"Cannot install %@ (errno %d)", output.path, errno]);
            printf("Wrote %s\n", output.path.UTF8String);
        } @finally { [files removeItemAtURL:directory error:nil]; }
    } @catch (NSException *exception) { fprintf(stderr, "StoreTrailer: %s\n", exception.reason.UTF8String); return EXIT_FAILURE; } }
    return EXIT_SUCCESS;
}
