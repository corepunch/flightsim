#import "BreachCampaignRig.h"
#import "../../../plugins/locomotion/Locomotion.h"

static const simd_float3 Up={0,1,0};
static const simd_float3 ClampFeet[]={{-.49,0,.18},{.49,0,-.18},{.49,0,.18},{-.49,0,-.18}};
static const simd_float3 RegentFeet[]={{-.52,0,.255},{.52,0,-.255},{.52,0,.255},{-.52,0,-.255},{-.628,0,0},{.628,0,0}};
static NSArray<NSString *> *Controls(BreachCampaignMorph m) {
    switch(m) {
        case BreachLantern:return @[@"Vane0",@"Vane1",@"Vane2"];
        case BreachClamp:return @[@"JawL",@"JawR"];
        case BreachPrism:return @[@"Turret",@"BladeL",@"BladeR"];
        case BreachBurrower:return @[@"Link0",@"Link1",@"Link2",@"Link3"];
        case BreachHarrier:return @[@"WingL",@"WingR",@"RudderL",@"RudderR"];
        case BreachRegent:return @[@"Crown",@"BannerL",@"BannerR"];
    }
    return nil;
}
static int LegCount(BreachCampaignMorph m) { return m==BreachClamp?4:m==BreachRegent?6:0; }
static SCNNode *Child(SCNNode *body,NSString *name) {return [body childNodeWithName:name recursively:NO];}
static SCNNode *Segment(SCNNode *body,NSString *type,int i) {return Child(body,[NSString stringWithFormat:@"%@%d",type,i]);}

@interface BreachCampaignArt ()
@property(nonatomic,readonly) SCNNode *rig;
@property(nonatomic,readonly) NSString *name;
@property(nonatomic,readonly) BreachCampaignMorph morph;
@end

@interface BreachCampaignActor : BreachMonster
- (instancetype)initWithArt:(BreachCampaignArt *)art;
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
    for (NSString *name in controls) if (!Child(body,name)) return nil;
    for (int i=0;i<LegCount(morph);i++)
        if (!Segment(body,@"Upper",i) || !Segment(body,@"Lower",i)) return nil;
    BreachPrepareEnemyArmor(armor);
    _name=url.lastPathComponent.stringByDeletingPathExtension;
    _rig=scene.rootNode;
    _morph=morph;
    return self;
}
- (BreachMonster *)makeActor {return [[BreachCampaignActor alloc] initWithArt:self];}
@end

// The two ground walkers use the engine's contact solver. Unlike a swinging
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
    SCNNode *_control[4], *_upper[6], *_lower[6];
    simd_float3 _bind[4],_bodyBind,_previous;
    simd_float3x3 _upperInverse[6],_lowerInverse[6];
    LocomotionGaitConfig _config;
    LocomotionGait _gait;
    float _phase,_stride,_yaw,_bank,_wind,_speed;
    BOOL _began;
}
- (instancetype)initWithArt:(BreachCampaignArt *)art {
    if (!(self=[super initWithName:art.name radius:1])) return nil;
    [self attachRig:art.rig bodyNamed:@"Body"];
    if (!self.body) return nil;
    _morph=art.morph; _bodyBind=self.body.simdPosition;
    NSArray *controls=Controls(_morph);
    for(NSUInteger i=0;i<controls.count;i++){
        _control[i]=Child(self.body,controls[i]); _bind[i]=_control[i].simdPosition;
    }
    BOOL heavy=_morph==BreachRegent;
    _config=(LocomotionGaitConfig){
        .stance=heavy?RegentFeet:ClampFeet,.legCount=LegCount(_morph),.chassis=_bodyBind,
        .hipScale=heavy?(simd_float3){.43,0,.67}:(simd_float3){.43,0,.69},
        .upperLength=heavy?.39f:.243f,.lowerLength=heavy?.56f:.375f,
        .kneeHeight=.48f,.kneeDepthScale=.35f,.swingDuration=heavy?.115f:.092f,
        .stepTrigger=.12f,.turnLeadLimit=.20f,.landingRadius=heavy?.70f:.57f,
        .swingHeight=heavy?.10f:.065f,.resetDistance=1.5f,.maximumDelta=.12f,
        .velocityResponse=18,.headingResponse=16,.crouchResponse=12,
        .crouchOffset={0,-.04,.02},.bounceHeight=.013f
    };
    for(int i=0;i<_config.legCount;i++){
        _upper[i]=Segment(self.body,@"Upper",i); _lower[i]=Segment(self.body,@"Lower",i);
        Axes a=LegAxes(_upper[i].simdPosition,_lower[i].simdPosition,_config.stance[i]-_bodyBind);
        _upperInverse[i]=simd_transpose(a.upperBasis); _lowerInverse[i]=simd_transpose(a.lowerBasis);
    }
    return self;
}
- (void)walkAt:(simd_float3)at angle:(float)angle attack:(BOOL)attack dt:(float)dt {
    LocomotionGaitConfig config=_config;
    config.chassis.y-=self.recoil*.065f+self.collapse*(_morph==BreachRegent?.30f:.080f);
    LocomotionPose p=LocomotionGaitUpdate(&_gait,&config,at,angle,attack,dt);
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
    _phase=Wrap(_phase+dt*4.8f); _stride=Wrap(_stride+(travel<1.5f ? travel : 0)*13.f);
    _previous=at;
    [super poseX:x z:z angle:_yaw moving:moving attack:attack dt:dt];
    float hit=self.recoil,fall=self.collapse,live=1-fall,s=sinf(_phase), wind=_wind*live;
    if (_config.legCount) [self walkAt:at angle:angle attack:attack dt:dt];
    switch(_morph){
        case BreachLantern:{
            self.body.simdPosition=_bodyBind+(simd_float3){0,.032f*s*live+.048f*hit-.37f*fall,-.04f*hit};
            self.body.simdEulerAngles=(simd_float3){(.034f*_speed-.16f*wind)*live,0,-_bank*.42f*live};
            for(int i=0;i<3;i++){
                simd_float3 p=_bind[i];simd_float3 axis=simd_normalize((simd_float3){-p.z,0,p.x});
                _control[i].simdOrientation=simd_quaternion(.08f*s*live+.52f*wind+.13f*hit-.16f*fall,axis);
            }break;}
        case BreachClamp:
            for(int i=0;i<2;i++){
                float sign=i?1:-1;_control[i].simdEulerAngles=(simd_float3){-.07f*hit,sign*(.045f*s*live-.49f*wind+.20f*hit+.12f*fall),0};
            }break;
        case BreachPrism:{
            self.body.simdPosition=_bodyBind+(simd_float3){0,.027f*fall,-.043f*hit};
            self.body.simdEulerAngles=(simd_float3){-.17f*hit,0,.94f*fall};
            _control[0].simdEulerAngles=(simd_float3){-.13f*wind,.39f*s*live*(1-wind),0};
            for(int i=1;i<3;i++) _control[i].simdEulerAngles=(simd_float3){0,0,(i==1?1:-1)*(.36f*wind+.10f*hit)};
            break;}
        case BreachBurrower:{
            // Keep each plate's socket on the end of the preceding link. No stretching,
            // clipping through the floor, or detached tail when turning or winding up.
            self.body.simdPosition=_bodyBind+(simd_float3){0,.026f*hit,-.04f*hit}; float yaw=0;
            simd_float3 next=_bind[0];
            float amp=(.025f+.045f*_speed)*live;
            for(int i=0;i<4;i++){
                yaw+=amp*sinf(_stride-.78f*i)+_bank*.24f*live+(.09f*wind+.10f*fall)*(i%2?-.7f:1.f);
                simd_quatf q=simd_quaternion(yaw,Up);
                _control[i].simdPosition=next;_control[i].simdOrientation=q;
                if(i<3)next+=simd_act(q,_bind[i+1]-_bind[i]);
            }break;}
        case BreachHarrier:{
            self.body.simdPosition=_bodyBind+(simd_float3){0,.045f*s*live+.065f*hit-.81f*fall,-.065f*hit};
            self.body.simdEulerAngles=(simd_float3){.035f*_speed*live-.23f*wind-.20f*hit,0,-_bank*.68f*live};
            for(int i=0;i<4;i++){
                float side=i%2?1:-1;
                _control[i].simdEulerAngles=(simd_float3){0,side*(i<2?.23f:-.16f)*wind,side*(i<2?
                    .22f*sinf(_phase*3)*live+.14f*_bank+.49f*fall:.16f*s*live+.25f*wind)};
            }break;}
        case BreachRegent:
            _control[0].simdEulerAngles=(simd_float3){-.18f*wind-.17f*hit+.34f*fall,.13f*s*live,0};
            for(int i=1;i<3;i++)_control[i].simdEulerAngles=(simd_float3){.12f*wind,0,(i==1?1:-1)*(.05f*s*live+.38f*wind-.27f*fall)};
            break;
    }
}
@end
