#import "Driftline.h"
#import "App.h"
#import "Render.h"
#import "Common.h"
#import "Audio.h"

@interface DMode : NSObject <LocalGameMode>
@property (nonatomic, readonly) SKScene<ScreenInput> *overlay;
@end

@implementation DMode {
    SceneKitRefresh *_refresh;
    DWorld *_world;
    DRenderer *_renderer;
    DHUD *_hud;
    NSInteger _heardCue;
    BOOL _talkHeld;
}

- (void)failWithMessage:(NSString *)message size:(CGSize)size {
    SKScene *problem = [[SKScene alloc] initWithSize:size];problem.backgroundColor=SKColor.blackColor;
    SKLabelNode *label=[SKLabelNode labelNodeWithText:message];label.fontSize=17;
    label.position=CGPointMake(size.width*.5,size.height*.5);[problem addChild:label];
    _overlay=(SKScene<ScreenInput> *)problem;_world=nil;_renderer=nil;_hud=nil;
}
- (instancetype)initWithRefresh:(SceneKitRefresh *)refresh size:(CGSize)size {
    if (!(self = [super init])) return nil;
    _refresh = refresh;
    NSError *error = nil;
    DTrade *trade = [DTrade loadDefault:&error];
    DPeople *characters=trade?[DPeople new]:nil;
    BOOL crewReady = trade && [characters runtimeReady];
    if (!trade || !crewReady) {
        NSString *crewProblem=[DPeople localPackRequested] ? @"Invalid explicitly selected local character pack. No fallback cast was loaded." : @"Crew runtime pack missing or invalid. Rebuild with flightdeck-v3.";
        NSLog(@"Driftline: %@",trade?crewProblem:error.localizedDescription);
        [self failWithMessage:trade?crewProblem:L10n(@"driftline.load_failed") size:size];
        return self;
    }
    NSURL *previewSave=nil;
    if ([DPeople localPackRequested]) {
        // The selected pack was validated above. Keep local previews out of
        // the normal release career even when launched from the same binary.
        NSURL *support=[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                              inDomains:NSUserDomainMask].firstObject;
        previewSave=DLocalPreviewSaveDirectory(support,NSBundle.mainBundle.bundleIdentifier);
        if (!previewSave) {
            [self failWithMessage:@"Local character preview requires an isolated save location." size:size];
            return self;
        }
    }
    _world=[[DWorld alloc]initWithTrade:trade saveDirectory:previewSave];
    if (!_world) {
        [self failWithMessage:[DPeople localPackRequested]?@"Local character preview save location is unavailable.":L10n(@"driftline.error.hangarregistry") size:size];
        return self;
    }
    _renderer = [[DRenderer alloc] initWithWorld:_world scene:refresh.scene camera:refresh.cameraNode
                                          parent:refresh.localWorld worldScene:refresh.worldScene device:refresh.device characters:characters];
    if(_renderer.stationLoadError){[self failWithMessage:_renderer.stationLoadError size:size];return self;}
    [refresh enablePracticalBloomWithScene:nil];
    _hud = [[DHUD alloc] initWithWorld:_world];
    _overlay = _hud;
    [GameAudio shared];
    NSLog(@"Driftline: hangar sandbox ready");
    return self;
}

- (BOOL)requiresPlayControls { return _world != nil; }
#if TARGET_OS_OSX
- (BOOL)usesRelativeMouseLook { return _world != nil; }
#endif
#if TARGET_OS_IOS
- (InputTouchLayout)touchLayout { return InputTouchLayoutTwinStick; }
#endif

- (void)applicationResignedActive {}

- (void)step:(float)dt controls:(ControlState)controls actions:(InputAction)actions {
    if (!_world) return;
    BOOL keyboard = !controls.controllerAvailable;
    simd_float2 move = {controls.leftX, controls.leftY};
    if (_world.marketOpen || _world.shipyardOpen || _world.contractsOpen || _world.helpOpen) {
        if (actions & InputActionUp) move.y = 1;
        if (actions & InputActionDown) move.y = -1;
        if (actions & InputActionLeft) move.x = -1;
        if (actions & InputActionRight) move.x = 1;
    }
    float throttle = controls.throttle;
    if (keyboard) {
        if (controls.leftY > 0.05f) throttle = controls.leftY;
        else if (controls.leftY < -0.05f) throttle = 0;
    }
    DInput input = {
        .move = move,
        .look = {controls.rightX, controls.rightY},
        .lookDelta = {controls.mouseLookX * 0.004f, controls.mouseLookY * 0.0032f},
        .throttle = throttle,
        .pitch = controls.pitch != 0 ? controls.pitch : -controls.rightY,
        .yaw = controls.yaw != 0 ? controls.yaw : controls.rightX,
        .roll = controls.roll != 0 ? controls.roll : controls.leftX,
        .fire = controls.fire || (!keyboard && controls.rightTrigger>.5f),
        .boost = controls.boost,
        .confirm = keyboard ? (actions & InputActionConfirm) != 0 : (controls.buttonEdges & InputButtonEdgeA) != 0,
        .market = keyboard ? (actions & InputActionTarget) != 0 : (controls.buttonEdges & InputButtonEdgeY) != 0,
        .back = (actions & InputActionBack) != 0 || (!keyboard && (controls.buttonEdges & InputButtonEdgeB) != 0),
        .sell = keyboard ? (actions & InputActionSecondary) != 0 : (controls.buttonEdges & InputButtonEdgeX) != 0,
        .help = (actions & InputActionToggleHelp) != 0,
        .chart = keyboard && (actions & InputActionNextControl) != 0,
        .cycleWeapon = (actions & InputActionCycleWeapon) != 0 ||
            (!keyboard && (controls.buttonEdges & InputButtonEdgeB) != 0),
    };
    if (_world.activity == DOnFoot && keyboard) {
        // In expert flight controls the right arrow also contributes roll.
        // Adjusting a shop selection must never trigger a purchase.
        BOOL talk = controls.roll > 0.5f && !_world.marketOpen && !_world.shipyardOpen && !_world.contractsOpen;
        if (talk && !_talkHeld) input.confirm = YES;
        _talkHeld = talk;
    } else {
        _talkHeld = NO;
    }
    if (_world.activity == DFlying && keyboard) {
        input.pitch = clampf(-controls.mouseLookY * 0.08f, -1, 1);
        input.yaw = clampf(controls.mouseLookX * 0.08f, -1, 1);
        input.roll = controls.leftX;
        input.throttle = throttle;
    }
    [_world step:dt input:input];
    BOOL flying = _world.activity == DFlying;
    GameAudio *audio=[GameAudio shared];
    [audio shipThrottle:_world.flightThrottle boost:_world.boosting alive:flying];
    [audio frame:dt flying:flying];
    if (_world.cueSerial != _heardCue) {
        if (_world.lastCue.length) [audio play:_world.lastCue];
        _heardCue = _world.cueSerial;
    }
    [_renderer sync:dt viewport:_hud.size];
    if(_renderer.stationLoadError){[self failWithMessage:_renderer.stationLoadError size:_hud.size];return;}
    // Locomotion sound follows the actual shared animation stance clock,
    // rather than a second simulation timer with a guessed stride period.
    NSInteger contacts=_renderer.playerFootContacts;
    for (NSInteger i=0;i<contacts;++i) [audio play:@"footstep"];
    [_hud refresh];
}

@end
