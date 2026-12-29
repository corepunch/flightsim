#import "BreachCampaignRig.h"
#import "BreachAttackMotion.h"
#import "../../../plugins/locomotion/Locomotion.h"

static const simd_float3 Up={0,1,0};
#include "BreachCampaignStances.inc"
static NSArray<NSString *> *Controls(BreachCampaignMorph m) {
    switch(m) {
        case BreachLantern:return @[@"WingL",@"WingR",@"CoverL",@"CoverR"];
        case BreachClamp:return @[@"JawL",@"JawR"];
        case BreachPrism:return @[@"Turret",@"BladeL",@"BladeR",@"Iris"];
        case BreachBurrower:return @[@"PalpL",@"PalpR",@"SpadeL",@"SpadeR"];
        case BreachHarrier:return @[@"WingL",@"WingR",@"HindL",@"HindR",@"Gaster"];
        case BreachRegent:return @[@"Brood",@"FangL",@"FangR"];
        case BreachCrawler:return @[@"JawL",@"JawR"];
    }
    return nil;
}
static int LegCount(BreachCampaignMorph m) {return Stances[m].legCount;}
static SCNNode *Child(SCNNode *body,NSString *name) {return [body childNodeWithName:name recursively:NO];}
static SCNNode *Segment(SCNNode *body,NSString *type,int i) {return Child(body,[NSString stringWithFormat:@"%@%d",type,i]);}

@interface BreachCampaignArt ()
@property(nonatomic,readonly) SCNNode *rig;
@property(nonatomic,readonly) NSString *name;
@property(nonatomic,readonly) BreachCampaignMorph morph;
@end

@interface BreachCampaignActor : BreachMonster
- (instancetype)initWithArt:(BreachCampaignArt *)art scale:(float)scale;
@end

@implementation BreachCampaignArt
- (instancetype)initWithURL:(NSURL *)url morph:(BreachCampaignMorph)morph {
    if (!(self=[super init])) return nil;
    NSError *error=nil;
    SCNScene *scene=[SCNScene sceneWithURL:url options:nil error:&error];
    SCNNode *body=[scene.rootNode childNodeWithName:@"Body" recursively:YES];
    SCNNode *armor=[scene.rootNode childNodeWithName:@"Armor" recursively:YES];
    NSArray<NSString *> *controls=Controls(morph);
    if (!body || !controls || armor.skinner.bones.count!=1+controls.count+2*LegCount(morph)) {
        NSLog(@"SignalBreach: invalid %@ skeleton (%@)",url.lastPathComponent,error.localizedDescription ?: @"joint contract");
        return nil;
    }
    for (NSString *name in controls) if (![body childNodeWithName:name recursively:YES]) return nil;
    for (int i=0;i<LegCount(morph);i++)
        if (!Segment(body,@"Upper",i) || !Segment(body,@"Lower",i)) return nil;
    BreachPrepareEnemyArmor(armor);
    _name=url.lastPathComponent.stringByDeletingPathExtension;
    _rig=scene.rootNode;
    _morph=morph;
    return self;
}
- (BreachMonster *)makeActorAtScale:(float)scale {return [[BreachCampaignActor alloc] initWithArt:self scale:scale];}
@end

// The quadrupeds use the engine's contact solver. Unlike a swinging
// animation loop, the stance feet stay put when the unit stops or turns.
typedef struct {
    simd_float3 upper,lower;
    simd_float3x3 upperBasis,lowerBasis;
} Axes;
static Axes LegAxes(simd_float3 hip,simd_float3 knee,simd_float3 foot) {
    simd_float3 u=simd_normalize(knee-hip), l=simd_normalize(foot-knee);
    simd_float3 a=simd_cross(u,l);
    if (simd_length_squared(a)<1e-8f) a=simd_cross(u,(simd_float3){1,0,0});
    a=simd_normalize(a);
    return (Axes){u,l,simd_matrix(a,simd_cross(u,a),u),simd_matrix(a,simd_cross(l,a),l)};
}
static float Wrap(float f) {return remainderf(f,2.f*(float)M_PI);}
@implementation BreachCampaignActor {
    BreachCampaignMorph _morph;
    SCNNode *_control[5], *_upper[4], *_lower[4];
    BreachAttackMotionClock _attackClock;
    simd_float3 _bodyBind,_previous;
    simd_float3x3 _upperInverse[4],_lowerInverse[4];
    LocomotionGaitConfig _config;
    LocomotionGait _gait;
    float _phase,_yaw,_bank,_wind,_speed,_castRelease;
    BOOL _began;
}
- (instancetype)initWithArt:(BreachCampaignArt *)art scale:(float)scale {
    if (!(self=[super initWithName:art.name radius:scale])) return nil;
    [self attachRig:art.rig bodyNamed:@"Body"];
    if (!self.body) return nil;
    _morph=art.morph; _bodyBind=self.body.simdPosition;
    NSArray *controls=Controls(_morph);
    for(NSUInteger i=0;i<controls.count;i++){
        _control[i]=[self.body childNodeWithName:controls[i] recursively:YES];
    }
    _config=Stances[_morph];
    for(int i=0;i<_config.legCount;i++){
        _upper[i]=Segment(self.body,@"Upper",i); _lower[i]=Segment(self.body,@"Lower",i);
        Axes a=LegAxes(_upper[i].simdPosition,_lower[i].simdPosition,_config.stance[i]-_bodyBind);
        _upperInverse[i]=simd_transpose(a.upperBasis); _lowerInverse[i]=simd_transpose(a.lowerBasis);
    }
    return self;
}
- (SCNNode *)aimNode { return _morph==BreachPrism ? _control[3] : self.body; }
- (void)releaseCast { if(_morph==BreachPrism) _castRelease=.28f; }
- (void)walkAt:(simd_float3)at angle:(float)angle attack:(BOOL)attack motion:(BreachAttackMotionSample)motion dt:(float)dt {
    LocomotionGaitConfig config=_config;
    // Bias only the animated thorax, never a logical actor or its planted
    // foot positions. Clamp and Crawler thrust with their jaws, Burrower
    // lowers its shovel arms; the largest brute uses a slower, heavier dip.
    const simd_float2 bias[]={{0,0},{.105f,.068f},{0,0},{.061f,.09f},
                             {0,0},{.095f,.092f},{.083f,.049f}};
    const simd_float2 strength=bias[_morph];
    config.chassis.z+=strength.x*(motion.strike-.52f*motion.anticipation);
    config.chassis.y-=strength.y*(.6f*motion.anticipation+.12f*motion.strike);
    config.chassis.y-=self.recoil*.037f+self.collapse*FallDrops[_morph];
    const float low=fabsf(config.lowerLength-config.upperLength)+.016f;
    config.chassis.y=fmaxf(low,config.chassis.y);
    config.crouchOffset.y=fmaxf(config.crouchOffset.y,low-config.chassis.y);
    LocomotionPose p=LocomotionGaitUpdate(&_gait,&config,at/self.radius,angle,
                                         attack&&_morph==BreachPrism,dt);
    self.node.simdEulerAngles=(simd_float3){0,p.yaw,0}; self.body.simdPosition=p.chassis;
    for(int i=0;i<config.legCount;i++){
        LocomotionLegPose leg=p.legs[i];
        Axes a=LegAxes(leg.hip,leg.knee,leg.foot);
        _upper[i].simdPosition=leg.hip-p.chassis; _lower[i].simdPosition=leg.knee-p.chassis;
        _upper[i].simdOrientation=simd_quaternion(simd_mul(a.upperBasis,_upperInverse[i]));
        _lower[i].simdOrientation=simd_quaternion(simd_mul(a.lowerBasis,_lowerInverse[i]));
    }
}
- (void)poseX:(float)x z:(float)z angle:(float)angle moving:(BOOL)moving attack:(BOOL)attack dt:(float)dt {
    dt=fmaxf(0,dt);
    simd_float3 at={x,0,z};
    if (!_began) {_previous=at; _yaw=angle; _phase=Wrap(.85f*x+1.6f*z); _began=YES;}
    float travel=simd_distance(_previous,at);
    float turn=Wrap(angle-_yaw), f=1-expf(-14.f*dt);
    _yaw=Wrap(_yaw+turn*f);_bank=simd_mix(_bank,simd_clamp(turn,-.40f,.40f),f);
    _speed=simd_mix(_speed,dt>0&&moving&&travel<1.5f ? fminf(4.f,travel/dt):0,f);
    _wind=simd_mix(_wind,attack?1.f:0.f,f);
    _castRelease=fmaxf(0,_castRelease-dt);
    _phase=Wrap(_phase+dt*4.8f);
    _previous=at;
    [super poseX:x z:z angle:_yaw moving:moving attack:attack dt:dt];
    float hit=self.recoil,fall=self.collapse,live=1-fall,s=sinf(_phase), wind=_wind*live;
    BreachAttackMotionSample cue=BreachSampleContactMotion(&_attackClock,attack && _morph!=BreachPrism && _morph!=BreachLantern,dt);
    const float draw=cue.anticipation*live,contact=cue.strike*live;
    if (_config.legCount) [self walkAt:at angle:angle attack:attack motion:cue dt:dt];
    switch(_morph){
        case BreachLantern:{
            // Firefly: elytra gape at rest to clear the beating hindwings, and
            // shield the photophore as the insect settles on the deck.
            self.body.simdPosition=_bodyBind+(simd_float3){0,.031f*s*live+.04f*hit-.56f*fall,-.04f*hit};
            self.body.simdEulerAngles=(simd_float3){(.034f*_speed-.12f*wind)*live,0,-_bank*.38f*live};
            for(int i=0;i<4;i++){
                float sign=i%2?1:-1;BOOL cover=i>=2;
                float flap=cover?.27f+.21f*wind:.41f+.43f*sinf(_phase*4.0f);
                _control[i].simdEulerAngles=(simd_float3){0,sign*(cover?.33f:.15f)*live,
                    sign*((flap+.09f*hit)*live+(cover?0.f:.33f)*fall)};
            }break;}
        case BreachClamp:
            for(int i=0;i<2;i++){
                float side=i?1:-1;
                // Rigid broad chelicerae open, snap inward, then release.
                _control[i].simdEulerAngles=(simd_float3){-.12f*draw+.29f*contact-.16f*hit,
                  side*(.022f*s*live+.56f*draw-.31f*contact+.18f*hit+.12f*fall),0};
            }break;
        case BreachPrism:{
            // Ranged charge: crown tips back and the refracting hood opens
            // around its visible iris, then recoils on release. No ground lunge.
            const float release=_castRelease/.28f*live;
            const float charge=wind*(1-release);
            _control[0].simdEulerAngles=(simd_float3){.24f*charge-.32f*release+.095f*hit+.61f*fall,
                .065f*s*live*(1-wind),.035f*s*live*(1-wind)};
            for(int i=1;i<3;i++) _control[i].simdEulerAngles=(simd_float3){0,0,(i==1?1:-1)*(.51f*charge+.09f*hit)};
            _control[3].simdEulerAngles=(simd_float3){-.15f*charge+.35f*release,0,0};
            break;}
        case BreachBurrower:{
            // Excavator reaches with its broad shovel arms, then sweeps the
            // wrists inward across the front. Foot contacts never grasp.
            for(int i=0;i<2;i++){
                const float side=i%2?1:-1;
                const float slash=i==0?1.f:.77f;
                _control[i].simdEulerAngles=(simd_float3){-.39f*draw+.10f*contact,
                    side*(.52f*draw-.38f*contact*slash+.16f*fall),side*(.10f*draw)};
                _control[i+2].simdEulerAngles=(simd_float3){.12f*draw-.20f*contact,
                    side*(-.12f*draw-.64f*contact*slash),0};
            }break;}

        case BreachHarrier:{
            // Close-range aerial sting. A raised abdomen gives the tell; the
            // entire insect drops and drives forward through the contact.
            self.body.simdPosition=_bodyBind+(simd_float3){0,.041f*s*live+.045f*hit-.65f*fall
                           +.08f*draw-.37f*contact,-.06f*hit+.12f*contact};
            self.body.simdEulerAngles=(simd_float3){.043f*_speed*live-.25f*draw+.35f*contact-.18f*hit,
                                                   0,-_bank*.70f*live};
            for(int i=0;i<4;i++){
                float side=i%2?1:-1;
                _control[i].simdEulerAngles=(simd_float3){0,side*(.16f*draw+.4f*contact+.65f*fall),
                     side*((.19f+.48f*sinf(_phase*4.45f+(i>=2?.64f:0)))*live+.29f*fall)};
            }
            _control[4].simdEulerAngles=(simd_float3){.32f*draw-.63f*contact+.06f*s*live+.20f*fall,0,0};break;}
        case BreachRegent:
            // Massive broodguard braces all fours, raises its armored crown,
            // then drives the mouth shields forward and closed at contact.
            _control[0].simdEulerAngles=(simd_float3){-.24f*draw+.17f*contact+.041f*s*live-.15f*hit-.22f*fall,
                                                        .023f*s*live,.031f*_bank*live};
            for(int i=1;i<3;i++){
                float side=i==1?-1:1;
                _control[i].simdEulerAngles=(simd_float3){-.16f*draw+.235f*contact+.13f*fall,
                    side*(.48f*draw-.32f*contact+.17f*hit),0};
            }break;
        case BreachCrawler:
            // Quick light scythes; a much smaller stroke and sharper folding
            // animation, rather than inheriting the slow heavy bite.
            for(int i=0;i<2;i++){
                const float side=i?1:-1;
                const float stagger=i? .88f:1.f;
                _control[i].simdEulerAngles=(simd_float3){-.27f*draw+.33f*contact*stagger-.14f*hit,
                    side*(.24f*draw-.52f*contact*stagger+.15f*hit),side*(.15f*draw-.10f*contact)};
            }break;
    }
}
@end
