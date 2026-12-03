#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>

static void Fail(NSString *message) { @throw [NSException exceptionWithName:@"PreviewError" reason:message userInfo:nil]; }
static void Check(BOOL condition, NSError *error, NSString *message) { if (!condition) Fail(error.localizedDescription ?: message); }
static CMTime Seconds(double value) { return CMTimeMakeWithSeconds(value, 600); }
static AVAssetTrack *Track(AVAsset *asset, AVMediaType type, NSString *message) {
    AVAssetTrack *track = [asset tracksWithMediaType:type].firstObject;
    if (!track) Fail(message);
    return track;
}
static void Export(AVAssetExportSession *session, NSURL *output) {
    session.outputURL = output;
    session.outputFileType = AVFileTypeMPEG4;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [session exportAsynchronouslyWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    Check(session.status == AVAssetExportSessionStatusCompleted, session.error, @"Export failed");
}
static void EncodeSoundtrack(AVMutableComposition *soundtrack, AVAudioMix *mix, NSURL *url) {
    NSError *error = nil;
    AVAssetReader *reader = [[AVAssetReader alloc] initWithAsset:soundtrack error:&error];
    Check(reader != nil, error, @"Cannot create soundtrack reader");
    AVAssetReaderAudioMixOutput *samples = [[AVAssetReaderAudioMixOutput alloc] initWithAudioTracks:[soundtrack tracksWithMediaType:AVMediaTypeAudio] audioSettings:@{
        AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @48000, AVNumberOfChannelsKey: @2,
        AVLinearPCMBitDepthKey: @16, AVLinearPCMIsFloatKey: @NO}];
    samples.audioMix = mix;
    AVAssetWriter *writer = [[AVAssetWriter alloc] initWithURL:url fileType:AVFileTypeAppleM4A error:&error];
    Check(writer != nil, error, @"Cannot create soundtrack writer");
    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:@{
        AVFormatIDKey: @(kAudioFormatMPEG4AAC), AVEncoderBitRateKey: @256000, AVSampleRateKey: @48000, AVNumberOfChannelsKey: @2}];
    Check([reader canAddOutput:samples] && [writer canAddInput:input], nil, @"Cannot configure the soundtrack");
    [reader addOutput:samples]; [writer addInput:input];
    Check([reader startReading], reader.error, @"Cannot start soundtrack reader");
    Check([writer startWriting], writer.error, @"Cannot start soundtrack writer");
    [writer startSessionAtSourceTime:kCMTimeZero];
    CMSampleBufferRef sample;
    while ((sample = [samples copyNextSampleBuffer])) {
        while (!input.readyForMoreMediaData) {
            Check(writer.status == AVAssetWriterStatusWriting, writer.error, @"Soundtrack encoding stopped");
            [NSThread sleepForTimeInterval:0.005];
        }
        BOOL appended = [input appendSampleBuffer:sample];
        CFRelease(sample);
        Check(appended, writer.error, @"Cannot append soundtrack audio");
    }
    Check(reader.status == AVAssetReaderStatusCompleted, reader.error, @"Incomplete soundtrack");
    [input markAsFinished];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    Check(writer.status == AVAssetWriterStatusCompleted, writer.error, @"Cannot write the soundtrack");
}
static void Combine(NSURL *video, NSURL *audio, NSURL *output) {
    AVMutableComposition *composition = [AVMutableComposition composition];
    NSArray *urls = @[video, audio], *types = @[AVMediaTypeVideo, AVMediaTypeAudio];
    for (NSUInteger i = 0; i < urls.count; i++) {
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:urls[i] options:nil];
        AVAssetTrack *source = Track(asset, types[i], @"Cannot combine App Preview tracks");
        AVMutableCompositionTrack *destination = [composition addMutableTrackWithMediaType:types[i] preferredTrackID:kCMPersistentTrackID_Invalid];
        Check(destination != nil, nil, @"Cannot combine App Preview tracks");
        NSError *error = nil;
        BOOL ok = [destination insertTimeRange:CMTimeRangeMake(kCMTimeZero, asset.duration) ofTrack:source atTime:kCMTimeZero error:&error];
        Check(ok, error, @"Cannot combine App Preview tracks");
    }
    AVAssetExportSession *session = [[AVAssetExportSession alloc] initWithAsset:composition presetName:AVAssetExportPresetPassthrough];
    Check(session != nil, nil, @"Cannot package App Preview");
    session.shouldOptimizeForNetworkUse = YES;
    Export(session, output);
}
static void MakePreview(NSURL *directory, NSURL *output, CGSize size) {
    NSArray *clips = @[@[@"action", @0.4, @5.2], @[@"story", @1.8, @3.8], @[@"patrol", @0.7, @4.5], @[@"action", @5.6, @3.0]];
    AVMutableComposition *composition = [AVMutableComposition composition], *soundtrack = [AVMutableComposition composition];
    AVMutableCompositionTrack *video = [composition addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:kCMPersistentTrackID_Invalid];
    AVMutableCompositionTrack *audio = [soundtrack addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
    Check(video && audio, nil, @"Cannot create the preview tracks");
    CMTime cursor = kCMTimeZero;
    NSMutableArray *instructions = [NSMutableArray array];
    for (NSArray *clip in clips) {
        NSString *filename = [clip[0] stringByAppendingPathExtension:@"mp4"];
        AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[directory URLByAppendingPathComponent:filename] options:nil];
        AVAssetTrack *source = Track(asset, AVMediaTypeVideo, [@"No video track in " stringByAppendingString:filename]);
        CGRect bounds = CGRectStandardize(CGRectApplyAffineTransform((CGRect){CGPointZero, source.naturalSize}, source.preferredTransform));
        double start = [clip[1] doubleValue], duration = [clip[2] doubleValue];
        Check(CMTimeGetSeconds(source.timeRange.duration) - start >= duration, nil, [NSString stringWithFormat:@"%@ needs at least %g seconds", filename, start + duration]);
        CMTimeRange range = CMTimeRangeMake(Seconds(start), Seconds(duration));
        NSError *error = nil;
        BOOL ok = [video insertTimeRange:range ofTrack:source atTime:cursor error:&error];
        Check(ok, error, @"Cannot insert video");
        CGFloat scale = size.width / bounds.size.width;
        CGAffineTransform transform = CGAffineTransformConcat(source.preferredTransform, CGAffineTransformMakeTranslation(-CGRectGetMinX(bounds), -CGRectGetMinY(bounds)));
        transform = CGAffineTransformConcat(transform, CGAffineTransformMakeScale(scale, scale));
        transform = CGAffineTransformConcat(transform, CGAffineTransformMakeTranslation(0, (size.height - scale * bounds.size.height) / 2));
        AVMutableVideoCompositionLayerInstruction *layer = [AVMutableVideoCompositionLayerInstruction videoCompositionLayerInstructionWithAssetTrack:video];
        [layer setTransform:transform atTime:cursor];
        AVMutableVideoCompositionInstruction *instruction = [AVMutableVideoCompositionInstruction videoCompositionInstruction];
        instruction.timeRange = CMTimeRangeMake(cursor, range.duration);
        instruction.layerInstructions = @[layer];
        [instructions addObject:instruction];
        cursor = CMTimeAdd(cursor, range.duration);
    }
    AVURLAsset *music = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:@"Resources/Audio/lancer-flight.mp3"] options:nil];
    AVAssetTrack *source = Track(music, AVMediaTypeAudio, @"Cannot load Lancer Flight");
    NSError *error = nil;
    BOOL ok = [audio insertTimeRange:CMTimeRangeMake(Seconds(36.5), cursor) ofTrack:source atTime:kCMTimeZero error:&error];
    Check(ok, error, @"Cannot insert soundtrack");
    AVMutableAudioMixInputParameters *volume = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:audio];
    [volume setVolumeRampFromStartVolume:0 toEndVolume:0.72 timeRange:CMTimeRangeMake(kCMTimeZero, Seconds(0.18))];
    [volume setVolumeRampFromStartVolume:0.72 toEndVolume:0 timeRange:CMTimeRangeMake(CMTimeSubtract(cursor, Seconds(0.75)), Seconds(0.75))];
    AVMutableAudioMix *mix = [AVMutableAudioMix audioMix]; mix.inputParameters = @[volume];
    AVMutableVideoComposition *layout = [AVMutableVideoComposition videoComposition];
    layout.renderSize = size; layout.frameDuration = CMTimeMake(1, 30); layout.instructions = instructions;
    AVAssetExportSession *session = [[AVAssetExportSession alloc] initWithAsset:composition presetName:AVAssetExportPresetHighestQuality];
    Check(session != nil, nil, @"Cannot create App Preview export"); session.videoComposition = layout;
    NSURL *temp = [[output URLByDeletingLastPathComponent] URLByAppendingPathComponent:[@".preview-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    ok = [NSFileManager.defaultManager createDirectoryAtURL:temp withIntermediateDirectories:NO attributes:nil error:&error];
    Check(ok, error, @"Cannot create temporary directory");
    @try {
        NSURL *picture = [temp URLByAppendingPathComponent:@"picture.mp4"], *musicTrack = [temp URLByAppendingPathComponent:@"soundtrack.m4a"];
        Export(session, picture); EncodeSoundtrack(soundtrack, mix, musicTrack); Combine(picture, musicTrack, output);
    } @finally { [NSFileManager.defaultManager removeItemAtURL:temp error:nil]; }
    printf("Wrote %gs to %s\n", CMTimeGetSeconds(cursor), output.path.UTF8String);
}
static void SaveFrame(NSURL *input, double time, NSURL *output) {
    AVAssetImageGenerator *generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:[AVURLAsset URLAssetWithURL:input options:nil]];
    generator.appliesPreferredTrackTransform = YES; generator.requestedTimeToleranceBefore = Seconds(0.1); generator.requestedTimeToleranceAfter = Seconds(0.1);
    NSError *error = nil;
    CGImageRef frame = [generator copyCGImageAtTime:Seconds(time) actualTime:NULL error:&error];
    Check(frame != NULL, error, @"Cannot extract frame");
    CGImageDestinationRef jpeg = CGImageDestinationCreateWithURL((__bridge CFURLRef)output, CFSTR("public.jpeg"), 1, NULL);
    if (!jpeg) { CGImageRelease(frame); Fail([@"Cannot create " stringByAppendingString:output.path]); }
    CGImageDestinationAddImage(jpeg, frame, (__bridge CFDictionaryRef)@{(__bridge NSString *)kCGImageDestinationLossyCompressionQuality: @0.91});
    BOOL ok = CGImageDestinationFinalize(jpeg); CFRelease(jpeg); CGImageRelease(frame);
    Check(ok, nil, [@"Cannot write " stringByAppendingString:output.path]);
}
static void Inspect(NSURL *input) {
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:input options:nil];
    AVAssetTrack *video = Track(asset, AVMediaTypeVideo, [@"No video track in " stringByAppendingString:input.lastPathComponent]);
    printf("%s: %d×%d, %g fps, %gs, %lu audio tracks\n", input.lastPathComponent.UTF8String, (int)video.naturalSize.width, (int)video.naturalSize.height, video.nominalFrameRate, CMTimeGetSeconds(video.timeRange.duration), (unsigned long)[asset tracksWithMediaType:AVMediaTypeAudio].count);
}
int main(int argc, const char *argv[]) {
    @autoreleasepool { @try {
        if (argc == 3 && !strcmp(argv[1], "--inspect")) Inspect([NSURL fileURLWithPath:@(argv[2])]);
        else if (argc == 5 && !strcmp(argv[1], "--frame")) {
            char *end; double time = strtod(argv[3], &end);
            if (end == argv[3] || *end) Fail(@"Invalid frame time");
            SaveFrame([NSURL fileURLWithPath:@(argv[2])], time, [NSURL fileURLWithPath:@(argv[4])]);
        } else if (argc == 4 && (!strcmp(argv[3], "ipad") || !strcmp(argv[3], "iphone"))) {
            CGSize size = !strcmp(argv[3], "ipad") ? CGSizeMake(1600, 1200) : CGSizeMake(1920, 886);
            MakePreview([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES], [NSURL fileURLWithPath:@(argv[2])], size);
        } else Fail(@"StorePreview <capture directory> <output.mp4> <ipad|iphone>, --frame <input.mp4> <seconds> <output.jpg>, or --inspect <input.mp4>");
    } @catch (NSException *exception) { fprintf(stderr, "StorePreview: %s\n", exception.reason.UTF8String); return 1; } }
    return 0;
}
