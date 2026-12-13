#import "App.h"
#import "Render.h"
#import "Common.h"
#import "HarborDistrict-Swift.h"

@interface HarborMode : NSObject <LocalGameMode>
@property (nonatomic, readonly) SKScene<ScreenInput> *overlay;
@end

#if TARGET_OS_OSX
static NSData *HarborReadQuestPack(void) {
    NSString *path = [Cvar get:@"cl_harborQuestPack" defaultValue:@"" flags:0
                            help:@"Load a validated local quest pack JSON at startup"].string;
    if (!path.length) return nil;
    NSURL *url = [NSURL fileURLWithPath:path.stringByExpandingTildeInPath];
    NSNumber *regular = nil, *size = nil;
    NSError *error = nil;
    const NSUInteger limit = 256 * 1024;
    if (![url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:&error] || !regular.boolValue ||
        ![url getResourceValue:&size forKey:NSURLFileSizeKey error:&error] || size.unsignedLongLongValue > limit) {
        NSLog(@"Harbor District: expected a local quest pack under 256 KiB (%@)", error.localizedDescription ?: @"invalid file");
        return nil;
    }
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingFromURL:url error:&error];
    NSData *data = [handle readDataUpToLength:limit + 1 error:&error];
    [handle closeFile];
    if (!data.length || data.length > limit) {
        NSLog(@"Harbor District: cannot read quest pack (%@)", error.localizedDescription ?: @"empty or too large");
        return nil;
    }
    return data;
}
#endif

@implementation HarborMode {
    SceneKitRefresh *_refresh;
    HarborSession *_session;
    BOOL _wasFiring, _keyboard;
}

- (instancetype)initWithRefresh:(SceneKitRefresh *)refresh size:(CGSize)size {
    if (!(self = [super init])) return nil;
    _refresh = refresh;
    NSURL *url = FSURL(@"Data", @"missions", @"json");
    NSData *data = url ? [NSData dataWithContentsOfURL:url] : nil;
    _session = data ? [[HarborSession alloc] initWithMissionData:data
        scene:refresh.scene camera:refresh.cameraNode parent:refresh.localWorld worldScene:refresh.worldScene] : nil;
    if (!_session) {
        NSLog(@"HarborDistrict: could not initialize HarborSession from %@", url);
        SKScene *problem = [[SKScene alloc] initWithSize:size];
        problem.backgroundColor = SKColor.blackColor;
        SKLabelNode *message = [SKLabelNode labelNodeWithText:L10n(@"harbor.load_failed")];
        message.position = CGPointMake(size.width * 0.5, size.height * 0.5);
        [problem addChild:message];
        _overlay = (SKScene<ScreenInput> *)problem;
        return self;
    }

#if TARGET_OS_OSX
    NSData *pack = HarborReadQuestPack();
    if (pack) (void)[_session loadQuestPack:pack];
#endif
    _overlay = (SKScene<ScreenInput> *)_session.hud;
    if ([Cvar get:@"cl_harborDemo" defaultValue:@"0" flags:CVAR_CHEAT
              help:@"Stage an automated Harbor District takeoff for capture"].boolValue) [_session enableDemo];
#if TARGET_OS_OSX
    _keyboard = YES;
    [_session setKeyboardHints:_keyboard];
#endif
    NSLog(@"HarborDistrict: running in FlightSim local mode");
    return self;
}

- (BOOL)requiresPlayControls { return _session != nil; }
#if TARGET_OS_OSX
- (BOOL)usesRelativeMouseLook { return _session != nil; }
#endif
#if TARGET_OS_IOS
- (InputTouchLayout)touchLayout { return InputTouchLayoutTwinStick; }
#endif

- (void)applicationResignedActive { _wasFiring = NO; }

- (void)step:(float)dt controls:(ControlState)controls actions:(InputAction)actions {
    if (!_session) return;
    BOOL aircraft = _session.aircraftOccupied;
    simd_float2 move = {controls.leftX, controls.leftY};
    simd_float2 look = {controls.rightX, controls.rightY};
    float pedal = aircraft ? look.y : move.y;
#if TARGET_OS_OSX
    if (!controls.controllerAvailable) look = 0;
#endif
    float gas = fmaxf(0, pedal), brake = fmaxf(0, -pedal);
    if (controls.triggersAvailable) {
        gas = controls.rightTrigger;
        brake = controls.leftTrigger;
    }
    BOOL keyboardMouse = !controls.controllerAvailable;
    BOOL interact = keyboardMouse ? (actions & InputActionConfirm) != 0 : (controls.buttonEdges & InputButtonEdgeA) != 0;
    BOOL photo = keyboardMouse ? (actions & InputActionTarget) != 0 : (controls.buttonEdges & InputButtonEdgeY) != 0;
    BOOL space = (actions & InputActionSpace) != 0;
    BOOL shutter = space || (controls.buttonEdges & InputButtonEdgeX) != 0 ||
        (keyboardMouse && controls.fire && !_wasFiring);
    _wasFiring = keyboardMouse && controls.fire;

#if TARGET_OS_OSX
    BOOL keyboard = !controls.controllerAvailable;
#else
    BOOL keyboard = NO;
#endif
    if (_keyboard != keyboard) {
        _keyboard = keyboard;
        [_session setKeyboardHints:keyboard];
    }
    CGSize size = _refresh.viewSize;
    [SCNTransaction begin];
    [SCNTransaction setDisableActions:YES];
    [_session tick:dt moveX:move.x moveY:move.y lookX:look.x lookY:look.y
          deltaX:controls.mouseLookX deltaY:controls.mouseLookY gas:gas brake:brake
          interact:interact photo:photo shutter:shutter jump:space viewport:size];
    [SCNTransaction commit];
}
@end
