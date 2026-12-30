#import <AppKit/AppKit.h>
#import "Shared.h"
#import "../cgame/HCharacterVisual.h"
#import "../../../plugins/locomotion/review/LocomotionReview.h"

// MARK: - Interactive test floor

@interface PatrolView : SCNView
- (void)start:(HCharacterVisualLibrary *)library;
@end

@implementation PatrolView {
    LocomotionReviewStage *_stage;
    HCharacterVisualLibrary *_library;
    id<HCharacterVisual> _actor;
    HPerson *_person;
    BOOL _held[128], _female, _diagnostics;
    float _yaw, _pitch, _distance;
    double _last;
    int _course;
}
static const char *Courses[] = {"patrol","stairs","ramp","platforms"};

- (BOOL)acceptsFirstResponder { return YES; }
- (void)start:(HCharacterVisualLibrary *)library {
    _library = library;
    _distance = 3.8f;
    _pitch = .21f;
    self.allowsCameraControl = NO;
    self.preferredFramesPerSecond = 60;
    [self resetCourse];
    [NSTimer scheduledTimerWithTimeInterval:1./60 target:self selector:@selector(advance:) userInfo:nil repeats:YES];
}
- (void)resetCourse {
    _stage = [LocomotionReviewStage new];
    [_stage prepareCourse:Courses[_course]];
    self.scene = _stage.scene;
    self.pointOfView = _stage.camera;
    NSString *role = _female ? @"patrol-female" : @"patrol-male";
    _actor = [_library characterWithIdentity:@"player" appearance:role clothVariant:0];
    NSAssert(_actor.node,@"Missing patrol rig");
    [_stage.root addChildNode:_actor.node];
    _person = [[HPerson alloc] initWithID:@"player" position:(simd_float2){-4,0} yaw:M_PI_2 appearance:@"player"];
    _yaw = -M_PI_2;
    _last = 0;
    self.window.title = [NSString stringWithFormat:@"Patrol  ·  %s  ·  %@     |     WASD move    Shift brisk    Drag orbit    Scroll zoom    1–4 course    Tab officer    B balance    R reset",Courses[_course],_female?@"Female":@"Male"];
}
- (void)keyDown:(NSEvent *)event {
    if (event.isARepeat) return;
    unsigned key = event.keyCode;
    if (key < 128) _held[key] = YES;
    switch (key) {
        case 18: case 19: case 20: case 21: _course = key-18; [self resetCourse]; break;
        case 48: _female = !_female; [self resetCourse]; break;
        case 11:
            _diagnostics = !_diagnostics;
            if (!_diagnostics) [_stage hideBiped];
            break;
        case 15: _pitch = .21f; _distance = 3.8f; [self resetCourse]; break;
        case 53: [self.window performClose:nil]; break;
    }
}
- (void)keyUp:(NSEvent *)event { if (event.keyCode < 128) _held[event.keyCode] = NO; }
- (void)mouseDragged:(NSEvent *)event {
    _yaw = remainderf(_yaw - event.deltaX*.008, 2*M_PI);
    _pitch = fmin(1.48,fmax(.01,_pitch+event.deltaY*.008));
}
- (void)scrollWheel:(NSEvent *)event { _distance = fmin(10,fmax(1.2,_distance-event.scrollingDeltaY*.035)); }
- (void)advance:(NSTimer *)timer {
    double now = CACurrentMediaTime();
    float dt = _last ? fmin(.05,now-_last) : 0;
    _last = now;
    if (!self.window.isKeyWindow) memset(_held,0,sizeof(_held));
    if (!(self.window.occlusionState & NSWindowOcclusionStateVisible)) return;
    float right = (_held[2]||_held[124])-(_held[0]||_held[123]);
    float forward = (_held[13]||_held[126])-(_held[1]||_held[125]);
    float speed = (NSEvent.modifierFlags & NSEventModifierFlagShift) ? 1.65f : 1.05f;
    simd_float2 delta = {right*cosf(_yaw)-forward*sinf(_yaw),-right*sinf(_yaw)-forward*cosf(_yaw)};
    if (right || forward) {
        float angle = M_PI-atan2f(delta.x,delta.y)-_person.yaw;
        float turn = remainderf(angle,2*M_PI);
        _person.yaw += fminf(6*dt,fmaxf(-6*dt,turn));
        delta = simd_normalize(delta)*speed*fmaxf(0,cosf(turn));
    }
    simd_float2 next = simd_clamp(_person.position+delta*dt,(simd_float2){-24.6,-24.6},(simd_float2){24.6,24.6});
    _person.speed = dt>0 ? simd_distance(next,_person.position)/dt : 0;
    _person.position = next;
    simd_float3 pos = {next.x,0,next.y};
    void *context = (void *)Courses[_course];
    pos.y = LocomotionReviewRootHeight(Courses[_course],next);
    [_actor setGroundHeight:pos.y query:_course ? LocomotionReviewSupport : NULL context:context];
    _stage.root.simdPosition = pos;
    _stage.root.simdOrientation = simd_quaternion(-_person.yaw,(simd_float3){0,1,0});
    [_actor playAction:HCharacterActionForActor(_person) identity:@"player" player:YES deltaTime:dt];
    if (_diagnostics) {
        LocomotionBipedPose pose;
        simd_float3 landing;
        if ([_actor readBipedPose:&pose landing:&landing]) [_stage showBiped:pose landing:landing];
    }
    [_stage followYaw:_yaw pitch:_pitch distance:_distance];
    [self setNeedsDisplay:YES];
}
@end

@interface PatrolApplication : NSObject <NSApplicationDelegate>
@end
@implementation PatrolApplication
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app { return YES; }
@end

static int CheckOrbit(void) {
    LocomotionReviewStage *stage = [LocomotionReviewStage new];
    for (int i=0; i<=720; ++i) {
        float yaw = i*M_PI/90, pitch = .745f + .735f*sinf(i*.07f);
        [stage followYaw:yaw pitch:pitch distance:3.8f];
        simd_float4x4 view = stage.camera.simdWorldTransform;
        const simd_float3 aim = {0,.95f,0};
        const simd_float3 axis = simd_normalize(view.columns[3].xyz - aim);
        if (!(fabsf(view.columns[0].y)<.0001f && view.columns[1].y>0 &&
              fabsf(view.columns[1].y-cosf(pitch))<.0001f &&
              simd_distance(axis,view.columns[2].xyz)<.0001f)) {
            fprintf(stderr,"Orbit lost world up or camera target at sample %d\n",i);
            return 1;
        }
    }
    puts("721 orbit poses upright");
    return 0;
}

int main(int argc, const char **argv) { @autoreleasepool {
    if (argc == 2 && !strcmp(argv[1],"--check-orbit")) return CheckOrbit();
    FSSetGame(@"HarborDistrict");
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    PatrolApplication *delegate = [PatrolApplication new];
    NSApp.delegate = delegate;
    NSError *error = nil;
    HCharacterVisualLibrary *library = [[HCharacterVisualLibrary alloc] initWithError:&error];
    if (!library) { NSLog(@"%@",error); return 1; }
    NSRect rect = NSMakeRect(0,0,1120,700);
    NSWindow *window = [[NSWindow alloc] initWithContentRect:rect styleMask:NSWindowStyleMaskTitled |
        NSWindowStyleMaskClosable | NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    PatrolView *view = [[PatrolView alloc] initWithFrame:rect options:nil];
    window.contentView = view;
    [view start:library];
    [window center];
    [window makeKeyAndOrderFront:nil];
    [window makeFirstResponder:view];
    [NSApp activateIgnoringOtherApps:YES];
    [NSApp run];
    return 0;
} }
