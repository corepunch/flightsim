#import "Harbor.h"
#import "../../../sources/render/ReviewModels.h"
#import "HCharacterVisual.h"
#import "HInterior.h"
#import "LocalPreviewStorage.h"
#import "World.h"
#import "Common.h"
#import <Metal/Metal.h>

@implementation HSession {
    HWorld *_game;
    HCharacterVisualLibrary *_characters;
    HRenderer *_renderer;
    id<HGameplayHUD> _overlay;
    SCNScene *_scene;
    SCNNode *_camera;
    HarborInput _pending;
    float _accumulator;
    BOOL _mapPaused;
    CGSize _lastHUDViewport;
    id<HNavigation> _navigation;
    HNavigationGuide *_guide;
    HCheckpointStore *_checkpoints;
    BOOL _checkpointBlocked,_checkpointReset;
    HAudio *_sound;
    BOOL _soundEnabled;
    NSArray<HInteriorPortal *> *_interiorPortals;HInteriorPortal *_visitedPortal;
    HInterior *_interior;
    WorldScene *_worldScene;
    BOOL _deferredGraph;
    __weak SCNNode *_hostParent;
    SCNNode *_exteriorRoot;
    __weak id<WorldRenderer> _exteriorStatic;
    NSString *_transitionNotice;

}

- (instancetype)initWithMapDirectory:(NSURL *)map scene:(SCNScene *)scene camera:(SCNNode *)camera
                              parent:(SCNNode *)parent worldScene:(WorldScene *)worldScene {
    return [self initWithMapDirectory:map questPack:nil checkpoints:NO checkpointDirectory:nil scene:scene camera:camera parent:parent worldScene:worldScene];
}
- (instancetype)initWithMapDirectory:(NSURL *)map questPack:(NSData *)pack checkpoints:(BOOL)enabled
                 checkpointDirectory:(NSURL *)checkpointDirectory scene:(SCNScene *)scene camera:(SCNNode *)camera
                              parent:(SCNNode *)parent worldScene:(WorldScene *)worldScene {
    return [self initWithMapDirectory:map questPack:pack checkpoints:enabled checkpointDirectory:checkpointDirectory
                                scene:scene camera:camera parent:parent worldScene:worldScene hudClass:HHUD.class];
}
- (instancetype)initWithMapDirectory:(NSURL *)map questPack:(NSData *)pack checkpoints:(BOOL)enabled
                 checkpointDirectory:(NSURL *)checkpointDirectory scene:(SCNScene *)scene camera:(SCNNode *)camera
                              parent:(SCNNode *)parent worldScene:(WorldScene *)worldScene hudClass:(Class)hudClass {
    if (!(self = [self initSimulationWithMapDirectory:map questPack:pack checkpoints:enabled
                                  checkpointDirectory:checkpointDirectory])) return nil;
    _scene = scene;
    _camera = camera;
    _worldScene=worldScene;_hostParent=parent;
    _deferredGraph=!scene && !camera && !parent;
    if (parent) {
        _exteriorRoot=[SCNNode node];_exteriorRoot.name=@"Harbor:exterior";
        [parent addChildNode:_exteriorRoot];
    }
    _renderer = [[HRenderer alloc] initWithWorld:_game scene:scene camera:camera parent:_exteriorRoot worldScene:worldScene characters:_characters];
    _exteriorStatic=worldScene.renderer;
    if (!_renderer || (_deferredGraph && !worldScene.rendersCompleteFrame)) return nil;
    NSURL *directory=map?:[HDataDirectory() URLByAppendingPathComponent:@"maps/smena" isDirectory:YES];
    NSData *layoutData=[NSData dataWithContentsOfURL:[directory URLByAppendingPathComponent:@"layout.json"]];
    NSDictionary *layout=layoutData?HDecodeLayout(layoutData,NULL):nil;
    _interiorPortals=layout?[HInteriorPortal portalsFromLayout:layout]:@[];
    if (!HReviewSkip(HReviewHUD)) {
        _overlay = [[hudClass alloc] initWithCity:_game.city low:HarborPoint(_game.city.low) high:HarborPoint(_game.city.high) credit:_game.credit];
        if (!_overlay) return nil;
    }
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
    // Validate the complete cast before opening any checkpoint.
    _characters=[[HCharacterVisualLibrary alloc]initWithError:&error];
    if (!_characters) { NSLog(@"Harbor District: %@",error.localizedDescription);return nil; }
    if (enabled&&!checkpointDirectory) {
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
        if(identity)_checkpoints=[[HCheckpointStore alloc]initWithIdentity:identity directory:checkpointDirectory strictDirectory:YES];
        if(!_checkpoints) { NSLog(@"Harbor District: refused invalid local preview checkpoint location");return nil; }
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

- (void)dealloc {
    if (_worldScene.renderer==_interior.renderer || _worldScene.renderer==_exteriorStatic) _worldScene.renderer=nil;
    [_interior.actors removeFromParentNode];[_exteriorRoot removeFromParentNode];
    if (_deferredGraph && _interior) [self releaseInteriorGraph];
}
- (BOOL)insideLocalInterior {return _interior!=nil;}

// Publish the actor/camera first, then resolve the active BSP visibility
// from that exact native camera (including collision-adjusted third person).
- (void)publishInteriorCameraInViewport:(CGSize)viewport dt:(float)dt {
    [_interior publishToCamera:_camera dt:dt];
    [_characters commitSkinning];
    [_worldScene updateForCamera:_camera viewport:viewport time:_game.elapsed];
}
- (HInteriorPortal *)nearbyPublicDoor {
    for(HInteriorPortal *p in _interiorPortals)if([p allowsEntry:_game])return p;
    return nil;
}
- (void)prepareInteriorGraph {
    if (!_deferredGraph) return;
    [_worldScene prepareSceneGraph];
    _scene=_worldScene.scene;
    _camera=_worldScene.camera;
    _hostParent=_worldScene.parent;
    if (_scene) return;
    // Standalone sessions own their temporary interior graph.
    _scene=[SCNScene scene];
    _camera=[SCNNode node];
    _camera.camera=[SCNCamera camera];
    SCNNode *parent=[SCNNode node];
    [_scene.rootNode addChildNode:parent];
    [_scene.rootNode addChildNode:_camera];
    _hostParent=parent;
    [_worldScene setSceneGraph:_scene camera:_camera parent:parent];
}
- (void)releaseInteriorGraph {
    [_worldScene releaseSceneGraph];
    [_worldScene setSceneGraph:nil camera:nil parent:nil];
    _hostParent=nil;
    _camera=nil;
    _scene=nil;
}
- (BOOL)enterPublicDoor:(HInteriorPortal *)portal viewport:(CGSize)viewport {
    if (!portal || (!_deferredGraph && !_hostParent)) return NO;
    NSError *error=nil;
    HInterior *next=[[HInterior alloc]initWithPortal:portal player:_game.player characters:_characters
                                              device:_worldScene.device ?: MTLCreateSystemDefaultDevice() error:&error];
    if (!next) {NSLog(@"Harbor: local interior load failed: %@",error.localizedDescription);_transitionNotice=L10n(@"harbor.interior.unavailable");return NO;}
    [self prepareInteriorGraph];
    // Commit only after the small BSP, all materials and its starting hull
    // have been validated. Release the real city renderer and its whole
    // dynamic subtree; never park a hidden full city behind an interior.
    _worldScene.renderer=nil;_exteriorStatic=nil;
    [_exteriorRoot removeFromParentNode];_exteriorRoot=nil;_renderer=nil;
    _scene.background.contents=nil;_scene.fogStartDistance=10000;_scene.fogEndDistance=10001;
    _visitedPortal=portal;_interior=next;_worldScene.renderer=next.renderer;[_hostParent addChildNode:next.actors];
    [self publishInteriorCameraInViewport:viewport dt:0];
    [_sound setPaused:YES];_accumulator=0;_pending=(HarborInput){0};_transitionNotice=nil;
    return YES;
}
- (BOOL)leavePublicInterior {
    // The exact outdoor state and safe doorway pose never advanced while
    // inside. Reject failure without moving the player, clock or missions.
    if (!_interior || ![_visitedPortal allowsEntry:_game] || !_hostParent) return NO;
    SCNNode *root=nil;
    if (!_deferredGraph) {
        root=[SCNNode node];root.name=@"Harbor:exterior";
    }
    WorldScene *staging=[[WorldScene alloc]initWithParent:root device:_worldScene.device];
    staging.supportsWorldPass=_worldScene.supportsWorldPass;
    staging.commandQueue=_worldScene.commandQueue;
    SCNCamera *oldLens=_camera.camera;simd_float4x4 oldPose=_camera.simdTransform;
    id oldBackground=_scene.background.contents,oldFog=_scene.fogColor;
    CGFloat fogStart=_scene.fogStartDistance,fogEnd=_scene.fogEndDistance,fogDensity=_scene.fogDensityExponent;
    HRenderer *next=[[HRenderer alloc]initWithWorld:_game scene:_deferredGraph ? nil : _scene
        camera:_deferredGraph ? nil : _camera parent:root worldScene:staging characters:_characters];
    if (!next || (_deferredGraph && !staging.rendersCompleteFrame) || ![_worldScene takeRendererFrom:staging]) {
        staging.renderer=nil;_camera.camera=oldLens;_camera.simdTransform=oldPose;
        _scene.background.contents=oldBackground;_scene.fogColor=oldFog;
        _scene.fogStartDistance=fogStart;_scene.fogEndDistance=fogEnd;_scene.fogDensityExponent=fogDensity;
        _transitionNotice=L10n(@"harbor.interior.unavailable");return NO;
    }
    [_interior.actors removeFromParentNode];_interior=nil;_visitedPortal=nil;
    _exteriorRoot=root;_renderer=next;
    if (root) [_hostParent addChildNode:root];
    if (_deferredGraph) [self releaseInteriorGraph];
    _exteriorStatic=_worldScene.renderer;
    [_sound setPaused:!_soundEnabled];_accumulator=0;_pending=(HarborInput){0};_transitionNotice=nil;
    return YES;
}

- (HWorld *)world { return _game; }
- (HCharacterVisualLibrary *)characterLibrary { return _characters; }
- (SKScene *)hud { return [_overlay isKindOfClass:SKScene.class] ? (SKScene *)_overlay : nil; }
- (id<HGameplayHUD>)hudController { return _overlay; }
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
    _lastHUDViewport=viewport;
    if (HReviewSkip(HReviewHUD)) return;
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
    if (_interior) {
        // The city chart reports its actual outside doorstep, not fictitious
        // indoor streets. Freeze the mission clock and clear city directions.
        [_overlay setRoadRoute:nil personal:NO requested:NO district:nil currentDistrict:_visitedPortal.name];
        NSString *prompt=_interior.nearExit?L10n(@"harbor.interior.leave"):[NSString stringWithFormat:L10n(@"harbor.interior.visit"),_visitedPortal.name];
        [_overlay updateFrame:frame message:_transitionNotice prompt:prompt];
        return;
    }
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
    HInteriorPortal *door=_overlay.mapOpen?nil:[self nearbyPublicDoor];
    if (door) prompt=[NSString stringWithFormat:L10n(@"harbor.interior.enter"),door.name];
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
    [_overlay updateFrame:frame message:_transitionNotice?:(_game.toast.length ? L10n(_game.toast) : nil) prompt:prompt];
}

static const CGSize PhotoSize = {960, 540};

- (void)tick:(float)dt input:(HarborInput)input viewport:(CGSize)viewport {
    NSAssert((_renderer||_interior)&&(_overlay||HReviewSkip(HReviewHUD)),@"Simulation-only sessions tick their world, not a display frame");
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
    [_sound setPaused:_interior!=nil];
    _accumulator += fminf(0.1f, fmaxf(0, dt));
    _pending.lookDelta += input.lookDelta;
    _pending.interact |= input.interact;
    _pending.togglePhoto |= input.togglePhoto;
    _pending.shutter |= input.shutter;
    _pending.jump |= input.jump;
    if (_accumulator < step) {
        // A window can resize between fixed simulation ticks. Refresh only
        // the presentation at the new size; leave time, physics and input queued.
        if (!CGSizeEqualToSize(_lastHUDViewport,viewport)) [self updateHUD:viewport aspect:aspect];
        return;
    }
    _pending.move = input.move;
    _pending.look = input.look;
    _pending.gas = input.gas;
    _pending.brake = input.brake;
    BOOL capture = NO, evidence = NO;
    BOOL full = _game.missions.fullDelivery;
    float elapsed = 0;
    while (_accumulator >= step) {
        HarborInput fixed=HarborConsumeInput(&_pending);
        if (_interior) {
            if ([_interior tick:fixed dt:step]) {
                [self leavePublicInterior];[self updateHUD:viewport aspect:aspect];return;
            }
            // No simulation/checkpoint/traffic update is run in this branch.
            _accumulator-=step;elapsed+=step;continue;
        }
        HInteriorPortal *door=fixed.interact?[self nearbyPublicDoor]:nil;
        if (door) {
            [self enterPublicDoor:door viewport:viewport];_accumulator=0;_pending=(HarborInput){0};
            [self updateHUD:viewport aspect:aspect];return;
        }
        NSDictionary *before = _game.missions.step;
        if ([_game tick:fixed dt:step aspect:aspect].photoTaken) {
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
    if (_interior) {
        [self publishInteriorCameraInViewport:viewport dt:elapsed];_transitionNotice=nil;
        [self updateHUD:viewport aspect:aspect];return;
    }
    // The saved photo and the screen share a vertical field of view.
    CGSize sceneViewport = viewport;
    if (capture) sceneViewport.width = fmax(viewport.width, viewport.height * PhotoSize.width / PhotoSize.height);
    [_renderer publishWorld:_game dt:elapsed viewport:sceneViewport cameraPose:NULL];
    HCar *car=_game.currentCar;
    float pedal=car&&(fabsf(car.speed)<.5f||car.speed<0)?fmaxf(input.gas,input.brake):input.gas;
    if (_soundEnabled) {
        simd_float3 listener=_worldScene.rendersCompleteFrame ? _renderer.streetCamera.columns[3].xyz : _camera.simdWorldPosition;
        [_sound updateWorld:_game listener:listener yaw:_game.cameraYaw
            night:_renderer.soundNight throttle:pedal footContacts:_renderer.playerFootContacts dt:elapsed];
    }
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
    id<MTLDevice> device = _worldScene.device ?: MTLCreateSystemDefaultDevice();
    if (!device) return NO;
    id image=nil;
    [_characters waitForSkinning];
    if (_worldScene.rendersCompleteFrame) {
        CGImageRef cg=[_worldScene newWorldImageAtTime:_game.elapsed size:PhotoSize];
        if (!cg) return NO;
#if TARGET_OS_OSX
        image=[[NSImage alloc] initWithCGImage:cg size:PhotoSize];
#else
        image=[UIImage imageWithCGImage:cg scale:1 orientation:UIImageOrientationUp];
#endif
        CGImageRelease(cg);
    } else {
        SCNRenderer *renderer = [SCNRenderer rendererWithDevice:device options:nil];
        renderer.scene = _scene;
        renderer.pointOfView = _camera;
        image = [renderer snapshotAtTime:_game.elapsed withSize:PhotoSize
                       antialiasingMode:SCNAntialiasingModeMultisampling2X];
    }
    if (evidence && image) [_overlay setEvidenceImage:image];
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

