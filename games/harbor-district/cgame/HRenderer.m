#import "Harbor.h"
#import "../../../sources/render/ReviewModels.h"
#import "HCharacterVisual.h"
#import "SkeletalLocalCharacterPack.h"
#import "SkeletalSceneMotion.h"
#import "../../../plugins/city/metal/CityMetal.h"
#import "../../../plugins/city/native/CityPresentation.h"
#import "World.h"
#import "../../../sources/render/presentation/Presentation.h"
#import "../../../plugins/vehicle/Vehicle.h"

// Follow the pitch of a bridge or ramp without probing individual tires.
static float RouteGrade(HPatrol *path) {
    NSData *heights = path.heights;
    if (!heights) return 0;
    NSInteger i = path.next;
    NSArray *points = path.route;
    if (i <= 0 || i >= points.count || heights.length != points.count * sizeof(float)) return 0;
    const float *levels = heights.bytes;
    float span = simd_distance(HRoutePointAt(points,i), HRoutePointAt(points,i-1));
    return span > .001f ? (levels[i] - levels[i-1]) / span : 0;
}

HCarGround HFitCarGround(HCar *car, float wheelWidth, float contact, float (NS_NOESCAPE ^surface)(simd_float2)) {
    float level = 0, grade = 0;
    if (contact < 1) {
        NSNumber *deck = car.travelHeight;
        level = deck ? deck.floatValue : surface(car.position);
        if (deck) grade = RouteGrade(car.patrol);
    }
    if (contact == 0) {
        simd_quatf heading = simd_quaternion(-car.yaw, (simd_float3){0,1,0});
        if (grade) heading = simd_mul(heading, simd_quaternion(atanf(grade), (simd_float3){1,0,0}));
        simd_float4x4 pose = simd_matrix4x4(heading);
        pose.columns[3] = (simd_float4){car.position.x,level,car.position.y,1};
        return (HCarGround){.pose=pose};
    }
    simd_float2 nose = HForward(car.yaw);
    simd_float2 tread = (simd_float2){-nose.y, nose.x} * (wheelWidth * 0.4f);
    simd_float2 slope = nose * grade;
    simd_float2 wheels[4];
    simd_float4 heights;
    for (int i = 0; i < 4; i++) {
        wheels[i] = [car.model center:i].xz;
        simd_float2 point = [car worldPoint:wheels[i]];
        heights[i] = fmaxf(surface(point), fmaxf(surface(point - tread), surface(point + tread)));
        if (contact < 1) {
            float lane = level + simd_dot(point - car.position, slope);
            heights[i] = lane + (heights[i] - lane) * contact;
        }
    }
    VehicleGround fit = VehicleFitGround(car.position, car.yaw, wheels, heights,
                                         car.model.wheelbase, car.model.rearOffset);
    return (HCarGround){fit.pose, fit.travel};
}

// MARK: - Character visibility

typedef struct {
    float dt;
    simd_float4 planes[6];
    float sunSlope[6];
} HCharacterFrame;

static HCharacterFrame CharacterFrame(simd_float4x4 pose, float verticalFOV, CGSize viewport, simd_float3 sun, float dt) {
    HCharacterFrame frame = {.dt=dt};
    // Startup and non-display queries have no viewport. Zero planes keep all candidates.
    if (viewport.width <= 0 || viewport.height <= 0) return frame;
    float tangent = tanf(verticalFOV * (float)M_PI / 360);
    float aspect = viewport.width / viewport.height;
    float y = tangent;
    float x = y * aspect;
    simd_float4 local[] = {{1,0,-x,0},{-1,0,-x,0},{0,1,-y,0},{0,-1,-y,0},
                           {0,0,-1,-.1f},{0,0,1,900.f}};
    simd_float4x4 toWorld = simd_transpose(simd_inverse(pose));
    for (int i=0; i<6; i++) {
        simd_float4 plane = simd_mul(toWorld,local[i]);
        frame.planes[i] = plane / simd_length(plane.xyz);
        frame.sunSlope[i] = simd_dot(frame.planes[i].xyz,sun);
    }
    return frame;
}

static BOOL CharacterContributes(const HCharacterFrame *frame, simd_float3 anchor, float height) {
    // A height-radius sphere includes extended limbs, seated poses and the
    // space above the head during a jump. Never depend on the last posed mesh.
    simd_float3 center = anchor + (simd_float3){0,height*.5f,0};
    // Clip the swept sphere along the sunlight against all six planes.
    // t=0 is the body, t>0 a possible shadow on any receiver, including stairs.
    float enter = 0, leave = INFINITY;
    for (int i=0; i<6; i++) {
        simd_float4 plane = frame->planes[i];
        float inside = simd_dot(plane.xyz,center) + plane.w + height;
        float slope = frame->sunSlope[i];
        if (inside < 0) {
            if (slope <= 0) return NO;
            enter = fmaxf(enter,-inside/slope);
        } else if (slope < 0) leave = fminf(leave,-inside/slope);
        if (enter > leave) return NO;
    }
    return YES;
}

// MARK: - Character presentation

static float LinearChannel(float c) {
    return c<=.04045f ? c/12.92f : powf((c+.055f)/1.055f,2.4f);
}
static simd_float4 ActorTint(uint32_t rgb,float opacity) {
    static float linear[256];
    static dispatch_once_t once;
    dispatch_once(&once,^{for (int i=0;i<256;i++) linear[i]=LinearChannel(i/255.f);});
    return (simd_float4){linear[(rgb>>16)&255],linear[(rgb>>8)&255],linear[rgb&255],opacity};
}

@interface HPersonView : NSObject
@property(nonatomic,readonly) simd_float4x4 anchor;
@property(nonatomic,readonly) BOOL hidden;
- (void)submit:(LCActorBatch *)batch shadows:(LCActorVolumes *)shadows;
@property(nonatomic, readonly) SCNNode *root;
@property(nonatomic, readonly) int footContacts;
@property(nonatomic, readonly) BOOL hasRig;
- (NSDictionary *)animationReceipt;
- (instancetype)initWithActor:(HPerson *)actor characters:(id<HCharacterVisualSource>)characters native:(BOOL)native;
- (instancetype)initWithIdentity:(NSString *)identity appearance:(NSString *)appearance characters:(id<HCharacterVisualSource>)characters native:(BOOL)native;
- (instancetype)initWithIdentity:(NSString *)identity appearance:(NSString *)appearance clothVariant:(NSUInteger)variant presented:(BOOL)presented characters:(id<HCharacterVisualSource>)characters native:(BOOL)native;
- (void)seatIn:(simd_float4x4)body seat:(simd_float3)seat take:(NSString *)take frame:(const HCharacterFrame *)frame;
- (void)driveIn:(simd_float4x4)body pose:(HCarPose *)driver model:(HCarModel *)model frame:(const HCharacterFrame *)frame;
- (void)apply:(HPerson *)actor at:(const simd_float3 *)point frame:(const HCharacterFrame *)frame;
- (void)prepareRig:(BOOL)prepare;
@end

@implementation HPersonView {
    id<HCharacterVisual> _visual;
    NSString *_identity;
    BOOL _isPlayer, _lastOnFoot;
    __weak HPerson *_lastActor;
    simd_float2 _lastPosition;
    double _lastDistance;
    float _lastAnimationSpeed, _height;
    NSString *_requestedSemantic;
}
- (instancetype)initWithActor:(HPerson *)actor characters:(id<HCharacterVisualSource>)characters native:(BOOL)native {
    self = [self initWithIdentity:actor.identifier appearance:actor.appearance clothVariant:actor.clothVariant presented:[actor.identifier isEqual:@"player"] characters:characters native:native];
    return self;
}

- (instancetype)initWithIdentity:(NSString *)identity appearance:(NSString *)appearance characters:(id<HCharacterVisualSource>)characters native:(BOOL)native {
    return [self initWithIdentity:identity appearance:appearance clothVariant:0 presented:YES characters:characters native:native];
}

- (instancetype)initWithIdentity:(NSString *)identity appearance:(NSString *)appearance clothVariant:(NSUInteger)variant presented:(BOOL)presented characters:(id<HCharacterVisualSource>)characters native:(BOOL)native {
    if ((self = [super init])) {
        if (!native) _root = [SCNNode node];
        _anchor=matrix_identity_float4x4;
        _identity=identity.copy;_isPlayer=[identity isEqual:@"player"];
        _visual=native ? [characters directCharacterWithIdentity:identity appearance:appearance clothVariant:variant presented:presented] :
            [characters characterWithIdentity:identity appearance:appearance clothVariant:variant presented:presented];
        if(!_visual) return nil;
        _height = _visual.presentationHeight;
        if (_visual.node) [_root addChildNode:_visual.node];
        _root.name = [@"Harbor:pedestrian:" stringByAppendingString:identity];
    }
    return self;
}

- (BOOL)hasRig { return _root ? _visual.node != nil : _visual.directDrawData != nil; }

- (void)prepareRig:(BOOL)prepare {
    if (prepare && !self.hasRig) {
        @autoreleasepool {
            if ([_visual resumePresentation]) [_root addChildNode:_visual.node];
        }
    } else if (!prepare && !_isPlayer && self.hasRig) {
        @autoreleasepool { [_visual suspendPresentation]; }
    }
}

- (void)present:(HCharacterAction)action eligible:(BOOL)eligible frame:(const HCharacterFrame *)frame {
    BOOL draw = eligible && CharacterContributes(frame,_anchor.columns[3].xyz,_height);
    if (draw) [self prepareRig:YES];
    _requestedSemantic=HCharacterActionSemantic(action);
    // Hidden actors still consume this exact action, distance and time once.
    if (_root) {
        HCharacterPresentAction(_visual,_root,action,_identity,_isPlayer,draw,frame->dt);
        _hidden=_root.hidden;
    } else {
        [_visual setVisible:draw];
        BOOL applied=[_visual playAction:action identity:_identity player:_isPlayer deltaTime:frame->dt];
        _hidden=!draw || !applied || !self.hasRig;
        if (draw && !applied) [_visual setVisible:NO];
    }
}

- (void)seatIn:(simd_float4x4)body seat:(simd_float3)seat take:(NSString *)take frame:(const HCharacterFrame *)frame {
    simd_float4x4 anchor=matrix_identity_float4x4;
    anchor.columns[3]=(simd_float4){seat.x,seat.y,seat.z,1};
    _anchor=simd_mul(body,anchor);
    _root.simdTransform=_anchor;
    _lastOnFoot=NO;
    [self present:HCharacterActionForTake(take,1) eligible:YES frame:frame];
}

- (void)driveIn:(simd_float4x4)body pose:(HCarPose *)driver model:(HCarModel *)model frame:(const HCharacterFrame *)frame {
    HCharacterAction action=HCharacterActionForVehiclePose(driver,model);
    if(action.anchor==HCharacterAnchorSeat) {
        HCarSample sample=driver.sample;
        [self seatIn:body seat:(simd_float3){sample.offset.x,sample.lift,sample.offset.y}
                 take:HCharacterActionSemantic(action) frame:frame];
        return;
    }
    float facing = driver.side == HCarSideLeft ? M_PI_2 : -M_PI_2;
    simd_float4x4 anchor = simd_matrix4x4(simd_quaternion(-facing, (simd_float3){0,1,0}));
    HCarSample sample = driver.sample;
    anchor.columns[3] = (simd_float4){sample.offset.x, sample.lift, sample.offset.y, 1};
    _anchor=simd_mul(body,anchor);
    _root.simdTransform=_anchor;
    _lastOnFoot=NO;
    [self present:action eligible:YES frame:frame];
}

- (int)footContacts {return _visual.footContacts;}
- (NSDictionary *)animationReceipt {
    NSMutableDictionary *receipt=[[_visual animationReceipt] mutableCopy];
    receipt[@"identity"]=_identity;
    receipt[@"travelMetres"]=@(_lastDistance);
    receipt[@"animationSpeedMps"]=@(_lastAnimationSpeed);
    receipt[@"requestedSemantic"]=_requestedSemantic?:receipt[@"semantic"]?:@"";
    simd_float4x4 transform=_anchor;
    receipt[@"rootTransform"]=[NSData dataWithBytes:&transform length:sizeof(transform)];
    receipt[@"scale"]=@(_root ? _visual.node.simdScale.x : _visual.directDrawData.scale);
    receipt[@"height"]=@(_height);
    return receipt;
}
- (void)apply:(HPerson *)actor at:(const simd_float3 *)point frame:(const HCharacterFrame *)frame {
    float dt=frame->dt;
    if (point) {
        simd_float3 grounded=*point;if(actor.benchProgress&&actor.benchFloor)grounded.y=actor.benchFloor.floatValue;
        _anchor=simd_matrix4x4(simd_quaternion(-actor.yaw,(simd_float3){0,1,0}));
        _anchor.columns[3]=simd_make_float4(grounded,1);
        _root.simdTransform=_anchor;
    }
    HCharacterAction action=HCharacterActionForActor(actor);
    // The total published frame can contain several physics ticks. Use the
    // actual travelled distance between consecutive logical on-foot samples,
    // not the final substep's speed multiplied over the whole render frame.
    BOOL onFoot=actor.activity==HActivityOnFoot;
    _lastDistance=(_lastActor==actor && _lastOnFoot && onFoot)?simd_distance(_lastPosition,actor.position):0;
    if((action.clock==HCharacterClockDistance || action.clock==HCharacterClockTime) &&
       _lastActor==actor && _lastOnFoot && onFoot && dt>0)
        action.speed=(float)(_lastDistance/dt);
    _lastActor=actor;_lastPosition=actor.position;_lastOnFoot=onFoot;
    _lastAnimationSpeed=action.speed;
    [self present:action eligible:point!=NULL frame:frame];
}
- (void)submit:(LCActorBatch *)batch shadows:(LCActorVolumes *)shadows {
    if (_hidden) return;
    SkeletalLocalDirectDrawData *data=_visual.directDrawData;
    if (!data) return;
    simd_float4x4 local=simd_matrix4x4(SkeletalModelFacing((simd_float2){0,-1}));
    for (int i=0;i<3;i++) local.columns[i]*=(float)data.scale;
    local.columns[3].y=data.placementY;
    simd_float4x4 transform=simd_mul(_anchor,local);
    [shadows pose:data.shadowPose transform:transform];
    if (![batch visible:_anchor.columns[3].xyz+(simd_float3){0,_height*.5f,0} radius:_height]) return;
    for (SkeletalLocalDrawElement *e in data.elements) {
        LCActorSurface surface={.tint={1,1,1,1}};
        if (!e.textured) {
            simd_float4 c=e.baseColor;
            surface.tint=(simd_float4){LinearChannel(c.x),LinearChannel(c.y),LinearChannel(c.z),c.w};
        }
        if (e.doubleSided) surface.flags|=LCActorDouble;
        if (e.alphaBlend) surface.flags|=LCActorGlass;
        if (!data.colorsAreUnorm8) surface.flags|=LCActorFloatColors;
        [batch submit:data.staticVertexData skin:data.vertexBuffer indices:e.indices range:NSMakeRange(0,e.indexCount)
            transform:transform surface:surface maps:(LCActorMaps){.diffuse=e.textured?e.textureContents:nil} receiver:LCShadowPerson];
    }
}
@end

@interface HVehicleView : NSObject
@property(nonatomic,readonly) HVehicleMetalState *metalState;
@property(nonatomic,readonly) simd_float4x4 chassis;
@property(nonatomic,readonly) BOOL distant;
@property(nonatomic) BOOL powered;
@property(nonatomic) HVehiclePanel panel;
@property(nonatomic) float opening;
- (void)submit:(LCActorBatch *)batch shadows:(LCActorVolumes *)shadows eye:(simd_float3)eye;
@property(nonatomic, readonly) SCNNode *root;
@property(nonatomic, readonly) HVehicleMounted *mounted;
@property(nonatomic, readonly) HVehicleArt *art;
@property(nonatomic, readonly) HCarModel *model;
@property(nonatomic, readonly) simd_float4x4 bodyPose;
- (instancetype)initWithCar:(HCar *)car art:(HVehicleArt *)art native:(BOOL)native;
- (void)selectLOD:(simd_float3)eye;
- (void)apply:(HCar *)actor ride:(HCarRide *)ride city:(id<HCity>)city contact:(float)contact;
@end

@implementation HVehicleView {
    BOOL _hasContact;
    simd_float4x4 _suspension,_hubs[4];
    __weak HCar *_car;
    RenderArticulationStamp _articulation; // valid only for this mounted body and its four hubs
    simd_float2 _position;
    float _yaw, _contact;
    NSNumber *_deck;
    simd_float4 _travel;
}

- (instancetype)initWithCar:(HCar *)car art:(HVehicleArt *)art native:(BOOL)native {
    if ((self = [super init])) {
        _art = art;_model=car.model;_car=car;
        _suspension=matrix_identity_float4x4;
        if (native) {
            if (art) _metalState=[[HVehicleMetalState alloc] initWithArt:art car:car];
            for (int i=0;i<4;i++) {
                _hubs[i]=matrix_identity_float4x4;
                _hubs[i].columns[3].xyz=[art metalWheelCenter:i];
            }
            return self;
        }
        _root = [SCNNode node];
        BOOL lazy = HReviewExperiment("HARBOR_LAZY_VEHICLES") &&
                    !car.flow && !car.bus && car.civilianDriver == nil;
        if (art) _mounted = [art mountOn:_root finish:HVehicleFinishForCar(car) lazyNear:lazy];
        _articulation.restSubmitted = YES; // mountOn: installs the unloaded hubs at their model centres.
    }
    return self;
}

- (simd_float4x4)bodyPose {
    return simd_mul(_chassis,_suspension);
}

- (void)selectLOD:(simd_float3)eye {
    float squared = simd_distance_squared(eye, _chassis.columns[3].xyz);
    BOOL next = _distant ? squared > 26 * 26 : squared > 30 * 30;
    if (_mounted && !next) [_art ensureNear:_mounted];
    if (next == _distant) return;
    _distant = next;
    _mounted.near.hidden = next;
    _mounted.far.hidden = !next;
}

- (void)apply:(HCar *)actor ride:(HCarRide *)ride city:(id<HCity>)city contact:(float)contact {
    if (_mounted && actor.bus) {
        [_art setOpening:actor.bus.opening forPanel:HVehiclePanelFrontRight on:_mounted];
        [_art setTransitDisplay:actor.bus on:_mounted];
    }
    NSNumber *deck = actor.travelHeight;
    if (!_hasContact || _contact != contact || !simd_equal(_position, actor.position) || _yaw != actor.yaw ||
        (_deck != deck && ![_deck isEqualToNumber:deck])) {
        HCarGround ground = HFitCarGround(actor, _art.wheelWidth, contact, ^float(simd_float2 point) {
            return [city surface:point from:deck];
        });
        _chassis=ground.pose;
        _root.simdTransform = ground.pose;
        // Moving the root alone leaves all four local wheel transforms valid.
        if (!simd_equal(_travel, ground.travel)) RenderArticulationInvalidate(&_articulation);
        _travel = ground.travel;
        _contact = contact;
        _position = actor.position;
        _yaw = actor.yaw;
        _deck = deck;
        _hasContact = YES;
    }
    if (!_art || !RenderArticulationNeedsSubmission(&_articulation, ride != nil)) return;
    simd_float4x4 body = ride ? ride.body : matrix_identity_float4x4;
    if (ride && contact < 1) {
        simd_quatf tilt = simd_slerp(simd_quaternion(0.f,0.f,0.f,1.f), simd_quaternion(body), contact);
        simd_float3 offset = body.columns[3].xyz * contact;
        body = simd_matrix4x4(tilt);
        body.columns[3].xyz = offset;
    }
    _suspension=body;
    _mounted.near.simdTransform = body;
    _mounted.far.simdTransform = body;
    _mounted.transitSigns.simdTransform = body;
    for (unsigned i=0;i<4;i++) {
        simd_float4x4 hub = ride ? [ride wheel:i] : matrix_identity_float4x4;
        if (contact < 1 || !ride) {
            simd_float3 rest = [actor.model center:(int)i];
            hub.columns[3].xyz = ride ? simd_mix(rest, hub.columns[3].xyz, contact) : rest;
        }
        hub.columns[3].y += self->_travel[i];
        _hubs[i]=hub;
        _mounted.wheels[i].simdTransform = hub;
    }
}

// Map authored material semantics once per span. The batch combines identical
// opaque geometry and texture bindings across differently painted vehicles.
static void SubmitPart(LCActorBatch *batch,HVehicleArt *art,HVehicleMetalPart *part,
                       NSData *vertices,NSData *indices,NSRange range,simd_float4x4 transform,
                       HVehicleMetalMaterial m,id texture,id detail,id sign,BOOL powered,float opacity) {
    HVehicleMetalSurface kind=part.surface;
    LCActorSurface surface={.tint=ActorTint(m.color,m.alpha*opacity),.emission=ActorTint(m.emission,1),
        .params={LinearChannel(m.specular),m.gloss,m.reflection,0},.panel=m.panelData,.flags=LCActorSkyVisibility};
    LCActorMaps maps={.diffuse=texture,.environment=m.reflection?art.metalReflectionFaces:nil,.detail=detail,.badge=sign};
    if (m.doubleSided) surface.flags|=LCActorDouble;
    if (opacity<1 || kind==HVehicleMetalWindow) surface.flags|=LCActorGlass;
    if (powered) surface.flags|=LCActorPowered;
    switch (kind) {
        case HVehicleMetalBody:
            if (detail) surface.flags|=LCActorDetail;
            if (sign) surface.flags|=LCActorBadge;
            if (m.panelData.columns[3].w>0) {
                maps.wear=art.metalRoad;
                surface.flags|=LCActorWear;
            }
            maps.shade=art.metalShade;
            if (maps.shade) surface.flags|=LCActorShade;
            // fall through
        case HVehicleMetalIvory: surface.flags|=LCActorPaint|LCActorExposure;break;
        case HVehicleMetalFascia: surface.flags|=LCActorFrontLamp|LCActorExposure;break;
        case HVehicleMetalTail: surface.flags|=LCActorRearLamp|LCActorExposure;break;
        case HVehicleMetalChrome: surface.flags|=LCActorChrome;break;
        case HVehicleMetalTransit: surface.flags|=LCActorUnlit;break;
        default: break;
    }
    [batch submit:vertices skin:nil indices:indices range:range transform:transform surface:surface maps:maps receiver:LCShadowVehicle];
}

- (void)submit:(LCActorBatch *)batch shadows:(LCActorVolumes *)shadows eye:(simd_float3)eye {
    if (!_metalState) return;
    simd_float4x4 body=self.bodyPose;
    [shadows vehicle:_art.shadowHullPositions faces:_art.shadowHullFaces transform:body];
    simd_float3 center=body.columns[3].xyz;
    float radius=simd_length(_model.halfSize)+2.f;
    HVehicleFinish finish=_metalState.finish;
    if (![batch visible:center radius:radius]) {
        // A cropped badge can still fault in and decode the entire PNG page.
        if (finish.livery>=0 && [batch visible:center radius:radius+2.f]) {
            HVehicleMetalMaterial bodyMaterial=[_art metalMaterial:HVehicleMetalBody finish:finish trimOnly:NO];
            if (bodyMaterial.panelData.columns[0].z>0)
                [batch prefetchImage:(__bridge CGImageRef)_art.metalSigns[finish.livery]];
        }
        return;
    }
    [_metalState drawsNear:!_distant opening:_opening panel:_panel powered:_powered bus:_car.bus
        block:^(HVehicleMetalPart *part,NSData *v,NSData *ix,NSRange span,simd_float4x4 local,
                HVehicleMetalMaterial m,id texture,id detail,id sign,BOOL powered) {
            BOOL beacon=part.surface==HVehicleMetalBeaconBase || part.surface==HVehicleMetalBeaconCap;
            SubmitPart(batch,self->_art,part,v,ix,span,simd_mul(beacon?self->_chassis:body,local),
                       m,texture,detail,sign,powered,1);
        }];
    HVehicleMetalMaterial m=[_art metalMaterial:HVehicleMetalWheel finish:finish trimOnly:NO];
    id disc=_art.metalWheelImages[finish.disc];
    for (unsigned i=0;i<4;i++) {
        simd_float4x4 hub=simd_mul(_chassis,_hubs[i]);
        if ([_art metalWheelCenter:i].x<0) {hub.columns[0]*=-1;hub.columns[2]*=-1;}
        HVehicleMetalPart *wheel=simd_distance_squared(hub.columns[3].xyz,eye)<28*28?_art.metalNearWheel:_art.metalFarWheel;
        SubmitPart(batch,_art,wheel,wheel.vertices,wheel.indices,NSMakeRange(0,wheel.indices.length/2),hub,m,disc,nil,nil,NO,1);
    }
}
@end

@interface HRenderer () <LCActorSource>
@end

@implementation HRenderer {
    BOOL _native,_showEnvelope;
    simd_float3 _envelopePoint;
    id<HCharacterVisualSource> _characters;
    id<HCityPresentation> _district;
    SCNNode *_moving;
    NSMutableData *_floorPans;
    HPersonView *_player;
    NSMutableDictionary<NSString *, HPersonView *> *_people;
    // Distant residents retain the clock and root transform without a draw node.
    NSMutableDictionary<NSString *, HPersonView *> *_offscreenPeople;
    NSMutableDictionary<NSString *, HPersonView *> *_occupants;
    NSMutableDictionary<NSString *, HVehicleView *> *_vehicles;
    HVehicleArtLibrary *_vehicleArt;
    HPanelDebris *_debris;
    __weak HVehicleView *_openDoor;
    HVehiclePanel _openPanel;
    HGuidance *_guidance;
    float _cameraBoomScale;
    SCNNode *_exchangeEnvelope;
    NSMutableArray<SCNNode *> *_headlights;
}

- (instancetype)initWithWorld:(HWorld *)world scene:(SCNScene *)scene camera:(SCNNode *)camera
                       parent:(SCNNode *)parent worldScene:(WorldScene *)worldScene {
    NSError *error=nil;
    HCharacterVisualLibrary *characters=[[HCharacterVisualLibrary alloc]initWithError:&error];
    if (!characters) { NSLog(@"Harbor District: %@",error.localizedDescription); return nil; }
    return [self initWithWorld:world scene:scene camera:camera parent:parent worldScene:worldScene characters:characters];
}
- (instancetype)initWithWorld:(HWorld *)world scene:(SCNScene *)scene camera:(SCNNode *)camera
                       parent:(SCNNode *)parent worldScene:(WorldScene *)worldScene characters:(id<HCharacterVisualSource>)characters {
    if (!characters) return nil;
    if ((self = [super init])) {
        _characters=characters;
        if (worldScene.commandQueue && ![_characters prepareForCommandQueue:worldScene.commandQueue]) return nil;
        _scene = scene;
        _camera = camera;
        _cameraBoomScale = 1;
        _native=worldScene.supportsWorldPass;
        if (!_native) _moving = [SCNNode node];
        _player = [[HPersonView alloc] initWithActor:world.player characters:_characters native:_native];
        if(!_player) return nil;
        _people = [NSMutableDictionary dictionary];
        _offscreenPeople=[NSMutableDictionary dictionary];
        _occupants = [NSMutableDictionary dictionary];
        _vehicles = [NSMutableDictionary dictionary];
        _vehicleArt = HReviewSkip(HReviewCars) ? nil : [HVehicleArtLibrary new];
        _debris = [HPanelDebris new];
        _district = HCityPresentationCreate(world.city, scene, parent, worldScene, world.gates);
        if (!_district) return nil;
        if (_native) {
            [_district setActorSource:self];
            _guidance=[[HGuidance alloc] initWithMetal];
        } else _guidance = [[HGuidance alloc] initWithCamera:camera parent:_moving];
        [parent addChildNode:_moving];
        [_moving addChildNode:_player.root];
        // The first update mounts only visible actors, just like every subsequent frame.
        [self updateWorld:world dt:0 viewport:CGSizeZero];
    }
    return self;
}

- (NSDictionary *)characterReceiptForIdentity:(NSString *)identity {
    HPersonView *view=[identity isEqual:@"player"]?_player:
        _people[identity]?:_offscreenPeople[identity]?:_occupants[identity];
    return [view animationReceipt];
}
- (int)playerFootContacts {return _player.footContacts;}
- (float)soundNight {return _district.nightLighting;}
- (void)addPerson:(HPerson *)actor {
    HPersonView *model=_offscreenPeople[actor.identifier]?:[[HPersonView alloc] initWithActor:actor characters:_characters native:_native];
    [_offscreenPeople removeObjectForKey:actor.identifier];
    if(!model)return;
    _people[actor.identifier] = model;
    [_moving addChildNode:model.root];
}

- (void)addCar:(HCar *)actor {
    HVehicleArt *art=_native ? [_vehicleArt requiredMetal:actor.model] : [_vehicleArt required:actor.model];
    HVehicleView *model=[[HVehicleView alloc] initWithCar:actor art:art native:_native];
    if (model.mounted) [model.art setDamage:actor.damage model:actor.model on:model.mounted departing:nil];
    _vehicles[actor.identifier] = model;
    [_moving addChildNode:model.root];
}

// Stateless geometric query used by survey/camera review.
- (simd_float3)followEye:(HarborCameraFrame)frame world:(HWorld *)world {
    simd_float3 boom = [_district fitCamera:frame.focus boom:frame.boom];
    return frame.focus+boom*[world.city cameraScale:frame.focus boom:boom];
}

// Gameplay camera first clips the safe boom and then eases only its
// recovery. The query stays stateless so inspection doesn't mutate it.
- (simd_float3)followEye:(HarborCameraFrame)frame world:(HWorld *)world dt:(float)dt {
    simd_float3 boom = [_district fitCamera:frame.focus boom:frame.boom];
    float allowed = [world.city cameraScale:frame.focus boom:boom];
    _cameraBoomScale = HarborCameraRecoverScale(_cameraBoomScale,allowed,dt);
    return frame.focus + boom * _cameraBoomScale;
}

- (void)updateCamera:(HWorld *)world dt:(float)dt {
    simd_float2 origin = world.player.position;
    simd_float3 forward = {sinf(world.cameraYaw), 0, -cosf(world.cameraYaw)};
    simd_float3 base = {origin.x, world.playerBase, origin.y};
    simd_float3 desired, target;
    float fov;
    if (world.photoMode) {
        _cameraBoomScale=1;
        float pitch = world.cameraPitch;
        simd_float3 direction = forward * cosf(pitch) + (simd_float3){0, sinf(pitch), 0};
        desired = base + (simd_float3){0, 1.62f, 0};
        target = desired + direction;
        fov = 53;
    } else {
        HarborCameraFrame frame = HarborFollowCameraFrame(world.followCamera, base, forward, world.cameraPitch);
        desired = [self followEye:frame world:world dt:dt];
        target = frame.target;
        fov = frame.fieldOfView;
    }
    [_guidance aimFrom:desired target:target floor:[world.city surface:desired.xz from:@(world.playerBase)] fieldOfView:fov];
}

// One reusable pair lights the road from the player's actual headlamp
// sockets. NPCs use their textured emissive lenses, never their own lights.
- (void)updateHeadlights:(HVehicleView *)vehicle night:(float)amount {
    if (_native) {
        if (!vehicle.art || amount<.005f || vehicle.art.headLamp.x<=0) {
            [_district setHeadlightSockets:NULL direction:(simd_float3){0} strength:0];
            return;
        }
        simd_float3 anchor=vehicle.art.headLamp,points[HCityHeadlightCount];
        simd_float4x4 chassis=vehicle.chassis;
        points[0]=simd_mul(chassis,(simd_float4){-anchor.x,anchor.y,anchor.z,1}).xyz;
        points[1]=simd_mul(chassis,simd_make_float4(anchor,1)).xyz;
        simd_float3 direction=simd_mul(chassis,(simd_float4){0,sinf(.105f),cosf(.105f),0}).xyz;
        [_district setHeadlightSockets:points direction:direction strength:amount];
        return;
    }
    SCNNode *root=HReviewSkip(HReviewCars) ? nil : vehicle.root;
    simd_float3 anchor=vehicle ? vehicle.art.headLamp : (simd_float3){0,0,0};
    if (!root || amount<.005f || anchor.x<=0) {
        for (SCNNode *node in _headlights) {node.light.intensity=0;node.hidden=YES;[node removeFromParentNode];}
        [_district setHeadlightSockets:NULL direction:(simd_float3){0} strength:0];
        return;
    }
    if (!_headlights) {
        _headlights=[NSMutableArray arrayWithCapacity:2];
        for (int i=0;i<HCityHeadlightCount;i++) {
            SCNNode *node=[SCNNode node];node.name=@"Harbor:player-headlight";
            SCNLight *light=node.light=[SCNLight light];light.type=SCNLightTypeSpot;light.castsShadow=NO;
            light.color=[SKColor colorWithRed:1 green:.96 blue:.83 alpha:1];
            light.spotInnerAngle=24;light.spotOuterAngle=55;
            light.attenuationStartDistance=.25f;light.attenuationEndDistance=38;light.attenuationFalloffExponent=1.2f;
            node.eulerAngles=SCNVector3Make(-.105f,0,0);
            [_headlights addObject:node];
        }
    }
    simd_float3 sockets[HCityHeadlightCount];
    for (int i=0;i<HCityHeadlightCount;i++) {
        SCNNode *node=_headlights[i];
        if (node.parentNode!=root) [root addChildNode:node];
        node.simdPosition=(simd_float3){i ? anchor.x : -anchor.x,anchor.y,anchor.z};
        node.light.intensity=850.f*amount;node.hidden=NO;
        sockets[i]=node.simdWorldPosition;
    }
    [_district setHeadlightSockets:sockets direction:-_headlights[0].simdWorldFront strength:amount];
}

typedef struct {
    __unsafe_unretained HCar *car;
    __unsafe_unretained HVehicleOccupant *occupant;
    BOOL passenger;
    float score;
} HSeatCandidate;

static int HSeatCompare(const void *a,const void *b) {
    const HSeatCandidate *x=a,*y=b;
    if(x->score<y->score)return -1;
    if(x->score>y->score)return 1;
    return (int)[x->occupant.identifier compare:y->occupant.identifier];
}

- (void)updateCivilianOccupants:(NSArray<HCar *> *)cars walkingIDs:(NSSet<NSString *> *)walkingIDs
                     exitPose:(HCarPose *)exitPose eye:(simd_float3)eye frame:(const HCharacterFrame *)frame {
    // At most this many extra skeletal rigs, regardless of the hundreds
    // of active/latent cars. A small retention advantage avoids churning a
    // mount as two nearby cars exchange order at the clipping boundary.
    const NSUInteger limit=24;
    HSeatCandidate candidates[MAX(1,2*cars.count)];
    NSUInteger count=0;
    for(HCar *car in cars) {
        float distance=simd_distance_squared(eye.xz,car.position);
        BOOL exiting=[exitPose.identifier isEqual:car.identifier];
        if(distance>27*27&&!exiting)continue;
        HVehicleOccupant *occupants[]={car.civilianDriver,car.civilianPassenger};
        for(int i=0;i<2;++i) {
            HVehicleOccupant *occupant=occupants[i];
            if(!occupant)continue;
            BOOL mounted=_occupants[occupant.identifier]!=nil;
            if(distance>(mounted?27*27:23*23)&&!exiting)continue;
            candidates[count++]=(HSeatCandidate){car,occupant,i!=0,
                exiting&&!i?-INFINITY:distance+(i?4:0)-(mounted?16:0)};
        }
    }
    qsort(candidates,count,sizeof(*candidates),HSeatCompare);
    NSMutableSet<NSString *> *selected=[NSMutableSet set];
    for(NSUInteger i=0;i<MIN(count,limit);++i) {
        HSeatCandidate c=candidates[i];
        HVehicleView *vehicle=_vehicles[c.car.identifier];
        if(!vehicle)continue;
        NSString *identifier=c.occupant.identifier;
        [selected addObject:identifier];
        HPersonView *view=_occupants[identifier];
        if(!view) {
            view=_offscreenPeople[identifier]?:[[HPersonView alloc]initWithIdentity:identifier appearance:c.occupant.appearance characters:_characters native:_native];
            [_offscreenPeople removeObjectForKey:identifier];
            if(!view)continue;
            view.root.name=[@"Harbor:civilian-occupant:" stringByAppendingString:identifier];
            _occupants[identifier]=view;
            [_moving addChildNode:view.root];
        }
        if(!c.passenger && [exitPose.identifier isEqual:c.car.identifier]) {
            [view driveIn:vehicle.bodyPose pose:exitPose model:c.car.model frame:frame];
            continue;
        }
        simd_float3 seat=c.car.model.seat;
        // The seating take is authored against the same floor-relative
        // origin as the canonical sedan; the actual model supplies lift
        // and longitudinal/lateral position.
        [view seatIn:vehicle.bodyPose seat:(simd_float3){c.passenger?-seat.x:seat.x,c.car.model.seatLift,seat.z}
                take:HVehicleTake(c.passenger?@"seat-passenger":@"seat-driver",c.car.model.seatProfile) frame:frame];
    }
    for(NSString *identifier in _occupants.allKeys) {
        if([selected containsObject:identifier])continue;
        HPersonView *view=_occupants[identifier];
        [_occupants removeObjectForKey:identifier];
        if([walkingIDs containsObject:identifier] && !_people[identifier]) {
            view.root.name=[@"Harbor:pedestrian:" stringByAppendingString:identifier];
            _people[identifier]=view; // the same rig steps onto the pavement
        } else [view.root removeFromParentNode];
    }
}

- (void)publishWorld:(HWorld *)world dt:(float)dt viewport:(CGSize)viewport cameraPose:(const simd_float4x4 *)cameraPose {
    // Publish visual changes at the end of this frame, before the next physics step.
    if (!_native) { [SCNTransaction begin]; SCNTransaction.disableActions=YES; }
    [self updateWorld:world dt:dt viewport:viewport cameraPose:cameraPose];
    if (!_native) [SCNTransaction commit];
}

- (void)updateWorld:(HWorld *)world dt:(float)dt viewport:(CGSize)viewport {
    [self updateWorld:world dt:dt viewport:viewport cameraPose:NULL];
}

- (void)updateWorld:(HWorld *)world dt:(float)dt viewport:(CGSize)viewport cameraPose:(const simd_float4x4 *)cameraPose {
    if (cameraPose) {
        _cameraBoomScale=1;
        _camera.simdTransform = *cameraPose;
    } else [self updateCamera:world dt:dt];
    _streetCamera=cameraPose ? *cameraPose : _guidance.pose;
    float fov=_camera.camera ? (float)_camera.camera.fieldOfView : _guidance.verticalFOV;
    _streetVerticalFOV=fov;
    if (_native) [_district setStreetCamera:_streetCamera verticalFOV:fov];
    simd_float3 eye=_streetCamera.columns[3].xyz;
    NSMutableArray<HPerson *> *actors = [NSMutableArray array];
    NSMutableSet<NSString *> *actorIDs = [NSMutableSet set];
    // Review omissions affect presentation only. The player, world simulation,
    // traffic and camera still advance on the same input in every run.
    NSArray<HPerson *> *population=HReviewSkip(HReviewPeople) ? nil : world.npcs;
    NSMutableDictionary<NSString *,HPerson *> *active=[NSMutableDictionary dictionaryWithCapacity:population.count];
    for (HPerson *actor in population) {
        active[actor.identifier]=actor;
        if (simd_distance_squared(eye.xz, actor.position) >= 80 * 80) continue;
        [actors addObject:actor];
        [actorIDs addObject:actor.identifier];
    }
    for (NSString *identifier in _people.allKeys) {
        if ([actorIDs containsObject:identifier]) continue;
        HPersonView *view=_people[identifier];
        [view.root removeFromParentNode];
        [view prepareRig:NO];
        if(active[identifier]) _offscreenPeople[identifier]=view;
        [_people removeObjectForKey:identifier];
    }
    NSMutableArray<HCar *> *cars = [NSMutableArray array];
    NSMutableSet<NSString *> *carIDs = [NSMutableSet set];
    // Keep a margin for the footprint of coaches and for motion before
    // entering the fog. Story and parked cars keep their simulation state.
    float limit=_district.viewDistance+20;
    NSArray<HCar *> *fleet=HReviewSkip(HReviewCars) ? nil : world.cars;
    HCar *lampDriver=world.currentCar;
    HCarModel *incoming=nil;
    float soonest=.25f;
    for (HCar *car in fleet) {
        float reach=car.flow?fminf(205,limit):limit;
        simd_float2 offset=car.position-eye.xz;
        float distance2=simd_length_squared(offset);
        if (distance2>=reach*reach && car!=lampDriver) {
            // Predict the next moving car crossing the streaming boundary.
            // Do not mount it or change its visibility until the real crossing.
            if (_native && car.flow && distance2<(reach+8)*(reach+8)) {
                float distance=sqrtf(distance2);
                float approach=-simd_dot(offset,HForward(car.yaw))*car.speed/distance;
                if (approach>0 && distance-reach<soonest*approach) {
                    soonest=(distance-reach)/approach;
                    incoming=car.model;
                }
            }
            continue;
        }
        [cars addObject:car];
        [carIDs addObject:car.identifier];
    }
    for (NSString *identifier in _vehicles.allKeys) {
        if ([carIDs containsObject:identifier]) continue;
        [_vehicles[identifier].root removeFromParentNode];
        [_vehicles removeObjectForKey:identifier];
    }
    [_debris update:dt];
    if (!_floorPans) _floorPans=[NSMutableData data];
    _floorPans.length=cars.count*sizeof(LCShadePan);
    LCShadePan *pans=_floorPans.mutableBytes;
    NSUInteger panCount=0;
    for (HCar *car in cars) {
        if (!_vehicles[car.identifier]) [self addCar:car];
        HVehicleView *vehicle = _vehicles[car.identifier];
        float contact = 1;
        if (car.patrol) {
            float distance = simd_distance(car.position, world.player.position);
            contact = 1 - simd_smoothstep((float)HCarFullContactMetres, (float)HCarLocalMetres, distance);
        }
        HCarRide *ride = contact > 0 ? [world.physics rideFor:car.identifier] : nil;
        [vehicle apply:car ride:ride city:world.city contact:contact];
        vehicle.powered=car.civilianDriver!=nil || lampDriver==car;
        if (vehicle.metalState) {
            uint32_t previous=vehicle.metalState.damage;
            if (previous!=car.damage) {
                vehicle.metalState.damage=car.damage;
                for (HVehiclePanel panel=HVehiclePanelHood;panel<=HVehiclePanelRearRight;panel++)
                    if (HVehiclePanelLevel(panel,previous)!=7 && HVehiclePanelLevel(panel,car.damage)==7)
                        [_debris launchMetalPanel:panel state:vehicle.metalState car:car chassis:vehicle.chassis];
            }
        } else if (vehicle.mounted) {
            [vehicle.art setLampPower:vehicle.powered on:vehicle.mounted];
            SCNNode *chassis=vehicle.root;
            [vehicle.art setDamage:car.damage model:car.model on:vehicle.mounted departing:^(HVehiclePanel panel, SCNNode *node) {
                [self->_debris launchPanel:panel node:node car:car chassis:chassis parent:self->_moving];
            }];
        }
        if (vehicle.art) {
            HVehicleFloorPan floor=vehicle.art.floorPan;
            pans[panCount++]=(LCShadePan){vehicle.bodyPose,floor.center,floor.extent};
        }
    }
    if (_native) [_vehicleArt prefetchMetal:incoming];
    _floorPans.length=panCount*sizeof(LCShadePan);
    [_district updateCamera:_camera viewport:viewport time:world.elapsed floorPans:_floorPans];
    HCharacterFrame frame = CharacterFrame(_streetCamera,fov,viewport,_district.shadowDirection,dt);
    for (NSString *identifier in _offscreenPeople.allKeys) {
        HPerson *actor=active[identifier];
        if(!actor) {[_offscreenPeople removeObjectForKey:identifier];continue;}
        // Visible reentry is advanced once in the normal people loop.
        if(![actorIDs containsObject:identifier])
            [_offscreenPeople[identifier] apply:actor at:NULL frame:&frame];
    }
    HCarPose *civilianExit=world.civilianExitPose;
    if (!HReviewSkip(HReviewPeople))
        [self updateCivilianOccupants:cars walkingIDs:actorIDs exitPose:civilianExit eye:eye frame:&frame];
    // The existing vehicle catalogue fits one actual front passenger seat.
    // Mission riders are real HPerson instances, rather than the lightweight
    // ambient occupancy records. Keep their existing model across boarding,
    // riding and pavement drop-off. Never stack multiple riders in one seat
    // or invent a rear-seat datum for an unsupported custom mission.
    NSMutableSet<NSString *> *passengerSeats=[NSMutableSet set];
    for(HCar *car in cars) if(car.civilianPassenger || car.bus) [passengerSeats addObject:car.identifier];
    for (HPerson *actor in actors) {
        if (!_people[actor.identifier]) [self addPerson:actor];
        HPersonView *personView=_people[actor.identifier];
        if(actor.activity==HActivityRiding && !actor.transitPilot) {
            HVehicleView *vehicle=actor.vehicleIdentifier?_vehicles[actor.vehicleIdentifier]:nil;
            BOOL visible=vehicle && simd_distance_squared(eye.xz,actor.position)<64*64;
            if(visible && ![passengerSeats containsObject:actor.vehicleIdentifier]) {
                [passengerSeats addObject:actor.vehicleIdentifier];
                simd_float3 seat=vehicle.model.seat;
                [personView seatIn:vehicle.bodyPose seat:(simd_float3){-seat.x,vehicle.model.seatLift,seat.z}
                          take:HVehicleTake(@"seat-passenger",vehicle.model.seatProfile) frame:&frame];
                continue;
            }
            // No fitted seat or the vehicle is culled. Preserve the logical
            // rider without drawing a false, overlapping seated character.
            [personView prepareRig:NO];
            [personView apply:actor at:NULL frame:&frame];
            continue;
        }
        simd_float3 point;
        BOOL visible = [actor visibleFrom:eye height:^float{
            return actor.transitHeight ? actor.transitHeight.floatValue : [world.city bed:actor.position];
        } position:&point];
        if(visible && actor.transitPilot && actor.activity==HActivityRiding) {
            HVehicleView *coach=_vehicles[actor.vehicleIdentifier];
            if(coach) {
                // Same standing resident, actual fitted bus body transform
                // and authored vestibule floor, including suspension pitch.
                simd_float4 foot=simd_mul(coach.bodyPose,(simd_float4){0,.61f,coach.model.hinge.y+.5f,1});
                point=foot.xyz;
            } else visible=NO;
        }
        // Warm rigs before the 64 m visibility boundary. A wider release
        // radius avoids repeated allocations when walking along that edge.
        // Fall back to the exact visibility result for abrupt camera moves.
        float warmRange = personView.hasRig ? 70 : 66;
        BOOL approaching = !visible && actor.activity == HActivityOnFoot &&
            simd_distance_squared(eye.xz,actor.position) < warmRange * warmRange;
        if (!visible) [personView prepareRig:approaching];
        [personView apply:actor at:visible ? &point : NULL frame:&frame];
    }
    float exchange = world.exchangePhase;
    HPersonView *ward = _people[@"ward"], *pike = _people[@"pike"];
    _showEnvelope=HExchanging(exchange) && ward && pike && !ward.hidden && !pike.hidden && !HReviewSkip(HReviewActors);
    if (_showEnvelope && _native) {
        _envelopePoint=(ward.anchor.columns[3].xyz+pike.anchor.columns[3].xyz)*.5f+(simd_float3){.12f*(exchange-4),1.26f,0};
    } else if (_showEnvelope) {
        if (!_exchangeEnvelope && !HReviewSkip(HReviewActors)) {
            _exchangeEnvelope = [SCNNode node];
            _exchangeEnvelope.geometry = [SCNBox boxWithWidth:.27 height:.15 length:.024 chamferRadius:.008];
            _exchangeEnvelope.geometry.firstMaterial.diffuse.contents = [SKColor colorWithRed:1 green:.78 blue:.36 alpha:1];
            [_moving addChildNode:_exchangeEnvelope];
        }
        simd_float3 a = ward.root.simdPosition, b = pike.root.simdPosition;
        _exchangeEnvelope.simdPosition = (a + b) * 0.5f + (simd_float3){.12f*(exchange-4), 1.26f, 0};
        _exchangeEnvelope.hidden = NO;
    } else {
        _exchangeEnvelope.hidden = YES;
    }
    HCarPose *driver = world.driverPose;
    HCarPose *doorPose=civilianExit ?: driver;
    float opening = doorPose ? doorPose.sample.opening : 0;
    HVehicleView *door = opening > 0 ? _vehicles[doorPose.identifier] : nil;
    HVehiclePanel panel = doorPose.side == HCarSideLeft ? HVehiclePanelFrontLeft : HVehiclePanelFrontRight;
    HVehicleView *previous = _openDoor;
    if (previous && previous.art && (door != previous || panel != _openPanel)) {
        previous.opening=0;
        if (previous.mounted) [previous.art setOpening:0 forPanel:_openPanel on:previous.mounted];
    }
    _openDoor = door;
    _openPanel = panel;
    door.panel=panel; door.opening=opening;
    if(door.mounted) [door.art setOpening:opening forPanel:panel on:door.mounted];

    HVehicleView *driverVehicle = driver ? _vehicles[driver.identifier] : nil;
    if (driverVehicle) {
        [_player driveIn:driverVehicle.bodyPose pose:driver model:driverVehicle.model frame:&frame];
    } else {
        simd_float3 point;
        BOOL visible = !world.photoMode && [world.player visibleFrom:eye height:^float{
            return world.playerBase;
        } position:&point];
        [_player apply:world.player at:visible ? &point : NULL frame:&frame];
    }
    simd_float3 actorPoint = {0}, zonePoint = {0};
    BOOL hasActor = NO;
    NSValue *zone = world.photoMode ? nil : world.targetZone;
    if (!world.photoMode && world.targetID) {
        for (HPerson *actor in world.npcs) {
            if (actor.activity != HActivityOnFoot || ![actor.identifier isEqualToString:world.targetID]) continue;
            simd_float2 p = actor.position;
            actorPoint = (simd_float3){p.x, [world.city bed:p], p.y};
            hasActor = YES;
            break;
        }
    }
    if (zone) {
        simd_float2 p=HVec(zone);float level=world.targetZoneLevel;
        if(isfinite(level))zonePoint=(simd_float3){p.x,level,p.y};
        else zone=nil;
    }
    [_guidance updateMarkers:dt actor:actorPoint hasActor:hasActor zone:zonePoint hasZone:zone != nil];
    float night=_district.nightLighting;
    if (!_native) [_vehicleArt applyNightLighting:night];
    HCar *current=world.currentCar;
    [self updateHeadlights:current ? _vehicles[current.identifier] : nil night:night];
    for (HVehicleView *vehicle in _vehicles.allValues) [vehicle selectLOD:eye];
    [_characters commitSkinning];
}

- (void)submitActors:(LCActorBatch *)batch shadows:(LCActorVolumes *)shadows {
    simd_float3 eye=_streetCamera.columns[3].xyz;
    for (NSString *key in _vehicles) [_vehicles[key] submit:batch shadows:shadows eye:eye];
    [_player submit:batch shadows:shadows];
    for (NSString *key in _people) [_people[key] submit:batch shadows:shadows];
    for (NSString *key in _occupants) [_occupants[key] submit:batch shadows:shadows];
    [_debris enumerateMetal:^(HVehicleMetalState *state,HVehiclePanel panel,simd_float4x4 pose,float opacity) {
        [state drawDetachedPanel:panel block:^(HVehicleMetalPart *part,NSData *v,NSData *ix,NSRange span,
            simd_float4x4 local,HVehicleMetalMaterial m,id texture,id detail,id sign,BOOL powered) {
            SubmitPart(batch,state.art,part,v,ix,span,simd_mul(pose,local),m,texture,detail,sign,powered,opacity);
        }];
    }];
    [_guidance submitMarkers:batch envelope:_showEnvelope?&_envelopePoint:NULL];
}
@end
