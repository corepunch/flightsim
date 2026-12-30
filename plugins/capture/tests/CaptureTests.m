#import "../Capture.h"
#import <assert.h>
#include <math.h>

#if TARGET_OS_IOS || TARGET_OS_TV
#import "../../../sources/world/World.h"
#import <Metal/Metal.h>
#import <SceneKit/SceneKit.h>
#import <UIKit/UIKit.h>

// A native world pass with a distinctive clear color verifies the hybrid
// world/SceneKit/resolve ordering without requiring a game or an asset pack.
@interface CaptureTestWorld : NSObject <WorldRenderer>
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic) NSUInteger worldPasses, resolves;
@end
@implementation CaptureTestWorld
- (SCNNode *)node { return nil; }
- (void)encodeWorld:(id<MTLCommandBuffer>)commands pass:(MTLRenderPassDescriptor *)pass camera:(SCNNode *)camera {
    (void)camera;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(1, 0, 0, 1);
    id<MTLRenderCommandEncoder> encoder = [commands renderCommandEncoderWithDescriptor:pass];
    assert(encoder);
    [encoder endEncoding];
    self.worldPasses++;
}
- (void)resolveWorld:(id<MTLCommandBuffer>)commands pass:(MTLRenderPassDescriptor *)pass {
    (void)commands; (void)pass;
    self.resolves++;
}
@end

// Count green actor pixels and locate their horizontal center before the next
// capture reuses the readback buffer.
static BOOL GreenActorCenter(UIImage *image, double *center) {
    CGImageRef frame = image.CGImage;
    CFDataRef data = frame ? CGDataProviderCopyData(CGImageGetDataProvider(frame)) : NULL;
    if (!data) return NO;
    const UInt8 *bytes = CFDataGetBytePtr(data);
    size_t width = CGImageGetWidth(frame), height = CGImageGetHeight(frame), row = CGImageGetBytesPerRow(frame);
    NSUInteger count = 0;
    double sum = 0;
    for (size_t y = 0; y < height; y++) {
        for (size_t x = 0; x < width; x++) {
            const UInt8 *p = bytes + y * row + x * 4;
            if (p[1] > 160 && p[0] < 100 && p[2] < 100) { count++; sum += x; }
        }
    }
    CFRelease(data);
    if (count < 50) return NO;
    *center = sum / count;
    return YES;
}

static BOOL CheckWorldCapture(void) {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    if (!device) { NSLog(@"World capture test requires a Metal device"); return NO; }
    SCNRenderer *renderer = [SCNRenderer rendererWithDevice:device options:nil];
    SCNScene *scene = [SCNScene scene];
    renderer.scene = scene;
    WorldScene *world = [[WorldScene alloc] initWithParent:scene.rootNode device:device];
    world.commandQueue = renderer.commandQueue ?: [device newCommandQueue];
    world.supportsWorldPass = YES;
    CaptureTestWorld *native = [CaptureTestWorld new];
    world.renderer = native;
    CaptureWorld *capture = [[CaptureWorld alloc] initWithRenderer:renderer world:world];
    if (!capture) return NO;
    NSError *error = nil;
    if ([capture snapshotAtTime:0 size:CGSizeMake(32,32) error:&error] || !error) return NO;
    SCNNode *camera = [SCNNode node];
    renderer.pointOfView = camera;
    error = nil;
    if ([capture snapshotAtTime:0 size:CGSizeMake(32,32) error:&error] || !error) return NO;
    camera.camera = [SCNCamera camera];
    camera.camera.usesOrthographicProjection = YES;
    error = nil;
    if ([capture snapshotAtTime:0 size:CGSizeMake(32,32) error:&error] || !error) return NO;
    camera.camera.usesOrthographicProjection = NO;
    [scene.rootNode addChildNode:camera];
    [renderer updateAtTime:0];
    error = nil;
    UIImage *image = [capture snapshotAtTime:0 size:CGSizeMake(32,32) error:&error];
    if (!image || error || native.worldPasses != 1 || native.resolves != 1) return NO;
    CGImageRef frame = image.CGImage;
    CFDataRef pixels = CGDataProviderCopyData(CGImageGetDataProvider(frame));
    if (!pixels) return NO;
    const UInt8 *pixel = CFDataGetBytePtr(pixels) + 16 * CGImageGetBytesPerRow(frame) + 16 * 4;
    BOOL red = pixel[2] > 240 && pixel[1] < 10 && pixel[0] < 10;
    CFRelease(pixels);
    if (!red) return NO;

    // Keep an actual SceneKit actor visible through the same update/capture
    // sequence used by the recorder: update from gameplay, switch only for
    // the broadcast snapshot, then restore gameplay for the next update.
    [SCNTransaction begin];
    [SCNTransaction setDisableActions:YES];
    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = SCNLightingModelConstant;
    material.diffuse.contents = UIColor.greenColor;
    SCNBox *box = [SCNBox boxWithWidth:1.5 height:1.5 length:1.5 chamferRadius:0];
    box.materials = @[material];
    SCNNode *actor = [SCNNode nodeWithGeometry:box];
    actor.position = SCNVector3Make(0, 0, -6);
    [scene.rootNode addChildNode:actor];
    camera.camera.fieldOfView = 60;
    camera.camera.zNear = .1;
    camera.camera.zFar = 100;
    SCNNode *broadcast = [SCNNode node];
    broadcast.camera = [camera.camera copy];
    broadcast.position = SCNVector3Make(1.5, 0, 0);
    [scene.rootNode addChildNode:broadcast];
    [SCNTransaction commit];
    [SCNTransaction flush];

    double gameplayCenter, broadcastCenter, restoredCenter;
    CGSize size = CGSizeMake(128,128);
    renderer.pointOfView = camera;
    [renderer updateAtTime:1.0 / 30];
    error = nil;
    if (!GreenActorCenter([capture snapshotAtTime:1.0 / 30 size:size error:&error], &gameplayCenter) || error) return NO;
    [renderer updateAtTime:2.0 / 30];
    renderer.pointOfView = broadcast;
    error = nil;
    BOOL visible = GreenActorCenter([capture snapshotAtTime:2.0 / 30 size:size error:&error], &broadcastCenter);
    renderer.pointOfView = camera;
    if (!visible || error) return NO;
    [renderer updateAtTime:3.0 / 30];
    error = nil;
    if (!GreenActorCenter([capture snapshotAtTime:3.0 / 30 size:size error:&error], &restoredCenter) || error) return NO;
    return fabs(gameplayCenter - broadcastCenter) > 12 && fabs(gameplayCenter - restoredCenter) < 3 &&
           native.worldPasses == 4 && native.resolves == 4;
}
#endif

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
#if TARGET_OS_IOS || TARGET_OS_TV
        if (argc == 2 && !strcmp(argv[1], "--world")) return CheckWorldCapture() ? 0 : 1;
#endif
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
