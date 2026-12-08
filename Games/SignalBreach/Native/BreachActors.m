#import "BreachActors.h"
#import <SpriteKit/SpriteKit.h>
#import "Shared.h"

static SCNScene *ActorScene(NSString *name, NSString *clip) {
    NSURL *asset = FSURL(@"Models", [NSString stringWithFormat:@"%@-%@", name, clip], @"usdz");
    if (!asset) return nil;
    NSError *error;
    SCNScene *s = [SCNScene sceneWithURL:asset options:@{SCNSceneSourceAnimationImportPolicyKey:
                       SCNSceneSourceAnimationImportPolicyPlayUsingSceneTimeBase} error:&error];
    if (!s) NSLog(@"SignalBreach: %@ %@ unavailable (%@)", name, clip, error.localizedDescription);
    return s;
}

@implementation BreachActorArt
- (instancetype)initWithName:(NSString *)name {
    if ((self = [super init])) {
        NSMutableArray<SCNAnimation *> *clips = [NSMutableArray array];
        for (NSString *pose in @[@"idle", @"move", @"attack"]) {
            SCNScene *scene = ActorScene(name, pose);
            SCNNode *rig = [scene.rootNode childNodeWithName:@"Armature" recursively:YES];
            NSString *key = rig.animationKeys.firstObject;
            SCNAnimation *clip = key ? [rig animationPlayerForKey:key].animation : nil;
            if ([pose isEqualToString:@"idle"]) _templateNode = scene.rootNode;
            if (clip) {
                clip.usesSceneTimeBase = NO;
                clip.repeatCount = INFINITY;
                clip.blendInDuration = .11;
                clip.blendOutDuration = .09;
                [clips addObject:clip];
            }
        }
        _clips = [clips copy];
        _ready = _templateNode && _clips.count == 3;
        NSLog(@"SignalBreach rig %@: %lu clips, %@", name, (unsigned long)_clips.count, _ready ? @"ready" : @"fallback");
    }
    return self;
}
@end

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
    n.simdPosition = point;
    [parent addChildNode:n];
    return n;
}
@implementation BreachActor {
    BreachActorArt *_art;
    SCNNode *_rig, *_skin, *_wrist, *_legs[2];
    SCNNode *_weapons[BreachWeaponCount], *_barrels[BreachWeaponCount];
    SCNAnimationPlayer *_playing;
    float _cycle, _yaw;
    int _pose;
}
- (instancetype)initWithArt:(BreachActorArt *)art height:(float)height color:(uint32_t)color soldier:(BOOL)soldier {
    if ((self = [super init])) {
        _node = [SCNNode node];
        _art = art;
        _pose = -1;
        if (art.ready) {
            _skin = [art.templateNode clone];
            _rig = [_skin childNodeWithName:@"Armature" recursively:YES];
            [_rig removeAllAnimations];
            SCNVector3 lo, hi;
            float initialHeight = [_skin getBoundingBoxMin:&lo max:&hi] ? hi.y-lo.y : 0;
            if (initialHeight > .05f) {
                float factor = height / initialHeight;
                _skin.simdScale = simd_make_float3(factor, factor, factor);
                _skin.simdPosition = simd_make_float3(0, -lo.y*factor + (height < 1 ? .17f : 0), 0);
                _skin.simdEulerAngles = simd_make_float3(0, (float)M_PI, 0);
                [_node addChildNode:_skin];
                _rigged = YES;
                _wrist = [_skin childNodeWithName:@"Wrist_R" recursively:YES];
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
        SCNNode *marker = [SCNNode nodeWithGeometry:ring];
        marker.simdPosition = simd_make_float3(0,.035,0);
        marker.opacity = soldier?.7:.38;
        [_node addChildNode:marker];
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
- (void)poseX:(float)x z:(float)z angle:(float)angle moving:(BOOL)moving attack:(BOOL)attack dt:(float)dt {
    _node.simdPosition = simd_make_float3(x,0,z);
    _yaw += remainderf(angle-_yaw, (float)(M_PI*2)) * (1-expf(-dt*22));
    _node.simdEulerAngles = simd_make_float3(0,_yaw,0);
    int pose = attack && !moving ? 2 : moving ? 1 : 0;
    if (_rigged && _pose != pose) {
        [_rig removeAnimationForKey:@"arena-motion" blendOutDuration:.09];
        _playing = [SCNAnimationPlayer animationPlayerWithAnimation:_art.clips[pose]];
        [_rig addAnimationPlayer:_playing forKey:@"arena-motion"];
        [_playing play];
        _pose = pose;
    }
    if (!_rigged) {
        if (moving) _cycle += dt * 13;
        float swing = moving ? sinf(_cycle)*.48f : 0;
        _legs[0].simdEulerAngles = simd_make_float3(swing,0,0);
        _legs[1].simdEulerAngles = simd_make_float3(-swing,0,0);
    }
    if (_wrist && _muzzle) {
        simd_float3 local = [_node.presentationNode simdConvertPosition:_wrist.presentationNode.simdWorldPosition fromNode:nil];
        local += simd_make_float3(0,-.015,.052);
        // Keep the receiver parallel to the aim vector; the wrist supplies
        // locomotion and recoil translation without swinging the barrel sideways.
        _muzzle.parentNode.simdPosition = local;
    }
}
@end
