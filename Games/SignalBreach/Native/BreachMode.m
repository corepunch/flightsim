#import "App.h"
#import "Render.h"
#import "Common.h"
#import "Audio.h"
#import "BreachHUD.h"
#import "BreachDepot.h"
#import "BreachActors.h"
#import "BreachCollision.h"
#import "BreachEffects.h"
#import "BreachArachnid.h"
#import "BreachFlyingInsect.h"
#import "BreachRollingMonster.h"
#import "BreachPickupArt.h"

// One oblique camera basis drives both framing and screen-relative movement.
static const simd_float3 CameraOffset = { 5.4f, 11.9f, 10.15f };
static const simd_float3 CameraLead = { -0.65f, .52f, -2.05f };

@interface BreachMode : NSObject <LocalGameMode>
@property(nonatomic, readonly) SKScene<ScreenInput> *overlay;
- (BOOL)projectTarget:(const BreachEnemy *)enemy to:(CGPoint *)point;
@end

static simd_float3 TargetCentre(const BreachEnemy *enemy) {
    return (simd_float3){enemy->x, BreachEnemyTypes[enemy->type].height * .6f, enemy->z};
}

static bool TargetVisible(void *context, const BreachEnemy *enemy) {
    CGPoint point;
    return [(__bridge BreachMode *)context projectTarget:enemy to:&point];
}

@implementation BreachMode {
    SceneKitRefresh *_refresh;
    BreachHUD *_hud;
    BreachDepot *_depot;
    BreachCollision *_collision;
    BreachGame _game;
    BreachActorArt *_soldierArt;
    BreachInsectArt *_dragonflyArt, *_repairArt, *_beetleArt;
    BreachSpiderArt *_spiderArt;
    BreachRollingArt *_rollerArt;
    BreachActor *_player;
    NSMutableDictionary<NSNumber *, id<BreachActorView>> *_actors;
    NSMutableDictionary<NSNumber *, SCNNode *> *_bolts, *_pickups;
    BreachPickupArt *_pickupArt;
    BreachEffects *_shotEffects;
    simd_float3 _focus, _routeLead, _routePrevious;
    simd_quatf _lightingCameraOrientation;
    float _flash, _clock;
}
@synthesize overlay = _hud;

- (instancetype)initWithRefresh:(SceneKitRefresh *)refresh size:(CGSize)size {
    if ((self = [super init])) {
        _hud = [[BreachHUD alloc] initWithSize:size];
        BreachCollision *collision=nil;
        BreachDepot *depot=nil;
        BOOL study=NO;
#if BREACH_STUDY_ENABLED
        study=BreachDepotStudyRequested();
        if (study) {
            NSDictionary *plan=BreachDepotStudyPlan();
            if (plan) collision=[[BreachCollision alloc] initWithStudySolids:plan[@"solids"] deck:plan[@"deck"] navigation:plan[@"navBoxes"] route:plan[@"route"]];
            if (collision) depot=[[BreachDepot alloc] initWithStudyPlan:plan];
            if (depot) {
                _hud.levelLocation=plan[@"location"];
                _hud.levelBriefing=plan[@"briefing"];
                _hud.levelSectors=plan[@"sectorNames"];
            } else NSLog(@"SignalBreach: Cold Return study incomplete; stage the level and the matching Andromeda materials.");
        }
#endif
        if (!study) {
            NSError *error=nil;
            NSString *identifier=FSGameProviderIdentifier(@"world");
            id<WorldLoaderV1> loader=[EngineRegistry.shared providerWithIdentifier:identifier interface:@protocol(WorldLoaderV1)
                                                                            version:PluginInterfaceV1 error:&error];
            id<WorldAssetV1> world=loader ? [loader loadWorldAtURL:BreachDepotMapURL() unitsPerMeter:32 error:&error] : nil;
            if (!world) NSLog(@"SignalBreach: could not open depot: %@",error.localizedDescription ?: @"unavailable world");
            collision=[[BreachCollision alloc] initWithCollision:world.collision];
            depot=collision ? [[BreachDepot alloc] initWithWorld:world] : nil;
        }
        if (!depot) {
            _hud.page = BreachUnavailable;
            [_hud updateGame:&_game];
            return self;
        }
        _collision = collision;
        _depot = depot;
        _refresh = refresh;
        _actors = [NSMutableDictionary dictionary];
        _bolts = [NSMutableDictionary dictionary];
        _pickups = [NSMutableDictionary dictionary];
        refresh.scene.background.contents = [SKColor colorWithRed:.020 green:.044 blue:.050 alpha:1];
        refresh.scene.fogColor = [SKColor colorWithRed:.030 green:.066 blue:.076 alpha:1];
        refresh.scene.fogStartDistance = 28; refresh.scene.fogEndDistance = 58; refresh.scene.fogDensityExponent = 1.15;
        refresh.worldScene.renderer=_depot;
        _soldierArt = [[BreachActorArt alloc] initWithName:@"soldier"];
        _dragonflyArt = [[BreachInsectArt alloc] initWithURL:FSURL(@"Models", @"Skitter", @"usdz") kind:BreachScout];
        _repairArt = [[BreachInsectArt alloc] initWithURL:FSURL(@"Models", @"SkitterRepair", @"usdz") kind:BreachScout];
        _beetleArt = [[BreachInsectArt alloc] initWithURL:FSURL(@"Models", @"Sentry", @"usdz") kind:BreachSentry];
        _spiderArt = [[BreachSpiderArt alloc] initWithURL:FSURL(@"Models", @"Titan", @"usdz")];
        _rollerArt = [[BreachRollingArt alloc] initWithURL:FSURL(@"Models", @"Roller", @"usdz")];
        _pickupArt = [BreachPickupArt new];
        _shotEffects = [[BreachEffects alloc] initWithParent:refresh.localWorld effects:refresh.localEffects collision:collision];
        _shotEffects.worldLighting=_depot.usesStudyLighting;
        [self reset];
        [_hud updateGame:&_game];
        [self updateCamera:1.f];
        NSLog(@"SignalBreach: native FlightSim local mode ready (rigged player=%d)", _player.rigged);
    }
    return self;
}
- (BOOL)requiresPlayControls { return _hud.page == BreachAction; }
#if TARGET_OS_IOS
- (InputTouchLayout)touchLayout { return InputTouchLayoutSingleStick; }
#endif

- (void)reset {
    BreachInitWithWorld(&_game,BreachDefaultSeed,_collision.world);
    for (id<BreachActorView> actor in _actors.allValues) [actor.node removeFromParentNode];
    for (SCNNode *node in _bolts.allValues) [node removeFromParentNode];
    for (SCNNode *node in _pickups.allValues) [node removeFromParentNode];
    [_actors removeAllObjects]; [_bolts removeAllObjects]; [_pickups removeAllObjects];
    [_shotEffects reset];
    [_player.node removeFromParentNode];
    _player = [[BreachActor alloc] initWithArt:_soldierArt height:2.05 color:0x9fffe9 soldier:YES
                               lightDirection:_depot.keyLightDirection];
    [_refresh.localWorld addChildNode:_player.node];
    [_player poseX:_game.player.x z:_game.player.z angle:_game.player.angle moving:NO attack:NO dt:1];
    _routePrevious=(simd_float3){_game.player.x,0,_game.player.z};
    _routeLead=CameraLead;
    _focus=_routePrevious+CameraLead;
    [_depot updateSector:0];
    _flash=0;
}

- (void)applicationResignedActive { if (_hud.page==BreachAction) _hud.page=BreachPause; }

- (void)updateCamera:(float)dt {
    const simd_float3 position={_game.player.x,0,_game.player.z};
    if (_game.world.route) {
        const simd_float3 motion=position-_routePrevious;
        _routePrevious=position;
        // Lead the actual traversal without rotating the stick mapping or
        // following aim yaw when a pursuing enemy is on another leg.
        if (simd_length_squared(motion)>fmaxf(.000004f,dt*dt))
            _routeLead+=((simd_normalize(motion)*2.1f+(simd_float3){0,.52f,0})-_routeLead)*(1-expf(-dt*3.6f));
    }
    simd_float3 target=position+_routeLead;
    _focus += (target-_focus)*(1-expf(-dt*5.5f));
    simd_float3 backward=simd_normalize(CameraOffset);
    simd_float3 right=simd_normalize(simd_cross(simd_make_float3(0,1,0),backward));
    simd_float3 up=simd_cross(backward,right);
    RefCamera cam = {.origin=_focus+CameraOffset,.orientation=simd_quaternion(simd_matrix(right,up,backward)),
                     .focus=_focus,.fov=37,.zNear=.18};
    _lightingCameraOrientation=cam.orientation;
    [_refresh setCamera:cam];
}
- (BreachInput)input:(ControlState)controls actions:(InputAction)actions {
    BreachInput input=BreachInputMake();
    const float inv = 1/hypotf(CameraOffset.x, CameraOffset.z);
    const float c = CameraOffset.z*inv, s = CameraOffset.x*inv;
    input.dx=controls.leftX*c-controls.leftY*s;
    input.dz=-controls.leftX*s-controls.leftY*c;
    input.aim = BreachAimAutomatic;
    input.fire = controls.fire || (actions & InputActionSpace);
#if TARGET_OS_OSX
    input.fire |= controls.rightTrigger > .1f;
#endif
    input.reload = (actions & InputActionSecondary) || (controls.buttonEdges & InputButtonEdgeB);
    input.nextTarget = (actions & InputActionTarget) || (controls.buttonEdges & InputButtonEdgeY);
    if ((actions & InputActionCycleWeapon) || (controls.buttonEdges & InputButtonEdgeRightShoulder))
        input.switchTo = (_game.player.weapon + 1) % BreachWeaponCount;
    input.targetVisible = TargetVisible;
    input.targetContext = (__bridge void *)self;
    return input;
}

- (BOOL)projectTarget:(const BreachEnemy *)enemy to:(CGPoint *)point {
    return [_refresh projectPoint:TargetCentre(enemy) to:point] &&
           CGRectContainsPoint(RectWithSize(_hud.size), *point);
}

- (BreachAimReadout)aimReadout {
    const BreachEnemy *target = BreachAimTarget(&_game);
    CGPoint centre;
    if (!target || ![self projectTarget:target to:&centre]) return (BreachAimReadout){0};
    const simd_float3 right = simd_normalize(simd_cross((simd_float3){0,1,0}, CameraOffset));
    const float extent = BreachEnemyTypes[target->type].radius * 1.4f;
    CGPoint edge = centre;
    [_refresh projectPoint:TargetCentre(target) + right * extent to:&edge];
    return (BreachAimReadout){target->id, centre, clampf(PointDistance(centre, edge), 16, 43)};
}
- (void)playEvents {
    for (int i=0;i<_game.eventCount;++i) {
        const BreachEvent *e=&_game.events[i];
        simd_float3 p=simd_make_float3(e->x,1,e->z);
        switch (e->type) {
            case BreachEventShot: {
                [_player setWeapon:e->weapon];
                SCNNode *muzzle = _player.muzzle;
                [_shotEffects fire:e fromMuzzle:muzzle ? muzzle.simdWorldPosition : p + (simd_float3){0,.15f,0}];
                _flash=.16f;
                [[GameAudio shared] play:e->weapon==BreachPulse?@"laser":@"secondary"];
                break;
            }
            case BreachEventHit:
                [_shotEffects impactAt:p weapon:e->weapon];
                break;
            case BreachEventKill:
                [_shotEffects burstAt:p enemy:e->enemyType];
                [[GameAudio shared] play:@"explosion"];
                break;
            case BreachEventEnemyShot: {
                const simd_float3 velocity = {e->vx, 0, e->vz};
                [_shotEffects enemyFlashAt:p direction:velocity / fmaxf(.1f, simd_length(velocity))];
                break;
            }
            case BreachEventBoltImpact:
                [_shotEffects enemyImpactAt:p];
                break;
            case BreachEventPickup:
                [[GameAudio shared] play:@"ui-confirm"];break;
            case BreachEventWave:
                [[GameAudio shared] play:@"ui-alert"];break;
            case BreachEventClear:
                [[GameAudio shared] play:@"ui-confirm"];break;
            case BreachEventPlayerHit:
                [[GameAudio shared] play:@"impact"];break;
            default: break;
        }
    }
}
- (void)drawActors:(float)dt {
    const BreachPlayer *player=&_game.player;
    [_player setWeapon:player->weapon];
    [_player poseX:player->x z:player->z angle:player->angle moving:player->moving attack:_flash>0 dt:dt];
    NSMutableSet<NSNumber *> *seen=[NSMutableSet set];
    for (int i=0;i<_game.enemyCount;++i) {
        const BreachEnemy *e=&_game.enemies[i]; NSNumber *key=@(e->id);[seen addObject:key];
        id<BreachActorView> actor=_actors[key];
        if (!actor) {
            const BreachEnemySpec *spec=&BreachEnemyTypes[e->type];
            const simd_float3 light = _depot.keyLightDirection;
            BreachInsectArt *skitterArt = e->repairCarrier ? _repairArt : _dragonflyArt;
            if (e->type == BreachTitanKind && _spiderArt)
                actor = [[BreachTitan alloc] initWithArt:_spiderArt radius:spec->radius lightDirection:light];
            else if (e->type == BreachScout && skitterArt)
                actor = [[BreachDragonfly alloc] initWithArt:skitterArt radius:spec->radius lightDirection:light];
            else if (e->type == BreachSentry && _beetleArt)
                actor = [[BreachBeetle alloc] initWithArt:_beetleArt radius:spec->radius lightDirection:light];
            else if (e->type == BreachRollerKind && _rollerArt)
                actor = [[BreachRoller alloc] initWithArt:_rollerArt radius:spec->radius lightDirection:light];
            else
                actor = [[BreachActor alloc] initWithArt:nil height:spec->height color:e->repairCarrier ? 0xffe6be : spec->color soldier:NO
                                         lightDirection:light];
            _actors[key]=actor;[_refresh.localWorld addChildNode:actor.node];
        }
        [actor poseX:e->x z:e->z angle:e->angle moving:e->moving attack:e->windup>0 dt:dt];
    }
    for (NSNumber *key in _actors.allKeys) if (![seen containsObject:key]) {
        [_actors[key].node removeFromParentNode]; [_actors removeObjectForKey:key];
    }
    [seen removeAllObjects];
    const simd_float3 camera = _focus + CameraOffset;
    for (int i=0;i<_game.projectileCount;++i) {
        const BreachProjectile *p=&_game.projectiles[i]; NSNumber *key=@(p->id); [seen addObject:key];
        SCNNode *node=_bolts[key];
        if (!node) {
            node = [_shotEffects makeEnemyPulse];
            _bolts[key] = node;
            [_refresh.localWorld addChildNode:node];
        }
        [_shotEffects poseEnemyPulse:node position:(simd_float3){p->x,.95f,p->z}
                           velocity:(simd_float3){p->vx,0,p->vz} camera:camera];
    }
    for (NSNumber *key in _bolts.allKeys) if (![seen containsObject:key]) {
        [_bolts[key] removeFromParentNode]; [_bolts removeObjectForKey:key];
    }
    [seen removeAllObjects];
    for (int i=0;i<_game.pickupCount;++i) {
        const BreachPickup *p=&_game.pickups[i]; NSNumber *key=@(p->id); [seen addObject:key];
        SCNNode *node=_pickups[key];
        if (!node) {
            node = [_pickupArt nodeForKind:p->type];
            _pickups[key] = node;
            [_refresh.localWorld addChildNode:node];
        }
        [_pickupArt pose:node pickup:p time:_clock];
    }
    for (NSNumber *key in _pickups.allKeys) if (![seen containsObject:key]) {
        [_pickups[key] removeFromParentNode]; [_pickups removeObjectForKey:key];
    }
}
- (void)step:(float)dt controls:(ControlState)controls actions:(InputAction)actions {
    if (_hud.page == BreachUnavailable) {
        [_hud updateGame:&_game];
        return;
    }
    BOOL wasPlaying=_hud.page==BreachAction;
    if (BreachPageIsPaused(_hud.page) && BreachPurchase(&_game, _hud.purchaseRequested))
        [[GameAudio shared] play:@"ui-confirm"];
    if (_hud.page == BreachUpgrades) {
        if (actions & InputActionBack) _hud.page = BreachPause;
    } else if (_hud.page==BreachAction && (actions & InputActionBack)) _hud.page=BreachPause;
    else if (!wasPlaying && (_hud.deployRequested ||
                            (actions & InputActionConfirm) || (_hud.page==BreachPause && (actions & InputActionBack)))) {
        if (_hud.page!=BreachPause) [self reset];
        _hud.page=BreachAction;
        [[GameAudio shared] play:@"ui-confirm"];
    }
    [_hud clearRequest];
    BOOL action=_hud.page==BreachAction;
    const BOOL paused = BreachPageIsPaused(_hud.page);
    _refresh.localWorld.paused=paused;
    if(action&&wasPlaying) {
        _clock+=dt;
        _flash=fmaxf(0,_flash-dt);
        BreachUpdate(&_game,[self input:controls actions:actions],dt);
        [self updateCamera:dt];
        [_depot updateSector:_game.sector];
        [self drawActors:dt];
        [self playEvents];
        if(_game.phase!=BreachPlaying)
            _hud.page=_game.phase==BreachWon?BreachVictory:BreachDefeat;
    } else [self updateCamera:dt];
    if (!paused) [_shotEffects advance:dt camera:_focus + CameraOffset];
    if (_shotEffects.worldLighting) {
        BreachEffectLight lights[BreachEffectLightLimit];
        NSUInteger count=[_shotEffects readLightsForGame:&_game near:_focus out:lights];
        [_depot updateEffectLights:lights count:count camera:_focus+CameraOffset
                       orientation:_lightingCameraOrientation];
    }
    [_hud updateGame:&_game];
    [_hud showAim:_hud.page == BreachAction ? [self aimReadout] : (BreachAimReadout){0} dt:dt];
}
@end
