#import "Harbor.h"
#import "App.h"
#import "Shared.h"
#import "Render.h"
#import "Common.h"
#import "../../../plugins/city/native/CityPresentation.h"

#if TARGET_OS_OSX
@interface HPolygonProblem : NSObject <FXPolygonHUD,ScreenInput>
@end
@implementation HPolygonProblem
- (CGSize)size { return CGSizeMake(1280,720); }
- (void)drawOn:(FXHUDCanvas *)canvas {
    NSString *message=L10n(@"harbor.load_failed");
    [canvas fill:(CGRect){CGPointZero,self.size} color:0x09252aff];
    [canvas text:message at:CGPointMake(640-[canvas widthOf:message size:24]*.5,372) size:24 color:0xf9efd5ff];
}
@end
#endif

@interface HMode : NSObject <LocalGameMode>
#if TARGET_OS_OSX
@property(nonatomic,readonly) id<FXPolygonHUD,ScreenInput> polygonHUD;
#endif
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

@implementation HMode {
    SceneKitRefresh *_refresh;
    HSession *_session;
    Cvar *_sound;
    BOOL _wasFiring,_wasMapOpen;
}

- (instancetype)initWithRefresh:(SceneKitRefresh *)refresh size:(CGSize)size {
    return [self initWithRefresh:refresh size:size hudClass:HHUD.class];
}
#if TARGET_OS_OSX
- (instancetype)initWithPolygonRefresh:(SceneKitRefresh *)refresh size:(CGSize)size {
    return [self initWithRefresh:refresh size:size hudClass:HPolygonHUD.class];
}
#endif
- (instancetype)initWithRefresh:(SceneKitRefresh *)refresh size:(CGSize)size hudClass:(Class)hudClass {
    if (!(self = [super init])) return nil;
    _refresh = refresh;
    NSString *path = [Cvar get:@"cl_harborMap" defaultValue:@"" flags:0
                            help:@"Load a local Harbor District survey directory at startup"].string;
    NSURL *map = path.length ? [NSURL fileURLWithPath:path.stringByExpandingTildeInPath isDirectory:YES] : nil;
    NSData *pack=nil;
    HCityConfigureView(FSGameManifest(FSGame())[@"presentation"]);
#if TARGET_OS_OSX
    pack=HarborReadQuestPack();
#endif
    _session = [[HSession alloc] initWithMapDirectory:map questPack:pack checkpoints:YES checkpointDirectory:nil
        scene:refresh.scene camera:refresh.cameraNode parent:refresh.localWorld worldScene:refresh.worldScene hudClass:hudClass];
    if (!_session) {
        NSLog(@"HarborDistrict: could not initialize HSession from %@", map ?: @"Smena");
#if TARGET_OS_OSX
        if(hudClass==HPolygonHUD.class){ _polygonHUD=[HPolygonProblem new]; return self; }
#endif
        SKScene *problem = [[SKScene alloc] initWithSize:size];
        problem.backgroundColor = SKColor.blackColor;
        SKLabelNode *message = [SKLabelNode labelNodeWithText:L10n(@"harbor.load_failed")];
        message.position = CGPointMake(size.width * 0.5, size.height * 0.5);
        [problem addChild:message];
        _overlay = (SKScene<ScreenInput> *)problem;
        return self;
    }

    _sound=[Cvar get:@"cl_harborAudio" defaultValue:@"1" flags:CVAR_ARCHIVE help:@"Harbor District sound effects"];
    [_session setSoundEnabled:_sound.boolValue];
#if TARGET_OS_OSX
    if(hudClass==HPolygonHUD.class)_polygonHUD=(HPolygonHUD *)_session.hudController;
#endif
    _overlay = (SKScene<ScreenInput> *)_session.hud;
    NSLog(@"HarborDistrict: running in FlightSim local mode");
    return self;
}

- (BOOL)requiresPlayControls { return _session&& !_session.hudController.mapOpen; }
#if TARGET_OS_OSX
- (BOOL)usesRelativeMouseLook { return [self requiresPlayControls]; }
#endif
#if TARGET_OS_IOS
- (InputTouchLayout)touchLayout { return InputTouchLayoutTwinStick; }
#endif

- (void)applicationResignedActive { _wasFiring = NO; }

- (void)step:(float)dt controls:(ControlState)controls actions:(InputAction)actions {
    if (!_session) return;
    [_session setSoundEnabled:_sound.boolValue];
    id<HGameplayHUD> hud=_session.hudController;
    BOOL changed=hud.mapOpen!=_wasMapOpen;
    BOOL mapToggle=HInputToggleMap(controls,actions,hud.mapOpen);
    if(mapToggle&&!changed){hud.mapOpen=!hud.mapOpen;changed=YES;}
    if(hud.mapOpen||changed){
        _wasMapOpen=hud.mapOpen;_wasFiring=controls.fire;
        if(hud.mapOpen&&!changed){
            CGPoint arrows=CGPointMake((float)((actions&InputActionRight)!=0)-(float)((actions&InputActionLeft)!=0),
                                       (float)((actions&InputActionUp)!=0)-(float)((actions&InputActionDown)!=0));
            CGPoint held=controls.controllerAvailable?CGPointMake(controls.leftX,controls.leftY):CGPointMake(controls.rightX,controls.rightY);
            if(PointLength(held)>.1)[hud moveMapCursor:PointScale(PointClampLength(held,1),240*dt)];
            else if(PointLength(arrows)>0)[hud moveMapCursor:PointScale(PointClampLength(arrows,1),18)];
            if((actions&InputActionConfirm)||(controls.buttonEdges&InputButtonEdgeA))[hud confirmMapWaypoint];
            if((actions&(InputActionToggleHelp|InputActionSpace))||(controls.buttonEdges&InputButtonEdgeX))[hud clearMapWaypoint];
            if((actions&InputActionRestart)||(controls.buttonEdges&InputButtonEdgeY))[hud confirmCheckpointRestart];
            if(actions&InputActionNextControl)[hud zoomMap:.3];
            if(actions&InputActionPreviousControl)[hud zoomMap:-.3];
        }
        [_session tick:0 input:(HarborInput){0} viewport:_refresh.viewSize];return;
    }
    HarborInput input = HInputFromControls(controls, actions, &_wasFiring);
    [_session tick:dt input:input viewport:_refresh.viewSize];
}
@end

void HarborDistrictRegister(EngineRegistry *registry) {
    [registry addLocalGame:@"HarborDistrict" modeClass:HMode.class];
}

