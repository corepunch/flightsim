#import "Harbor.h"
#import "HCharacterVisual.h"
#import "LocalPreviewStorage.h"
#import "World.h"
#import "Common.h"
#import <Metal/Metal.h>

@implementation HSession {
    HWorld *_game;
    HCharacterVisualLibrary *_characters;
    HRenderer *_renderer;
    HHUD *_overlay;
    SCNScene *_scene;
    SCNNode *_camera;
    HarborInput _pending;
    float _accumulator;
    BOOL _mapPaused;
    id<HNavigation> _navigation;
    HNavigationGuide *_guide;
    HCheckpointStore *_checkpoints;
    BOOL _checkpointBlocked,_checkpointReset;
    HAudio *_sound;
    BOOL _soundEnabled;
}

- (instancetype)initWithMapDirectory:(NSURL *)map scene:(SCNScene *)scene camera:(SCNNode *)camera
                              parent:(SCNNode *)parent worldScene:(WorldScene *)worldScene {
    return [self initWithMapDirectory:map questPack:nil checkpoints:NO checkpointDirectory:nil scene:scene camera:camera parent:parent worldScene:worldScene];
}
- (instancetype)initWithMapDirectory:(NSURL *)map questPack:(NSData *)pack checkpoints:(BOOL)enabled
                 checkpointDirectory:(NSURL *)checkpointDirectory scene:(SCNScene *)scene camera:(SCNNode *)camera
                              parent:(SCNNode *)parent worldScene:(WorldScene *)worldScene {
    if (!(self = [self initSimulationWithMapDirectory:map questPack:pack checkpoints:enabled
                                  checkpointDirectory:checkpointDirectory])) return nil;
    CGImageRef chart = HCityChart(_game.city);
    if (!chart) return nil;
    _scene = scene;
    _camera = camera;
    _renderer = [[HRenderer alloc] initWithWorld:_game scene:scene camera:camera parent:parent worldScene:worldScene characters:_characters];
    if (!_renderer) return nil;
    _overlay = [[HHUD alloc] initWithChart:chart low:HarborPoint(_game.city.low) high:HarborPoint(_game.city.high) credit:_game.credit];
    if([_game.city respondsToSelector:@selector(navigation)])_navigation=_game.city.navigation;
    [_overlay setCheckpointResetAvailable:_checkpoints!=nil];
    if(_navigation){_guide=[[HNavigationGuide alloc]initWithNavigation:_navigation];[_overlay setNavigationDistricts:_navigation.districts];}
    [self updateHUD:CGSizeMake(1280,720) aspect:16.0f/9];
    return self;
}

- (instancetype)initSimulationWithMapDirectory:(NSURL *)map {
    return [self initSimulationWithMapDirectory:map questPack:nil checkpoints:NO checkpointDirectory:nil];
}

// One production startup for both the interactive session and numerical
// witnesses. A review can own the real world without constructing a chart,
// HUD, materials, city renderer or a duplicate presentation of the same city.
- (instancetype)initSimulationWithMapDirectory:(NSURL *)map questPack:(NSData *)pack checkpoints:(BOOL)enabled
                          checkpointDirectory:(NSURL *)checkpointDirectory {
    if (!(self = [super init])) return nil;
    NSError *error = nil;
    // Validate an explicit local pack before even considering checkpoint
    // restore. The normal stock path remains the original release store.
    _characters=[[HCharacterVisualLibrary alloc]initWithError:&error];
    if (!_characters) { NSLog(@"Harbor District: %@",error.localizedDescription);return nil; }
    BOOL localPreview=_characters.localPackRequested;
    if (enabled&&localPreview&&!checkpointDirectory) {
        NSURL *support=[NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
        checkpointDirectory=LocalPreviewDirectory(support,@"HarborDistrict",NSBundle.mainBundle.bundleIdentifier);
        if (!checkpointDirectory) { NSLog(@"Harbor District: local preview checkpoint directory unavailable");return nil; }
    }
    _game = [[HWorld alloc] initWithDirectory:map content:nil deferTraffic:YES error:&error];
    if (!_game) { NSLog(@"Harbor District: %@",error.localizedDescription); return nil; }
    BOOL packOK=!pack||[self loadQuestPack:pack];
    if(enabled&&packOK){
        // Keep stock identity stable across harmless art/traffic cooks;
        // custom surveys are independently scoped, with physical validation
        // repeated against the actual installed map on every restore.
        NSString *mapID=map?[@"survey:" stringByAppendingString:map.URLByResolvingSymlinksInPath.URLByStandardizingPath.path]:@"smena";
        NSString *identity=HCheckpointIdentity(_game.missions.definitions,mapID);
        if(identity)_checkpoints=[[HCheckpointStore alloc]initWithIdentity:identity directory:checkpointDirectory strictDirectory:localPreview];
        if(localPreview&&!_checkpoints) { NSLog(@"Harbor District: refused invalid local preview checkpoint location");return nil; }
        _game.checkpointingEnabled=_checkpoints!=nil;
        NSError *readError=nil;NSDictionary *record=[_checkpoints read:&readError];
        if(!readError&&record&&![_game restoreCompletedCheckpoint:record error:&readError]&&!readError)
            HInvalid(&readError,@"Checkpoint could not be restored");
        _checkpointBlocked=readError!=nil;
        if(_checkpointBlocked){
            NSLog(@"Harbor District: retained unreadable checkpoint: %@",readError.localizedDescription);
            [_game notice:@"harbor.notice.checkpoint_unreadable"];
        }
    }
    // Restored player/mission cars reserve their actual positions before
    // fresh public buses and ordinary ambient traffic choose stations.
    // Only surveys cooked with validated, unobstructed pull-outs opt into
    // this local ambient feature. Never serialize it into an authored mission.
    if(packOK&&[_game.city respondsToSelector:@selector(serviceBays)]&&_game.city.serviceBays.count)
        [_game enableServiceResponsePilot];
    if(![_game startTraffic:&error]){NSLog(@"Harbor District: %@",error.localizedDescription);return nil;}
    // The session has restored its real checkpoint/quest and seeded the
    // complete authored fleet. No passengers or stops are created here.
    if(packOK)[_game startScheduledPassengers];
    return self;
}

static CGPoint HarborPoint(simd_float2 p) { return CGPointMake(p.x,p.y); }

- (HWorld *)world { return _game; }
- (HCharacterVisualLibrary *)characterLibrary { return _characters; }
- (SKScene *)hud { return _overlay; }
- (void)setSoundEnabled:(BOOL)enabled {
    _soundEnabled=enabled;
    if(enabled&&!_sound)_sound=[HAudio new];
    [_sound setEnabled:enabled];
}
- (BOOL)loadQuestPack:(NSData *)data {
    if(_checkpoints)return NO; // identity cannot change after opening a checkpoint
    NSError *error = nil;
    if ([_game installQuestPack:data error:&error]) return YES;
    NSLog(@"Harbor District: rejected quest pack: %@",error.localizedDescription);
    return NO;
}

- (void)updateHUD:(CGSize)viewport aspect:(float)aspect {
    HPerson *player = _game.player;
    HCar *parked = nil;
    if (player.activity == HActivityOnFoot && _game.lastCar)
        for (HCar *car in _game.cars) if ([car.identifier isEqual:_game.lastCar]) { parked = car; break; }

    NSDictionary *step = _game.missions.step;
    BOOL frontPage = [step[@"kind"] isEqual:@"load"] || ([step[@"kind"] isEqual:@"talk"] && step[@"options"]);
    HarborHUDFrame frame = {
        .viewport = viewport, .position = HarborPoint(player.position), .yaw = player.yaw,
        .cameraYaw = _game.cameraYaw, .elapsed = _game.elapsed, .driving = _game.currentCar != nil,
        .civicAlert=_game.civicAlert, .hasParked = parked != nil, .parked = parked ? HarborPoint(parked.position) : CGPointZero,
        .carClue = _game.carClue, .frontPage = frontPage, .photoMode = _game.photoMode, .shotReady = [_game shotReady:aspect]
    };
    for (NSValue *point in _game.targets) {
        if (frame.targetCount == 3) break;
        frame.targets[frame.targetCount++] = HarborPoint(HVec(point));
    }
    if(_guide){
        NSValue *pin=_overlay.waypoint;BOOL personal=pin!=nil,active=personal||frame.targetCount>0;
        simd_float2 destination=0;
        float level=NAN;
        if(personal){
            CGPoint p=UnboxPoint(pin);destination=(simd_float2){p.x,p.y};level=[_game.city surface:destination from:nil];
            // Water is not a road access point. A pin on a real bridge deck
            // is valid, however; query the same physical surface as vehicles.
            if(level<0){float upper=[_game.city surface:destination from:@1000];level=upper>=0?upper:NAN;}
        }
        else if(frame.targetCount){
            // Exactly the goals already shown by the mission log. Where it
            // offers several stops, choose the same nearest visible objective
            // rather than querying concealed actor IDs or a future step.
            NSValue *primary=_game.target;float best=INFINITY;
            for(int i=0;i<frame.targetCount;i++){
                simd_float2 p=(simd_float2){frame.targets[i].x,frame.targets[i].y};
                // Prefer the world's actual selected marker if it is in the
                // visible list. Its nearest-choice calculation includes level.
                if(primary&&simd_distance_squared(HVec(primary),p)<.0001f){destination=p;break;}
                float distance=simd_distance_squared(player.position,p);
                if(distance<best){best=distance;destination=p;}
            }
            level=[_game heightForVisibleTarget:destination];
        }
        [_guide updateFrom:(simd_float3){player.position.x,_game.playerBase,player.position.y} yaw:player.yaw driving:frame.driving
                        to:(simd_float3){destination.x,level,destination.y} active:active personal:personal];
        [_overlay setRoadRoute:_guide.route personal:personal requested:_guide.hasDestination district:_guide.district currentDistrict:[_navigation districtAt:player.position]];
    }
    NSString *prompt=_game.missionPrompt;
    // Brief recall must respect the same hidden-search targeting as gameplay:
    // only authored objective text is recalled; no raw target position is read.
    if(_overlay.mapOpen&&step){
        NSString *title=_game.missions.mission[@"title"];
        prompt=prompt?:step[@"objective"];
        if(![prompt hasPrefix:title])prompt=[NSString stringWithFormat:@"%@\n%@",title,prompt];
        NSString *progress=[NSString stringWithFormat:L10n(@"harbor.map.progress"),
                            (long)_game.missions.missionIndex+1,(long)_game.missions.definitions.count,
                            (long)_game.missions.stepIndex+1,(long)[_game.missions.mission[@"steps"] count]];
        prompt=[NSString stringWithFormat:@"%@\n%@",progress,prompt];
    }
    [_overlay updateFrame:frame message:_game.toast.length ? L10n(_game.toast) : nil prompt:prompt];
}

- (void)tick:(float)dt input:(HarborInput)input viewport:(CGSize)viewport {
    NSAssert(_renderer&&_overlay,@"Simulation-only sessions tick their world, not a display frame");
    const float step = 1.0f / 60;
    float aspect = viewport.height > 0 ? viewport.width / viewport.height : 16.0f / 9;
    if(_overlay.mapOpen||_mapPaused){
        // Both opening and closing consume the frame; a Waypoint/Resume press
        // must never board a car, jump, trigger a camera or spend mission time.
        _mapPaused=_overlay.mapOpen;_scene.paused=_mapPaused;
        [_sound setPaused:YES];
        _accumulator=0;_pending=(HarborInput){0};
        if([_overlay consumeCheckpointRestart])[self resetCheckpointForNextLaunch];
        [self updateHUD:viewport aspect:aspect];return;
    }
    [_sound setPaused:NO];
    _accumulator += fminf(0.1f, fmaxf(0, dt));
    _pending.lookDelta += input.lookDelta;
    _pending.interact |= input.interact;
    _pending.togglePhoto |= input.togglePhoto;
    _pending.shutter |= input.shutter;
    _pending.jump |= input.jump;
    if (_accumulator < step) return;
    _pending.move = input.move;
    _pending.look = input.look;
    _pending.gas = input.gas;
    _pending.brake = input.brake;
    BOOL capture = NO, evidence = NO;
    BOOL full = _game.missions.fullDelivery;
    float elapsed = 0;
    while (_accumulator >= step) {
        NSDictionary *before = _game.missions.step;
        if ([_game tick:HarborConsumeInput(&_pending) dt:step aspect:aspect].photoTaken) {
            capture = YES;
            evidence = before != _game.missions.step;
        }
        BOOL completed=NO;NSDictionary *checkpoint=[_game takeCompletedCheckpoint:&completed];
        if(completed&&_checkpoints&&!_checkpointReset&&!_checkpointBlocked){
            NSError *error=nil;
            if(!checkpoint||![_checkpoints write:checkpoint error:&error]){
                NSLog(@"Harbor District: previous checkpoint retained (%@)",error.localizedDescription?:@"unsafe boundary");
                [_game notice:@"harbor.notice.checkpoint_save_failed"];
            }
        }
        _accumulator -= step;
        elapsed += step;
    }
    [_renderer publishWorld:_game dt:elapsed viewport:viewport cameraPose:NULL];
    HCar *car=_game.currentCar;
    float pedal=car&&(fabsf(car.speed)<.5f||car.speed<0)?fmaxf(input.gas,input.brake):input.gas;
    if(_soundEnabled)[_sound updateWorld:_game listener:_camera.simdWorldPosition yaw:_game.cameraYaw
        night:_renderer.soundNight throttle:pedal footContacts:_renderer.playerFootContacts dt:elapsed];
    if (!full && _game.missions.fullDelivery) [_sound playWhistle];
    if (capture) {
        BOOL saved = [self savePhoto:evidence];
        if (!saved || !_game.toast.length)
            [_game notice:saved ? @"harbor.notice.photo_saved" : @"harbor.notice.photo_save_failed"];
        [_overlay shutter];
    }
    [self updateHUD:viewport aspect:aspect];
}

- (void)resetCheckpointForNextLaunch {
    if(!_checkpoints||_checkpointReset)return;
    NSError *error=nil;
    if(![_checkpoints clear:&error]){
        NSLog(@"Harbor District: couldn't remove current checkpoint: %@",error.localizedDescription);
        [_overlay checkpointResetFinished:NO];return;
    }
    // A restart is a deliberate next-launch action, not an unsafe teardown
    // of the current render/physics session. Do not recreate the erased
    // checkpoint while the player continues this run.
    _checkpointReset=YES;_game.checkpointingEnabled=NO;[_overlay checkpointResetFinished:YES];
}

- (BOOL)savePhoto:(BOOL)evidence {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    if (!device) return NO;
    SCNRenderer *renderer = [SCNRenderer rendererWithDevice:device options:nil];
    renderer.scene = _scene;
    renderer.pointOfView = _camera;
    id image = [renderer snapshotAtTime:_game.elapsed withSize:CGSizeMake(960, 540)
                       antialiasingMode:SCNAntialiasingModeMultisampling2X];
    if (evidence && image) _overlay.evidence = [SKTexture textureWithImage:image];
#if TARGET_OS_OSX
    NSBitmapImageRep *bitmap = [NSBitmapImageRep imageRepWithData:[image TIFFRepresentation]];
    NSData *png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
#else
    NSData *png = UIImagePNGRepresentation(image);
#endif
    if (!png) return NO;
    NSFileManager *files = NSFileManager.defaultManager;
    NSURL *cache = [files URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *folder = [cache URLByAppendingPathComponent:@"HarborDistrict" isDirectory:YES];
    NSError *error = nil;
    if (![files createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:&error] ||
        ![png writeToURL:[folder URLByAppendingPathComponent:@"LastPhoto.png"] options:NSDataWritingAtomic error:&error]) {
        NSLog(@"Harbor District: could not save photo: %@", error.localizedDescription);
        return NO;
    }
    return YES;
}
@end

