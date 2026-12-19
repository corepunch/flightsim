#import "BreachActors.h"
#import "BreachActorShadow.h"
#import <SpriteKit/SpriteKit.h>
#import "Shared.h"
#import "Render.h"

static SCNScene *ActorScene(NSString *name, NSString *clip) {
    NSURL *asset = FSURL(@"Models", [NSString stringWithFormat:@"%@-%@", name, clip], @"usdz");
    if (!asset) return nil;
    NSError *error;
    SCNScene *s = [SCNScene sceneWithURL:asset options:@{SCNSceneSourceAnimationImportPolicyKey:
                       SCNSceneSourceAnimationImportPolicyPlayUsingSceneTimeBase} error:&error];
    if (!s) NSLog(@"SignalBreach: %@ %@ unavailable (%@)", name, clip, error.localizedDescription);
    // The atlas already paints the metal highlights. Keep overlapping lights
    // from washing out the paint on the shared body and its variants.
    SCNMaterial *armor = [s.rootNode childNodeWithName:@"Armor" recursively:YES].geometry.firstMaterial;
    if (armor) {
        armor.lightingModelName = SCNLightingModelLambert;
        ApplyHullRolloff(armor);
    }
    return s;
}

typedef NS_ENUM(NSInteger, BreachActorPose) {
    BreachPoseNone = -1, BreachPoseIdle, BreachPoseMove, BreachPoseAttack,
    BreachPoseReady, BreachPoseHit, BreachPoseDeath,
};

static NSArray<NSString *> *ActorClipNames(void) {
    return @[@"idle", @"move", @"attack", @"ready", @"hit", @"death"];
}

@interface BreachActorArt ()
@property(nonatomic, copy) NSDictionary<NSNumber *, SCNAnimation *> *clips;
@end

@implementation BreachActorArt
- (instancetype)initWithName:(NSString *)name armor:(NSString *)armor motions:(BreachActorArt *)motions {
    if ((self = [super init])) {
        _templateNode = ActorScene(name, armor).rootNode;
        _clips = motions.clips;
        SCNNode *mesh = [_templateNode childNodeWithName:@"Armor" recursively:YES];
        _ready = motions.ready && mesh.skinner && [_templateNode childNodeWithName:@"Armature" recursively:YES];
    }
    return self;
}
- (instancetype)initWithName:(NSString *)name {
    if ((self = [super init])) {
        NSMutableDictionary<NSNumber *, SCNAnimation *> *clips = [NSMutableDictionary dictionary];
        NSArray<NSString *> *names = ActorClipNames();
        for (NSInteger pose = BreachPoseIdle; pose < (NSInteger)names.count; ++pose) {
            SCNScene *scene = ActorScene(name, names[pose]);
            SCNNode *rig = [scene.rootNode childNodeWithName:@"Armature" recursively:YES];
            NSString *key = rig.animationKeys.firstObject;
            SCNAnimation *clip = key ? [rig animationPlayerForKey:key].animation : nil;
            if (pose == BreachPoseIdle) _templateNode = scene.rootNode;
            if (clip && isfinite(clip.duration) && clip.duration > 0) {
                clip.usesSceneTimeBase = NO;
                clip.repeatCount = pose == BreachPoseHit || pose == BreachPoseDeath ? 0 : INFINITY;
                clip.blendInDuration = pose == BreachPoseHit || pose == BreachPoseDeath ? .045 : .11;
                clip.blendOutDuration = pose == BreachPoseDeath ? 0 : .09;
                clip.fillsForward = pose == BreachPoseDeath;
                clip.removedOnCompletion = pose != BreachPoseDeath;
                clips[@(pose)] = clip;
            }
        }
        _clips = [clips copy];
        _ready = _templateNode && _clips[@(BreachPoseIdle)] && _clips[@(BreachPoseMove)] && _clips[@(BreachPoseAttack)];
        NSLog(@"SignalBreach rig %@: %lu clips, %@", name, (unsigned long)_clips.count, _ready ? @"ready" : @"fallback");
    }
    return self;
}
@end

void BreachPrepareEnemyArmor(SCNNode *armor) {
    armor.castsShadow = NO;
    SCNMaterial *finish = armor.geometry.firstMaterial;
    finish.lightingModelName = SCNLightingModelBlinn;
    finish.diffuse.magnificationFilter = SCNFilterModeNearest;
    finish.diffuse.minificationFilter = SCNFilterModeLinear;
    finish.diffuse.mipFilter = SCNFilterModeLinear;
}

static SKColor *RGB(uint32_t color) {
    return [SKColor colorWithRed:((color >> 16)&255)/255.0 green:((color>>8)&255)/255.0 blue:(color&255)/255.0 alpha:1];
}
static SCNMaterial *Material(uint32_t color, BOOL light) {
    SCNMaterial *m = [SCNMaterial material];
    m.diffuse.contents = RGB(color);
    m.lightingModelName = light ? SCNLightingModelConstant : SCNLightingModelLambert;
    return m;
}
static SCNNode *Piece(SCNNode *parent, simd_float3 point, simd_float3 size, SCNMaterial *m) {
    SCNBox *shape = [SCNBox boxWithWidth:size.x height:size.y length:size.z chamferRadius:.02];
    shape.firstMaterial = m;
    SCNNode *n = [SCNNode nodeWithGeometry:shape];
    n.castsShadow = NO;
    n.simdPosition = point;
    [parent addChildNode:n];
    return n;
}

typedef struct { NSString *__unsafe_unretained start, *__unsafe_unretained end; float width; } ShadowJointSpec;
typedef struct { SCNNode *start, *end; float radius; } ShadowJoint;

// The soldier's shadow widths are fractions of its height.
static const ShadowJointSpec SoldierShadow[] = {
    {@"Hips", @"Chest", .19f}, {@"Chest", @"Head", .11f},
    {@"UpperLeg_L", @"LowerLeg_L", .079f}, {@"LowerLeg_L", @"Foot_L", .066f},
    {@"UpperLeg_R", @"LowerLeg_R", .079f}, {@"LowerLeg_R", @"Foot_R", .066f},
    {@"Shoulder_L", @"Wrist_L", .075f}, {@"Shoulder_R", @"Wrist_R", .075f},
};

@implementation BreachActor {
    BreachActorArt *_art;
    BreachActorShadow *_shadow;
    ShadowJoint _shadowJoints[BreachShadowCapsuleCount];
    int _shadowJointCount;
    SCNNode *_rig, *_skin, *_wrist, *_legs[2];
    SCNNode *_weapons[BreachWeaponCount], *_barrels[BreachWeaponCount];
    SCNAnimationPlayer *_playing;
    float _cycle, _yaw, _height;
    BreachActorPose _pose;
    NSTimeInterval _hitTime;
    BOOL _fallen, _restartPose;
}
- (instancetype)initWithArt:(BreachActorArt *)art height:(float)height color:(uint32_t)color soldier:(BOOL)soldier
             lightDirection:(simd_float3)direction {
    if ((self = [super init])) {
        _node = [SCNNode node];
        _art = art;
        _height = height;
        _shadow = [[BreachActorShadow alloc] initWithParent:_node lightDirection:direction
                                                  strength:soldier ? BreachShadowSoldier : BreachShadowMonster];
        _pose = BreachPoseNone;
        if (art.ready) {
            _skin = [art.templateNode clone];
            _rig = [_skin childNodeWithName:@"Armature" recursively:YES];
            [_rig removeAllAnimations];
            SCNVector3 lo, hi;
            float initialHeight = [_skin getBoundingBoxMin:&lo max:&hi] ? hi.y-lo.y : 0;
            if (initialHeight > .05f) {
                float factor = height / initialHeight;
                _skin.simdScale = simd_make_float3(factor, factor, factor);
                _skin.simdPosition = simd_make_float3(0, -lo.y*factor, 0);
                _skin.simdEulerAngles = simd_make_float3(0, (float)M_PI, 0);
                [_node addChildNode:_skin];
                _rigged = YES;
                _wrist = [_skin childNodeWithName:@"Wrist_R" recursively:YES]
                      ?: [_skin childNodeWithName:@"RightHand" recursively:YES];
                [_skin enumerateHierarchyUsingBlock:^(SCNNode *node, BOOL *stop) { node.castsShadow = NO; }];
                for (size_t i = 0; i < sizeof SoldierShadow / sizeof *SoldierShadow; ++i) {
                    const ShadowJointSpec spec = SoldierShadow[i];
                    SCNNode *start = [_rig childNodeWithName:spec.start recursively:YES];
                    SCNNode *end = [_rig childNodeWithName:spec.end recursively:YES];
                    if (start && end) _shadowJoints[_shadowJointCount++] = (ShadowJoint){start, end, spec.width * height};
                }
            }
        }
        if (!_rigged) {
            _skin = [SCNNode node];
            [_node addChildNode:_skin];
            SCNMaterial *dark = Material(0x415766, NO);
            SCNMaterial *visor = Material(color, YES);
            Piece(_skin, simd_make_float3(0,height*.55,0), simd_make_float3(height*.43,height*.37,height*.30), dark);
            Piece(_skin, simd_make_float3(0,height*.85,0), simd_make_float3(height*.32,height*.28,height*.31), dark);
            Piece(_skin, simd_make_float3(0,height*.87,height*.16), simd_make_float3(height*.24,height*.065,.028), visor);
            for (int i=0;i<2;++i) {
                float side = i ? 1 : -1;
                _legs[i] = Piece(_skin, simd_make_float3(side*height*.13,height*.20,0),
                     simd_make_float3(height*.16,height*.40,height*.21),dark);
                Piece(_skin,simd_make_float3(side*height*.28,height*.54,height*.09),
                     simd_make_float3(height*.13,height*.37,height*.18),dark);
            }
        }
        SCNTorus *ring = [SCNTorus torusWithRingRadius:soldier?.53:height*.32 pipeRadius:soldier?.025:.015];
        ring.ringSegmentCount = 22;
        ring.pipeSegmentCount = 5;
        ring.firstMaterial = Material(color, YES);
        _groundRing = [SCNNode nodeWithGeometry:ring];
        _groundRing.castsShadow = NO;
        _groundRing.simdPosition = simd_make_float3(0,.035,0);
        _groundRing.opacity = soldier?.7:.38;
        [_node addChildNode:_groundRing];
        if (soldier) {
            SCNMaterial *steel=Material(0x75889b,NO), *frame=Material(0x29354a,NO);
            for (int i=0; i<BreachWeaponCount; ++i) {
                float width = i == BreachPulse ? .13f : .22f;
                float length = i == BreachArc ? .65f : i == BreachScatter ? .38f : .50f;
                SCNNode *weapon = [SCNNode node];
                weapon.simdPosition = simd_make_float3(-.14, 1.37, .49);
                [_node addChildNode:weapon];
                Piece(weapon, simd_make_float3(0,.02,.13),simd_make_float3(width,.13,.43),frame);
                Piece(weapon, simd_make_float3(0,.09,.19),simd_make_float3(width*.79,.04,.32),Material(BreachWeapons[i].color,YES));
                Piece(weapon, simd_make_float3(0,.035,length*.6),simd_make_float3(width*.59,.073,length),steel);
                if (i != BreachPulse) for (int s=-1;s<=1;s+=2)
                    Piece(weapon,simd_make_float3(s*width*.43,.065,length*.64),simd_make_float3(.046,.056,length*.69),steel);
                SCNNode *barrel = [SCNNode node];
                barrel.simdPosition = simd_make_float3(0,.05,length*1.09);
                [weapon addChildNode:barrel];
                _weapons[i] = weapon; _barrels[i] = barrel;
            }
            [self setWeapon:BreachPulse];
        }
    }
    return self;
}
- (void)setWeapon:(BreachWeapon)weapon {
    for (int i=0;i<BreachWeaponCount;++i) _weapons[i].hidden = i != weapon;
    _muzzle = _barrels[weapon];
}
- (void)drawShadow {
    BreachShadowCapsule capsules[BreachShadowCapsuleCount];
    int count = 0;
    SCNNode *root = _node.presentationNode;
    for (int i = 0; i < _shadowJointCount; ++i) {
        const ShadowJoint link = _shadowJoints[i];
        capsules[count++] = (BreachShadowCapsule){
            [root simdConvertPosition:link.start.presentationNode.simdWorldPosition fromNode:nil],
            [root simdConvertPosition:link.end.presentationNode.simdWorldPosition fromNode:nil],
            link.radius,
        };
    }
    if (count == 0) {
        capsules[count++] = (BreachShadowCapsule){
            (simd_float3){0, .45f, 0} * _height, (simd_float3){0, .86f, 0} * _height, .20f * _height,
        };
        for (int i = 0; i < 2 && !_rigged; ++i) {
            const simd_float3 halfLeg = {0, .2f * _height, 0};
            capsules[count++] = (BreachShadowCapsule){
                [_node simdConvertPosition:halfLeg fromNode:_legs[i]],
                [_node simdConvertPosition:-halfLeg fromNode:_legs[i]], .085f * _height,
            };
        }
    }
    if (_muzzle) {
        SCNNode *weapon = _muzzle.parentNode;
        capsules[count++] = (BreachShadowCapsule){
            weapon.simdPosition, [_node simdConvertPosition:_muzzle.simdPosition fromNode:weapon], .08f,
        };
    }
    [_shadow drawCapsules:capsules count:count yaw:_yaw];
}
- (NSTimeInterval)shotDuration {
    return _rigged && self.usesTacticsPoses ? MAX(.31, _art.clips[@(BreachPoseAttack)].duration) : .31;
}

- (BOOL)keepsFallPose { return _rigged && _fallen && _art.clips[@(BreachPoseDeath)] != nil; }

- (void)reactToHit:(BOOL)fatal {
    if (_fallen) return;
    if (fatal) _fallen = YES;
    else if (_rigged && _art.clips[@(BreachPoseHit)]) {
        _hitTime = _art.clips[@(BreachPoseHit)].duration;
        _restartPose = YES;
    }
}

- (void)poseX:(float)x z:(float)z angle:(float)angle moving:(BOOL)moving attack:(BOOL)attack dt:(float)dt {
    _node.simdPosition = simd_make_float3(x,0,z);
    // Keep the receiver parallel to the aim vector on the firing frame.
    if (_muzzle && (!self.usesTacticsPoses || attack || _pose == BreachPoseNone)) _yaw = angle;
    else _yaw += remainderf(angle-_yaw, (float)(M_PI*2)) * (1-expf(-dt*22));
    _node.simdEulerAngles = simd_make_float3(0,_yaw,0);
    BreachActorPose pose = attack && !moving ? BreachPoseAttack : moving ? BreachPoseMove :
                          self.usesTacticsPoses && _art.clips[@(BreachPoseReady)] ? BreachPoseReady : BreachPoseIdle;
    if (self.keepsFallPose) pose = BreachPoseDeath;
    else if (_hitTime > 0 && !attack && !moving) pose = BreachPoseHit;
    _hitTime = MAX(0, _hitTime-dt);
    if (_rigged && (_pose != pose || (_restartPose && pose == BreachPoseHit))) {
        // Keep both keys during the blend instead of replacing the playback slot.
        NSArray<NSString *> *keys = ActorClipNames();
        if (_pose >= 0) [_rig removeAnimationForKey:keys[_pose] blendOutDuration:_pose == pose ? 0 : .09];
        SCNAnimation *clip = _art.clips[@(pose)];
        if (pose == BreachPoseAttack && self.usesTacticsPoses) {
            clip = [clip copy];
            clip.repeatCount = 0;
            clip.fillsForward = YES;
            clip.removedOnCompletion = NO;
        }
        _playing = [SCNAnimationPlayer animationPlayerWithAnimation:clip];
        [_rig addAnimationPlayer:_playing forKey:keys[pose]];
        [_playing play];
        _pose = pose;
        _restartPose = NO;
    }
    if (!_rigged) {
        if (moving) _cycle += dt * 13;
        float swing = moving ? sinf(_cycle)*.48f : 0;
        _legs[0].simdEulerAngles = simd_make_float3(swing,0,0);
        _legs[1].simdEulerAngles = simd_make_float3(-swing,0,0);
    }
    BOOL holding = !self.usesTacticsPoses || pose == BreachPoseReady || pose == BreachPoseAttack ||
                   (pose == BreachPoseHit && _art.clips[@(BreachPoseReady)]) || pose == BreachPoseDeath;
    if (_muzzle && !holding) {
        // The aligned locomotion clips are unarmed. Carry the pulse emitter on
        // the back instead of leaving it suspended in front of empty hands.
        _muzzle.parentNode.simdPosition=simd_make_float3(.14,1.43,-.25);
        _muzzle.parentNode.simdEulerAngles=simd_make_float3(1.37f,0,.33f);
    } else if (_muzzle && self.usesTacticsPoses) {
        _muzzle.parentNode.simdPosition=simd_make_float3(-.14,1.37,.49);
        _muzzle.parentNode.simdEulerAngles=simd_make_float3(0,0,0);
    }
    if (_wrist && _muzzle && holding) {
        simd_float3 local = [_node.presentationNode simdConvertPosition:_wrist.presentationNode.simdWorldPosition fromNode:nil];
        local += simd_make_float3(0,-.015,.052);
        // Keep the receiver parallel to the aim vector; the wrist supplies
        // locomotion and recoil translation without swinging the barrel sideways.
        _muzzle.parentNode.simdPosition = local;
    }
    [self drawShadow];
}
@end
