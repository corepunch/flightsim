#import "App.h"
#import "Render.h"
#import "Common.h"
#import "Audio.h"
#import "BreachHUD.h"
#import "BreachDepot.h"
#import "BreachActors.h"
#import "BreachCollision.h"
#import "BreachArachnid.h"
#import "BreachFlyingInsect.h"
#import "BreachRollingMonster.h"

// One oblique camera basis drives both framing and screen-relative sticks.
static const simd_float3 CameraOffset = { 5.4f, 11.9f, 10.15f };
static const simd_float3 CameraLead = { -0.65f, .52f, -2.05f };
enum { BreachTraceSlots = 56 };
typedef struct { SCNNode *__strong node; float remaining, duration; } BreachTrace;

static SCNMaterial *Illuminated(SKColor *c) {
    SCNMaterial *m = [SCNMaterial material];
    m.diffuse.contents = c;
    m.lightingModelName = SCNLightingModelConstant;
    return m;
}
static SKColor *BreachColor(uint32_t color) {
    return [SKColor colorWithRed:(color >> 16 & 255) / 255.0 green:(color >> 8 & 255) / 255.0 blue:(color & 255) / 255.0 alpha:1];
}
static SCNNode *Sphere(NSArray<SCNMaterial *> *m, int index, float radius) {
    SCNSphere *s = [SCNSphere sphereWithRadius:radius];
    s.segmentCount = 8; s.materials = @[m[index]];
    return [SCNNode nodeWithGeometry:s];
}

@interface BreachMode : NSObject <LocalGameMode>
@property(nonatomic, readonly) SKScene<ScreenInput> *overlay;
@end

@implementation BreachMode {
    SceneKitRefresh *_refresh;
    BreachHUD *_hud;
    BreachDepot *_depot;
    BreachCollision *_collision;
    BreachGame _game;
    BreachActorArt *_soldierArt;
    BreachInsectArt *_dragonflyArt, *_beetleArt;
    BreachSpiderArt *_spiderArt;
    BreachRollingArt *_rollerArt;
    BreachActor *_player;
    NSMutableDictionary<NSNumber *, id<BreachActorView>> *_actors;
    NSMutableDictionary<NSNumber *, SCNNode *> *_bolts, *_pickups;
    SCNGeometry *_projectileGeometry, *_pickupGeometry[2];
    SCNMaterial *_traceMaterial[BreachWeaponCount], *_sparkMaterial[BreachEnemyTypeCount], *_puffMaterial;
    BreachTrace _trace[BreachTraceSlots];
    int _nextTrace;
    simd_float3 _focus;
    float _flash, _clock, _impactBudget;
    BOOL _autodeploy;
    Cvar *_testDrive;

    BOOL _testReportedResult;
}
@synthesize overlay = _hud;

- (instancetype)initWithRefresh:(SceneKitRefresh *)refresh size:(CGSize)size {
    if ((self = [super init])) {
        _hud = [[BreachHUD alloc] initWithSize:size];
        NSURL *url = BreachDepotBSPURL();
        NSError *error = nil;
        NSData *file = url ? [NSData dataWithContentsOfURL:url options:0 error:&error] : nil;
        BreachCollision *collision = file ? [[BreachCollision alloc] initWithBSPFile:file] : nil;
        BreachDepot *depot = collision ? [[BreachDepot alloc] initWithBSPFile:file] : nil;
        if (!depot) {
            if (!file) NSLog(@"SignalBreach: could not read depot BSP: %@", error.localizedDescription ?: @"file missing");
            else if (!collision) NSLog(@"SignalBreach: invalid or unsupported depot collision BSP");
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
        _testDrive = [Cvar get:@"cl_breachTestDrive" defaultValue:@"0" flags:0
                            help:@"Deploy and exercise route movement, weapons and effects without an input device"];
        _autodeploy = [Cvar get:@"cl_breachDeploy" defaultValue:@"0" flags:0 help:@"Deploy on launch (automation)"].boolValue || _testDrive.boolValue;
        refresh.scene.background.contents = [SKColor colorWithRed:.026 green:.045 blue:.074 alpha:1];
        refresh.scene.fogColor = [SKColor colorWithRed:.028 green:.058 blue:.095 alpha:1];
        refresh.scene.fogStartDistance = 28; refresh.scene.fogEndDistance = 58; refresh.scene.fogDensityExponent = 1.15;
        refresh.worldScene.renderer=_depot;
        _soldierArt = [[BreachActorArt alloc] initWithName:@"soldier"];
        _dragonflyArt = [[BreachInsectArt alloc] initWithURL:FSURL(@"Models", @"Skitter", @"usdz") kind:BreachScout];
        _beetleArt = [[BreachInsectArt alloc] initWithURL:FSURL(@"Models", @"Sentry", @"usdz") kind:BreachSentry];
        _spiderArt = [[BreachSpiderArt alloc] initWithURL:FSURL(@"Models", @"Titan", @"usdz")];
        _rollerArt = [[BreachRollingArt alloc] initWithURL:FSURL(@"Models", @"Roller", @"usdz")];
        _projectileGeometry = Sphere(@[Illuminated(BreachColor(0xff8750))], 0, .15).geometry;
        for (int i=0;i<2;++i) {
            SCNBox *g = [SCNBox boxWithWidth:.34 height:.34 length:.34 chamferRadius:.063];
            g.materials = @[Illuminated(BreachColor(i == BreachRepair ? 0x54fbd3 : 0xfabd6b))];
            _pickupGeometry[i] = g;
        }
        for (int i=0;i<BreachWeaponCount;++i) _traceMaterial[i] = Illuminated(BreachColor(BreachWeapons[i].color));
        for (int i=0;i<BreachTraceSlots;++i) {
            SCNBox *geometry = [SCNBox boxWithWidth:.05 height:.05 length:1 chamferRadius:0];
            SCNNode *n = [SCNNode nodeWithGeometry:geometry]; n.hidden = YES; n.castsShadow = NO;
            [refresh.localWorld addChildNode:n]; _trace[i].node=n;
        }
        _sparkMaterial[0]=[Effects additiveTextureMaterial:@"star_06" tint:simd_make_float3(.65f,.92f,.9f)];
        _sparkMaterial[1]=[Effects additiveTextureMaterial:@"star_06" tint:simd_make_float3(.9f,.56f,.29f)];
        _sparkMaterial[2]=[Effects additiveTextureMaterial:@"star_06" tint:simd_make_float3(1,.38f,.19f)];
        _sparkMaterial[BreachRollerKind]=[Effects additiveTextureMaterial:@"star_06" tint:simd_make_float3(.76f,.58f,1)];
        _puffMaterial=[SCNMaterial material];
        _puffMaterial.diffuse.contents=[Exhaust particleTexture:@"smoke_01"];
        _puffMaterial.lightingModelName=SCNLightingModelConstant;
        _puffMaterial.writesToDepthBuffer=NO;
        [self reset];
        [_hud updateGame:&_game];
        [self updateCamera:1.f];
        NSLog(@"SignalBreach: native FlightSim local mode ready (rigged player=%d)", _player.rigged);
    }
    return self;
}
- (BOOL)requiresPlayControls { return _hud.page == BreachAction; }

- (void)reset {
    BreachInitWithWorld(&_game,BreachDefaultSeed,_collision.world);
    for (id<BreachActorView> actor in _actors.allValues) [actor.node removeFromParentNode];
    for (SCNNode *node in _bolts.allValues) [node removeFromParentNode];
    for (SCNNode *node in _pickups.allValues) [node removeFromParentNode];
    [_actors removeAllObjects]; [_bolts removeAllObjects]; [_pickups removeAllObjects];
    for(int i=0;i<BreachTraceSlots;++i){_trace[i].remaining=0;_trace[i].node.hidden=YES;}
    [_player.node removeFromParentNode];
    _player = [[BreachActor alloc] initWithArt:_soldierArt height:2.05 color:0x9fffe9 soldier:YES
                               lightDirection:_depot.keyLightDirection];
    [_refresh.localWorld addChildNode:_player.node];
    [_player poseX:_game.player.x z:_game.player.z angle:_game.player.angle moving:NO attack:NO dt:1];
    _focus = simd_make_float3(_game.player.x,0,_game.player.z) + CameraLead;
    [_depot updateSector:0];
    _flash=0;
}

- (void)applicationResignedActive { if (_hud.page==BreachAction) _hud.page=BreachPause; }

- (void)updateCamera:(float)dt {
    simd_float3 target=simd_make_float3(_game.player.x,0,_game.player.z) + CameraLead;
    _focus += (target-_focus)*(1-expf(-dt*5.5f));
    simd_float3 backward=simd_normalize(CameraOffset);
    simd_float3 right=simd_normalize(simd_cross(simd_make_float3(0,1,0),backward));
    simd_float3 up=simd_cross(backward,right);
    RefCamera cam = {.origin=_focus+CameraOffset,.orientation=simd_quaternion(simd_matrix(right,up,backward)),
                     .focus=_focus,.fov=37,.zNear=.18};
    [_refresh setCamera:cam];
}
- (BreachInput)input:(ControlState)controls actions:(InputAction)actions {
    BreachInput input=BreachInputMake();
    const float inv = 1/hypotf(CameraOffset.x, CameraOffset.z);
    const float c = CameraOffset.z*inv, s = CameraOffset.x*inv;
    input.dx=controls.leftX*c-controls.leftY*s;
    input.dz=-controls.leftX*s-controls.leftY*c;
    input.hasAim=hypotf(controls.rightX,controls.rightY)>.18f;
    if(input.hasAim){
        input.aimX=_game.player.x+10*(controls.rightX*c-controls.rightY*s);
        input.aimZ=_game.player.z+10*(-controls.rightX*s-controls.rightY*c);
    }
#if TARGET_OS_IOS
    input.fire=input.hasAim||controls.fire;
#else
    input.fire=controls.fire;
#endif
    input.reload=(actions & InputActionSecondary)!=0;
    if(actions & InputActionTarget) input.switchTo=(_game.player.weapon+1)%BreachWeaponCount;
    if (_testDrive.boolValue) return BreachRouteDemoInput(&_game);
    return input;
}
- (void)addTrace:(BreachSegment)s weapon:(BreachWeapon)w muzzle:(simd_float3)muzzle {
    simd_float3 a=(simd_float3){s.x,1.15f,s.z},b=(simd_float3){s.endX,1.15f,s.endZ};
    if (simd_distance(a,muzzle)<1.9f && simd_distance(a,b)>2) a=muzzle;
    simd_float3 d=b-a;
    if (simd_length_squared(d)<.003f) return;
    BreachTrace *t=&_trace[_nextTrace++ % BreachTraceSlots];
    t->duration=t->remaining=w==BreachArc?.155f:.079f;
    SCNNode *n=t->node;
    n.geometry.firstMaterial=_traceMaterial[w];
    n.simdPosition=(a+b)*.5f;
    float thick=w==BreachArc?1.55f:w==BreachScatter?.66f:1;
    n.simdScale=simd_make_float3(thick,thick,simd_length(d));
    n.simdOrientation=simd_quaternion(simd_make_float3(0,0,1),simd_normalize(d));
    n.opacity=.9;n.hidden=NO;
}
// A robot failure stays local to the hit. Flight-size debris and blast
// lights wash out the whole combat floor at this camera scale.
- (void)robotBurstAt:(simd_float3)p type:(BreachEnemyKind)kind {
    const float size=kind==BreachTitanKind?1.32f:kind==BreachSentry?.77f:.51f;
    const int count=kind==BreachTitanKind?5:3;
    for (int i=0;i<=count;++i) {
        const BOOL smoke=i==count;
        float width=smoke?size*1.95f:size*.67f;
        SCNPlane *f=[SCNPlane planeWithWidth:width height:width];
        f.firstMaterial=smoke?_puffMaterial:_sparkMaterial[kind];
        SCNNode *n=[SCNNode nodeWithGeometry:f];
        n.constraints=@[[SCNBillboardConstraint billboardConstraint]];
        n.castsShadow=NO;n.opacity=smoke?.44f:.92f;n.renderingOrder=smoke?81:83;
        n.simdPosition=p;
        [_refresh.localWorld addChildNode:n];
        const float a=i*2.39f, duration=smoke?.52f:.19f+(.04f*i);
        const simd_float3 travel=smoke?simd_make_float3(0,size*.58f,0)
             :simd_make_float3(cosf(a)*size,size*.6f,sinf(a)*size);
        [n runAction:[SCNAction sequence:@[
            [SCNAction group:@[[SCNAction fadeOutWithDuration:duration],
                [SCNAction scaleBy:smoke?1.92:1.28 duration:duration],
                [SCNAction moveBy:SCNVector3Make(travel.x,travel.y,travel.z) duration:duration]]],
            [SCNAction removeFromParentNode]]]];
    }
}
- (void)playEvents {
    for (int i=0;i<_game.eventCount;++i) {
        const BreachEvent *e=&_game.events[i];
        simd_float3 p=simd_make_float3(e->x,1,e->z);
        switch (e->type) {
            case BreachEventShot: {
                [_player setWeapon:e->weapon];
                simd_float3 muzzle=_player.muzzle.simdWorldPosition;
                for(int j=0;j<e->segmentCount;++j) [self addTrace:e->segments[j] weapon:e->weapon muzzle:muzzle];
                if(_player.muzzle) [_refresh.localEffects muzzleFlashOn:_player.muzzle local:simd_make_float3(0,0,0) player:YES];
                _flash=.16f;
                [[GameAudio shared] play:e->weapon==BreachPulse?@"laser":@"secondary"];
                break;
            }
            case BreachEventHit:
                if (_impactBudget<=0) {
                    _impactBudget=.085f;
                    [_refresh.localEffects impactAt:p player:YES shielded:NO];
                }
                break;
            case BreachEventKill: {
                [self robotBurstAt:p type:e->enemyType];
                [[GameAudio shared] play:@"explosion"];
                break;
            }
            case BreachEventEnemyShot:
                [_refresh.localEffects impactAt:p player:NO shielded:YES]; break;
            case BreachEventPickup:
                [[GameAudio shared] play:@"ui-confirm"];break;
            case BreachEventWave:
                if (_testDrive.boolValue) NSLog(@"SignalBreach route QA: sector %d began",e->wave);
                [[GameAudio shared] play:@"ui-alert"];break;
            case BreachEventClear:
                if (_testDrive.boolValue) NSLog(@"SignalBreach route QA: sector %d clear, advancing",e->wave);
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
            if (e->type == BreachTitanKind && _spiderArt)
                actor = [[BreachTitan alloc] initWithArt:_spiderArt radius:spec->radius lightDirection:light];
            else if (e->type == BreachScout && _dragonflyArt)
                actor = [[BreachDragonfly alloc] initWithArt:_dragonflyArt radius:spec->radius lightDirection:light];
            else if (e->type == BreachSentry && _beetleArt)
                actor = [[BreachBeetle alloc] initWithArt:_beetleArt radius:spec->radius lightDirection:light];
            else if (e->type == BreachRollerKind && _rollerArt)
                actor = [[BreachRoller alloc] initWithArt:_rollerArt radius:spec->radius lightDirection:light];
            else
                actor = [[BreachActor alloc] initWithArt:nil height:spec->height color:spec->color soldier:NO
                                         lightDirection:light];
            _actors[key]=actor;[_refresh.localWorld addChildNode:actor.node];
        }
        [actor poseX:e->x z:e->z angle:e->angle moving:e->moving attack:e->windup>0 dt:dt];
    }
    for (NSNumber *key in _actors.allKeys) if (![seen containsObject:key]) {
        [_actors[key].node removeFromParentNode]; [_actors removeObjectForKey:key];
    }
    [seen removeAllObjects];
    for (int i=0;i<_game.projectileCount;++i) {
        const BreachProjectile *p=&_game.projectiles[i]; NSNumber *key=@(p->id); [seen addObject:key];
        SCNNode *node=_bolts[key];
        if (!node) { node=[SCNNode nodeWithGeometry:_projectileGeometry]; node.castsShadow=NO; _bolts[key]=node; [_refresh.localWorld addChildNode:node]; }
        node.simdPosition=simd_make_float3(p->x,.95f,p->z);
    }
    for (NSNumber *key in _bolts.allKeys) if (![seen containsObject:key]) {
        [_bolts[key] removeFromParentNode]; [_bolts removeObjectForKey:key];
    }
    [seen removeAllObjects];
    for (int i=0;i<_game.pickupCount;++i) {
        const BreachPickup *p=&_game.pickups[i]; NSNumber *key=@(p->id); [seen addObject:key];
        SCNNode *node=_pickups[key];
        if (!node) { node=[SCNNode nodeWithGeometry:_pickupGeometry[p->type]]; _pickups[key]=node; [_refresh.localWorld addChildNode:node]; }
        node.simdPosition=simd_make_float3(p->x,.43f+sinf(_clock*4+i)*.14f,p->z);
        node.simdEulerAngles=simd_make_float3(.42,_clock*2,.24);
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
    if (_hud.page==BreachAction && (actions & InputActionBack)) _hud.page=BreachPause;
    else if (!wasPlaying && (_autodeploy || _hud.deployRequested ||
                            (actions & InputActionConfirm) || (_hud.page==BreachPause && (actions & InputActionBack)))) {
        if (_hud.page!=BreachPause) [self reset];
        _autodeploy=NO;
        _testReportedResult=NO;
        _hud.page=BreachAction;
        [[GameAudio shared] play:@"ui-confirm"];
    }
    [_hud clearRequest];
    BOOL action=_hud.page==BreachAction;
    _refresh.localWorld.paused=_hud.page==BreachPause;
    if(action&&wasPlaying) {
        _clock+=dt;
        _flash=fmaxf(0,_flash-dt);
        _impactBudget=fmaxf(0,_impactBudget-dt);
        BreachUpdate(&_game,[self input:controls actions:actions],dt);
        [_depot updateSector:_game.sector];
        [self drawActors:dt];
        [self playEvents];
        for (int i=0;i<BreachTraceSlots;++i) {
            BreachTrace *t=&_trace[i];
            if (t->remaining<=0) continue;
            t->remaining-=dt;
            t->node.hidden=t->remaining<=0;
            t->node.opacity=fmaxf(0,t->remaining/t->duration);
        }
        if(_game.phase!=BreachPlaying) {
            _hud.page=_game.phase==BreachWon?BreachVictory:BreachDefeat;
            if(_testDrive.boolValue&&!_testReportedResult){
                _testReportedResult=YES;
                NSLog(@"SignalBreach controls QA ended: wave=%d, kills=%d, elapsed=%.1f, outcome=%d",_game.wave,_game.kills,_game.elapsed,_game.phase);
            }
        }
    }
    [_hud updateGame:&_game];
    [self updateCamera:dt];
}
@end
