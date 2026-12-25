#import "Harbor.h"
#import "HCityResponse.h"
#import "HResponseRoster.h"
#import "HServiceDock.h"
#import "HDelivery.h"
#import <TargetConditionals.h>
#import <stdio.h>
#if TARGET_OS_OSX
// Isolated hosted route QA only, disabled unless the one diagnostic host
// explicitly enables a single tick. Never changes controls, actors or paths.
static BOOL HPRouteTraceActive=NO;
void HPRouteTraceSnapshot(BOOL active) {HPRouteTraceActive=active;}
BOOL HPRouteTraceAtSite(simd_float2 point,float radius) {
    // Host QA trace site only; no simulation decisions use this predicate.
    return HPRouteTraceActive&&simd_distance_squared(point,(simd_float2){651.9f,-732.9f})<radius*radius;
}
static void HPRouteTraceCar(HCar *c,HTrafficSnapshot near,HCarControls out,NSNumber *signal,NSNumber *approach,float time) {
    simd_float2 f=HForward(c.yaw),r={-f.y,f.x};float front=fmaxf(2.4f,c.model.halfSize.y);
    printf("ACTUAL_CAR_CONTROL t=%.3f id=%s xy=(%.3f,%.3f) yaw=%.4f speed=%.3f flow=%ld next=%ld signal=%.4f approach=%.4f drive=%.4f brake=%.4f clearance=%.4f dwell=%.3f half=(%.3f,%.3f)\n",
       time,c.identifier.UTF8String?: "-",c.position.x,c.position.y,c.yaw,c.speed,(long)(c.flow?c.flow.integerValue:-1),(long)c.patrol.next,signal?signal.floatValue:INFINITY,approach?approach.floatValue:INFINITY,out.drive,out.brake,out.clearance,c.patrol.dwellUntil,c.model.halfSize.x,c.model.halfSize.y);
    // Inspect the exact graded nearby snapshot passed to the production
    // controller, not an assumed or differently timed set of actor positions.
    for(NSUInteger i=0;i<near.walkerCount;++i){
        simd_float2 p=near.walkers[i],v=p-c.position;
        float forward=simd_dot(v,f),across=fabsf(simd_dot(v,r)),dist=simd_length(v);
        if(forward>0 && across<c.model.halfSize.x+.65f && dist<=front+1.6f)
            printf("ACTUAL_CAR_WALKER_INPUT t=%.3f car=%s xy=(%.3f,%.3f) forward=%.4f lateral=%.4f distance=%.4f stopGap=%.4f\n",time,c.identifier.UTF8String?:"-",p.x,p.y,forward,across,dist,front+1.4f);
    }
    for(NSUInteger i=0;i<near.carCount;++i){
        HCarObstacle other=near.cars[i];if(other.car==c)continue;
        simd_float2 v=other.position-c.position;float forward=simd_dot(v,f),across=fabsf(simd_dot(v,r));
        float width=c.model.halfSize.x+(c.patrol.flow ? .2f : .7f)+other.halfSize.x;
        float gap=c.model.halfSize.y+other.halfSize.y+.9f;
        if(forward>0 && across<width && simd_length(v)<=gap+.5f)
            printf("ACTUAL_CAR_BODY_INPUT t=%.3f car=%s other=%s xy=(%.3f,%.3f) forward=%.4f lateral=%.4f distance=%.4f stopGap=%.4f\n",time,c.identifier.UTF8String?:"-",other.car.identifier.UTF8String?:"-",other.position.x,other.position.y,forward,across,simd_length(v),gap);
    }
}
#endif


// Occupation of a real unsignalized local crossing (including only its
// certified curb approaches when the current trip actually enters it).
// A nearby unrelated sidewalk visitor must never become a traffic signal.
static float HZebraSegmentDistance(simd_float2 p,simd_float2 a,simd_float2 b) {
    simd_float2 v=b-a;
    float t=HClamp(simd_dot(p-a,v)/fmaxf(.0001f,simd_length_squared(v)),0,1);
    return simd_distance(p,a+v*t);
}
static BOOL HZebraPathIntends(LCLocalZebraCrossing *cross,HPatrol *path,simd_float2 p,
                                BOOL reverse,float distance,float maxOffset) {
    // Exact upcoming crossing waypoints, never merely a person facing a road.
    simd_float2 prior=p;float walk=0;
    for(NSUInteger i=path.next;i<path.route.count;i++){
        simd_float2 q=HVec(path.route[i]),v=q-prior,z=q-cross.first;
        float len=simd_length(v);walk+=len;
        if(walk>distance)break;
        float x=simd_dot(z,cross.direction),offset=fabsf(simd_dot(z,cross.normal));
        float intended=simd_dot(v,cross.direction)*(reverse?-1.f:1.f);
        if(len>.015f&&x>=cross.deckMin+.05f&&x<=cross.deckMax-.05f&&offset<maxOffset&&intended/len>.7f)return YES;
        prior=q;
    }
    return NO;
}
static BOOL HZebraPedestrianEngaged(LCLocalZebraCrossing *cross,HPerson *person,float level) {
    if(person.activity!=HActivityOnFoot||!isfinite(level)||fabsf(level-cross.level)>.5f)return NO;
    simd_float2 p=person.position,delta=p-cross.first;
    float along=simd_dot(delta,cross.direction),side=fabsf(simd_dot(delta,cross.normal));
    const float radius=.38f;
    if(along>=cross.deckMin-radius&&along<=cross.deckMax+radius&&side<=cross.paintHalfWidth+radius)return YES;
    HPatrol *path=person.patrol;
    if(!path||path.next<0||path.next>=path.route.count)return NO;
    if(cross.ground){
        // Original ground walk already extended from real painted road to
        // its two safe sidewalk endpoints. Its existing .68m legal passing
        // lanes fit inside the actual paint; a parallel sidewalk route
        // whose next points never enter it does not reserve anything.
        const float allowed=cross.paintHalfWidth-radius;
        if(along< -radius||along>cross.length+radius||side>allowed)return NO;
        BOOL reverse=along>cross.deckMax;
        float reach=reverse?along-cross.deckMax:cross.deckMin-along;
        return HZebraPathIntends(cross,path,p,reverse,fmaxf(0,reach)+2.5f+radius,allowed);
    }
    for(NSUInteger curb=0;curb<cross.curbApproaches.count;curb++){
        NSArray<NSValue *> *access=cross.curbApproaches[curb];float accessLength=0,near=INFINITY;
        for(NSUInteger i=1;i<access.count;i++){
            simd_float2 a=HVec(access[i-1]),b=HVec(access[i]);
            accessLength+=simd_distance(a,b);near=fminf(near,HZebraSegmentDistance(p,a,b));
        }
        if(near>radius+.015f)continue;
        // Preserve the verified deck sidewalk and actual centerline contract.
        if(HZebraPathIntends(cross,path,p,curb!=0,accessLength+2.5f+radius,.12f))return YES;
    }
    return NO;
}

// Use the same approach/brake/clearance contract as a normal signed stop,
// but derive an oriented physical front plane from the actual zebra paint.
// A car already through the line is not told to reverse or freeze there;
// ordinary real body/pedestrian contact rules still apply throughout.
static NSNumber *HZebraVehicleLimit(LCLocalZebraCrossing *cross,LCLocalZebraApproach *approach,
                                    HCar *car) {
    HPatrol *path=car.patrol;
    if(!path.flow||path.flow.integerValue!=approach.flow||path.serviceDock||path.next<=0||path.next>=path.route.count)return nil;
    NSInteger i=path.next-1,stop=approach.stopSegment;
    if(stop<i||stop+1>=path.route.count||simd_distance(car.position,approach.stopPoint)>45.f)return nil;
    simd_float2 a=HVec(path.route[i]),v=HVec(path.route[i+1])-a;
    float segmentLength=simd_length(v);if(segmentLength<.015f)return nil;
    simd_float2 lane=v/segmentLength;
    float at=simd_dot(car.position-a,lane),remaining=approach.stopOffset-at;
    for(NSInteger j=i;j<stop;j++){
        remaining+=simd_distance(HVec(path.route[j]),HVec(path.route[j+1]));
        if(remaining>50.f)return nil;
    }
    simd_float2 nose=HForward(car.yaw),right={-nose.y,nose.x},half=car.model.halfSize;
    float routeFront=fabsf(simd_dot(nose,lane))*half.y+fabsf(simd_dot(right,lane))*half.x;
    float gap=remaining-routeFront;
    if(gap<0||gap>=fminf(45.f,approach.sight))return nil;
    // Near the real stop line enforce the entire oriented front/corner
    // support, not Euclidean distance to the currently observed walker.
    float normalAlong=simd_dot(lane,approach.normal);
    if(remaining<half.y*2+cross.paintHalfWidth&&normalAlong>.5f){
        float front=fabsf(simd_dot(nose,approach.normal))*half.y+fabsf(simd_dot(right,approach.normal))*half.x;
        float plane=simd_dot(approach.stopPoint-car.position,approach.normal)-front;
        gap=fminf(gap,plane/normalAlong);
    }
    return @(fmaxf(0,gap-.4f));
}

static HPatrol *Route(NSArray<NSValue *> *points, float speed, NSInteger next) {
    HPatrol *path = [HPatrol new];
    path.route = points; path.speed = speed; path.next = next;
    return path;
}

// Authored levels select a real city surface, rather than asking the
// collision engine to pick whichever floor happens to be nearest the player.
static NSNumber *QuestLevel(id<HCity> city,simd_float2 point,NSDictionary *definition) {
    HQuestSurface surface;
    if(!HQuestSurfaceDecode(definition?:@{},&surface))return nil;
    if(surface.layer==HQuestGround)return [city groundSurfaceAt:point];
    NSNumber *deck=[city deckSurfaceAt:point elevation:surface.elevation tolerance:fminf(.5f,surface.tolerance)];
    // Reject a geometry layer that the current player contact model cannot
    // actually select (e.g. unsupported overlapping additional decks).
    return deck&&fabsf([city surface:point from:deck]-deck.floatValue)<.5f?deck:nil;
}

static const NSInteger FirstParkingStyle = 2;
// Fitted identity is the actual site address, never its current array
// position. Keep the existing saved style range and original public IDs.
static NSInteger FittedParkingStyle(NSUInteger address){return 50000+(NSInteger)(address%49999);}
static NSNumber *FittedParkingGenerationKey(NSUInteger address){return @(UINT64_C(0x80000000)|address);}

// Supplemental vehicles lead genuine directed through trips. An offscreen
// portion of a trip can be simulated as travel time instead of a renderable
// body, but a vehicle inside the observer's area always uses normal physics.
// A task belongs to one existing physical car. A background service round
// is not an incident response; the record never changes its meaning.
@interface HCivicDuty:NSObject
@property(nonatomic,strong) HCar *actor;
@property(nonatomic,strong) HPatrol *route;
@property(nonatomic) uint64_t eventID;
@property(nonatomic) BOOL atStop;
@end
@implementation HCivicDuty @end

@interface HThroughSlot : NSObject
@property(nonatomic) HCar *car;
@property(nonatomic) float ready;
@property(nonatomic) BOOL active;
@end
@implementation HThroughSlot
@end

// Pilot stages are not mission rides. One existing resident is retained
// while moving through an original scheduled vehicle's actual door.
typedef NS_ENUM(NSInteger,HTransitPilotPhase) { HTransitPilotNone,HTransitPilotApproach,HTransitPilotBoard,
    HTransitPilotRide,HTransitPilotExit,HTransitPilotLeave,HTransitPilotRetreat };
@interface HTransitPassengerPilot : NSObject
@property(nonatomic,strong) HPerson *person;
@property(nonatomic,strong) HCar *car;
@property(nonatomic,strong) NSArray<NSValue *> *route;
@property(nonatomic,strong) NSNumber *flow,*origin,*destination,*landingNode;
@property NSInteger boardingStop,alightingStop;
@property HTransitPilotPhase phase;
@property(nonatomic,strong) NSArray<NSValue *> *path,*approach,*leave;
@property(nonatomic,strong) NSValue *approachOrigin;
@property NSUInteger next;
@property simd_float2 lastCarPosition;
@property float lastCarYaw;
@end
@implementation HTransitPassengerPilot
@end

static const float StreamEntryNear = 252, StreamEntryFar = 425;
static const float StreamExit = 480, StreamCatchment = 84;

@interface HWorld ()
- (BOOL)transitHasFreeVestibule:(HCar *)bus;
- (BOOL)entryClear:(simd_float2)point excluding:(nullable HCar *)car;
@end

@implementation HWorld {
    NSArray<HCarModel *> *_models, *_parkedModels;
    NSArray<NSDictionary *> *_fittedParking;
    NSMutableDictionary<NSNumber *,NSNumber *> *_fittedAvailability;
    NSInteger _publicParkingCount;
    NSDictionary *_vehicleJourneys;
    HDeliveryService *_delivery;
    NSArray<HCarModel *> *_journeyModels;
    NSDictionary<NSString *,NSArray<HCarTracks *> *> *_tracks;
    NSMutableArray<HCar *> *_fleet, *_arrivals;
    NSMutableDictionary<NSString *, HThroughSlot *> *_throughSlots;
    NSArray<HThroughSlot *> *_streams;
    float _nextTrafficStream;
    NSMutableArray<HPerson *> *_people;
    HWalkNetwork *_walkNetwork;
    float _nextPedestrians;
    NSMutableData *_carObstacles, *_walkerPositions;
    BOOL _gradeTraffic, _pedestrianContact;
    NSMutableSet<NSString *> *_missionActors, *_carIDs, *_persistent;
    NSMapTable<NSDictionary *,NSNumber *> *_questLevels; // exact authored option identity → validated surface
    NSMutableDictionary<NSString *,NSNumber *> *_damage;
    NSMutableDictionary<NSNumber *,NSNumber *> *_generations;
    NSNumber *_travelHeight;
    float _walkSpeed; // commanded speed; HPerson.speed is actual displacement
    simd_float2 _populationOrigin;
    float _retry, _manualHold, _toastTicks;
    NSInteger _misses;
    HPerson *_ward, *_pike;
    HCarTransition *_civilianExit;
    HTransitPassengerPilot *_transitPassenger;
    NSUInteger _transitBoardedCount,_transitAlightedCount,_transitMatchedWaits,_transitRejectedGeometry,_transitRejectedTime;
    BOOL _transitPilotFault;
    float _nextTransitOffer;
    NSMutableDictionary<NSString *,HWalkTransitOffer *> *_transitLegs;
    NSDictionary<NSString *,NSArray<HWalkTransitOffer *> *> *_commuteLegs;
    NSArray<HCar *> *_scheduledCoaches;
    HPerson *_civilianExitActor;
    NSValue *_civilianDestination;
    simd_float2 _civilianPlannedStance;
    float _exchangeStart, _wrapAt;
    BOOL _checkpointPending,_trafficStarted;
    NSDictionary *_completedCheckpoint;
    BOOL _servicePilot;
    HCityResponseState _responseState;
    uint64_t _responseSequence;
    NSArray<NSString *> *_serviceRoles;
    NSMutableArray<HCivicDuty *> *_serviceDuties;
    uint64_t _pendingCivicEvent;double _nextCivicAttempt;HResponsePoint _pendingCivicPlace;
    NSMutableSet<NSString *> *_serviceStoryPeople,*_serviceStoryCars;
    NSUInteger _serviceContacts,_serviceUnseen,_serviceReports,_serviceDeferred,_serviceReleased;
    NSDictionary *_serviceLastReport;
    NSUInteger _serviceDockStops,_serviceDockReturns,_serviceAssignments,_serviceReportedStops,_serviceReportedReturns;
    float _nextCivicSight;
    float _nextCivicRound;
}

- (instancetype)initWithDirectory:(NSURL *)directory content:(NSData *)content error:(NSError **)error {
    return [self initWithDirectory:directory content:content deferTraffic:NO error:error];
}
- (instancetype)initWithDirectory:(NSURL *)directory content:(NSData *)content deferTraffic:(BOOL)defer error:(NSError **)error {
    if (!(self = [super init])) return nil;
    HSurvey *survey = [[HSurvey alloc] initWithDirectory:directory error:error];
    if (!survey) return nil;
    if (!content) content = [survey missions:error];
    if (!content) return nil;
    _city = survey.city; _credit = survey.credit; _gates = survey.gates;
    _pedestrianContact=[_city respondsToSelector:@selector(pedestrianStepFrom:to:height:radius:)] &&
                       [_city respondsToSelector:@selector(pedestrianSurface:from:)];
    _gradeTraffic=[_city respondsToSelector:@selector(hasGradeTraffic)] && _city.hasGradeTraffic &&
                  [_city respondsToSelector:@selector(trafficGround:)];
    if (![_city contains:survey.spawn margin:.38f]) { HInvalid(error, @"Start outside city bounds"); return nil; }
    _player = [[HPerson alloc] initWithID:@"player" position:survey.spawn yaw:survey.yaw appearance:@"player"];
    _cameraYaw = _player.yaw;
    _followCamera = HarborFollowCameraMake();
    _models = [HCarModel lineupIn:[HDataDirectory() URLByAppendingPathComponent:@"vehicles"] error:error];
    if (!_models) return nil;
    NSArray<HCarTracks *> *tracks = [HCarTracks entryTracksWithError:error];
    if (!tracks) return nil;
    NSMutableDictionary *byID = [NSMutableDictionary dictionary], *fitted = [NSMutableDictionary dictionary];
    for (HCarModel *model in _models) {
        byID[model.identifier] = model;
        fitted[model.identifier] = @[[tracks[0] fittedTo:model], [tracks[1] fittedTo:model]];
    }
    _tracks = fitted;
    NSMutableArray *parking = [NSMutableArray array];
    for (NSInteger i = 0; i < _city.parkingCount; i++) {
        NSString *name = [_city parkingModel:i];
        HCarModel *model = name ? byID[name] : _models[i%_models.count];
        if (!model) { HInvalid(error, @"Unknown parked vehicle model"); return nil; }
        [parking addObject:model];
    }
    _parkedModels = parking;
    _fittedParking=[_city respondsToSelector:@selector(fittedParking)]?[_city.fittedParking copy]:nil;
    if(_fittedParking.count>parking.count){HInvalid(error,@"Invalid supplemental parking index");return nil;}
    _publicParkingCount=parking.count-_fittedParking.count;
    _fittedAvailability=[NSMutableDictionary dictionary];
    if ([_city respondsToSelector:@selector(yardService)] && _city.yardService) {
        NSDictionary *record=_city.yardService;
        _delivery=[[HDeliveryService alloc]initWithRecord:record city:_city model:byID[record[@"model"]] error:error];
        if(!_delivery)return nil;
    }
    if ([_city respondsToSelector:@selector(vehicleTrips)]) _vehicleJourneys=_city.vehicleTrips;
    if (_vehicleJourneys) {
        NSMutableArray *local=[NSMutableArray array];
        for (NSString *name in _vehicleJourneys[@"models"]) {
            HCarModel *model=byID[name];
            if (!model || model.halfSize.x>.99f || model.halfSize.y>2.18f) {
                HInvalid(error,@"Invalid local traffic fleet"); return nil;
            }
            [local addObject:model];
        }
        _journeyModels=[local copy];
    }

    _toast = @"";
    _fleet = [NSMutableArray array]; _people = [NSMutableArray array]; _arrivals = [NSMutableArray array];
    _persistent = [NSMutableSet set]; _missionActors = [NSMutableSet set]; _carIDs = [NSMutableSet set];
    _damage = [NSMutableDictionary dictionary]; _generations = [NSMutableDictionary dictionary];
    _missions = [[HMissionLog alloc] initWithDefinitions:@[]];
    self.ambientPopulationEnabled=YES;
    if (_city.pedestrianNetwork) {
        _walkNetwork=[[HWalkNetwork alloc]initWithData:_city.pedestrianNetwork city:_city];
        if (!_walkNetwork) { HInvalid(error,@"Invalid pedestrian network");return nil; }
    }
    [self populate:YES];
    if (![self loadMissions:content allowEmpty:YES error:error]) return nil;
    if(!defer&&![self startTraffic:error])return nil;
    return self;
}
- (BOOL)startTraffic:(NSError **)error {
    if(_trafficStarted)return YES;
    [self seedTraffic];
    [self seedTrafficStream];
    [self seedLocalTraffic];
    if(![self seedBusServices:error])return NO;
    _trafficStarted=YES;
    if(_servicePilot)[self allocateServiceRoles];
    return YES;
}

- (HCarPhysics *)physics {
    if (!_physics) _physics = [HCarPhysics new];
    return _physics;
}
@synthesize physics = _physics;
- (NSArray *)cars { return _fleet; }
- (void)setCars:(NSArray *)cars {
    [self discardFixtureTransitUnlessPeople:_people cars:cars];
    _fleet = [cars mutableCopy];
    // Explicit fleets (review and authored simulation fixtures) stay exact.
    _streams=nil; _throughSlots=nil;
    // The test/authoring fleet override never inherits a live role or pass.
    for(HCar *car in _fleet)car.cityServiceRole=NO;
    _serviceRoles=nil;
    _serviceReleased+=_serviceDuties.count;[_serviceDuties removeAllObjects];_pendingCivicEvent=0;
}
- (NSArray *)npcs { return _people; }
- (void)setNpcs:(NSArray *)npcs {
    [self discardFixtureTransitUnlessPeople:npcs cars:_fleet];
    _people=[npcs mutableCopy];self.ambientPopulationEnabled=NO;
}
- (void)discardFixtureTransitUnlessPeople:(NSArray *)people cars:(NSArray *)cars {
    // Explicit authored/test roster replacement, never ordinary streaming.
    // If both pinned objects survive, finish their physical transfer; do not
    // append the old ambient roster to a deliberately replaced fixture.
    HTransitPassengerPilot *s=_transitPassenger;
    if(s&&(![people containsObject:s.person]||![cars containsObject:s.car])){
        s.person.transitPilot=NO;s.person.transitHeight=nil;s.person.transitLanding=nil;
        if(![cars containsObject:s.car]&&[people containsObject:s.person])[_people removeObjectIdenticalTo:s.person];
        _transitPassenger=nil;
    }
    _scheduledCoaches=nil;_transitLegs=nil;_commuteLegs=nil;_transitPilotFault=NO;
    self.transitPassengerPilotEnabled=NO;self.transitSchedulePilotEnabled=NO;
    [_walkNetwork updateTransitOffers:@[] time:_elapsed];
}
- (float)playerBase {
    if(_pedestrianContact&&_player.activity==HActivityOnFoot)
        return [_city pedestrianSurface:_player.position from:_travelHeight];
    return [_city surface:_player.position from:_travelHeight];
}
- (NSString *)occupiedCar { return _player.activity == HActivityDriving ? _player.vehicleIdentifier : nil; }
- (HCar *)carNamed:(NSString *)name {
    if (name) for (HCar *car in _fleet) if ([car.identifier isEqual:name]) return car;
    return nil;
}
- (HPerson *)personNamed:(NSString *)name {
    if (name) for (HPerson *p in _people) if ([p.identifier isEqual:name]) return p;
    return nil;
}
- (HCar *)currentCar { return [self carNamed:self.occupiedCar]; }
- (NSSet *)ridersInCurrentCar {
    NSString *name = self.occupiedCar;
    NSMutableSet *ids = [NSMutableSet set];
    if (name) for (HPerson *p in _people)
        if (p.activity == HActivityRiding && [name isEqual:p.vehicleIdentifier]) [ids addObject:p.identifier];
    return ids;
}
- (NSString *)targetID {
    NSDictionary *step = _missions.step;
    if (step[@"options"] && [step[@"kind"] isEqual:@"talk"]) {
        HPerson *closest = nil;
        for (NSDictionary *option in _missions.pending) {
            HPerson *p = [self personNamed:option[@"target"]];
            if (p && (!closest || simd_distance(_player.position,p.position) < simd_distance(_player.position,closest.position)))
                closest = p;
        }
        return closest.identifier;
    }
    return step[@"target"];
}
- (HCar *)missingCar {
    HPerson *rider = [self personNamed:_missions.step[@"requirePassenger"]];
    NSString *name = rider.vehicleIdentifier ?: _missions.loadedCar ?: _missions.step[@"requireCar"];
    return name && ![name isEqual:self.occupiedCar] ? [self carNamed:name] : nil;
}
- (BOOL)carClue { return _missions.step[@"search"] != nil; }
- (BOOL)movedCar {
    simd_float2 point;
    return HPoint(_missions.step[@"search"], &point) && simd_distance([self carNamed:self.targetID].position,point) > 5;
}
- (BOOL)questContactMatches:(NSDictionary *)definition {
    simd_float2 zone;HQuestSurface surface;
    if(!HPoint(definition[@"zone"],&zone)||!HQuestSurfaceDecode(definition,&surface))return NO;
    simd_float2 position=_player.position;float level=self.playerBase;
    if(surface.layer==HQuestGround){
        NSNumber *ground=[_city groundSurfaceAt:position];
        // Slope is irrelevant: compare the player's actual physical floor
        // to the local ground at the same X/Z, not the marker center height.
        return ground&&fabsf(level-ground.floatValue)<=.5f;
    }
    NSNumber *center=[_questLevels objectForKey:definition];
    if(!center||fabsf(level-center.floatValue)>surface.tolerance)return NO;
    NSNumber *deck=[_city deckSurfaceAt:position elevation:level tolerance:.35f];
    return deck&&fabsf(deck.floatValue-center.floatValue)<=surface.tolerance;
}
- (BOOL)personSharesPlayerLevel:(HPerson *)person {
    // Current on-foot people use the surveyed bed for both movement and
    // rendering. A tunnel driver cannot speak to or board a person above it.
    return person&&fabsf(self.playerBase-[_city bed:person.position])<=2.25f;
}
- (NSDictionary *)selectedQuestZone {
    NSDictionary *step=_missions.step;
    if([step[@"kind"] isEqual:@"load"])return _missions.press;
    if(step[@"options"]&&[step[@"kind"] isEqual:@"arrive"]){
        NSDictionary *best=nil;float nearest=INFINITY,base=self.playerBase;
        for(NSDictionary *option in _missions.pending){
            simd_float2 point;HPoint(option[@"zone"],&point);
            NSNumber *level=[_questLevels objectForKey:option];if(!level)continue;
            float vertical=base-level.floatValue,distance=simd_distance_squared(point,_player.position)+vertical*vertical;
            if(distance<nearest){best=option;nearest=distance;}
        }
        return best;
    }
    return step;
}
- (NSArray *)visibleGoalOptions {
    NSDictionary *step=_missions.step;NSArray *options=_missions.pending;
    simd_float2 press;
    if([step[@"kind"] isEqual:@"load"]&&HPoint(_missions.press[@"zone"],&press)&&
       simd_distance(_player.position,press)<=[step[@"radius"] floatValue]&&[self questContactMatches:_missions.press])
        options=_missions.mission[@"steps"][1][@"options"];
    return options;
}
- (NSValue *)targetZone {
    HCar *missing=self.missingCar;
    if(missing)return HBox(missing.position);
    NSDictionary *step=_missions.step;
    if(step[@"wrongZone"]){
        simd_float2 left,right;HPoint(step[@"wrongZone"],&left);HPoint(step[@"zone"],&right);
        simd_float2 midpoint=(left+right)*.5f;
        return simd_distance(_player.position,midpoint)>24?HBox(midpoint):nil;
    }
    simd_float2 point;
    return HPoint([self selectedQuestZone][@"zone"],&point)?HBox(point):nil;
}
- (float)targetZoneLevel {
    NSValue *zone=self.targetZone;if(!zone)return NAN;
    simd_float2 point=HVec(zone);HCar *missing=self.missingCar;
    if(missing)return [_city surface:point from:missing.travelHeight];
    NSDictionary *definition=[self selectedQuestZone];
    NSNumber *level=_missions.step[@"wrongZone"]?QuestLevel(_city,point,nil):[_questLevels objectForKey:definition];
    return level?level.floatValue:NAN;
}
- (NSValue *)target {
    NSValue *zone = self.targetZone;
    if (zone) return zone;
    NSString *name = self.targetID;
    HPerson *person = [self personNamed:name];
    if (person) return HBox(person.position);
    HCar *car = [self carNamed:name];
    return car && (!self.carClue || _misses >= 2 || self.movedCar) ? HBox(car.position) : nil;
}
- (NSArray *)targets {
    NSArray *options = [self visibleGoalOptions];
    // Keep colors in authored order while the world marker follows the nearest stop.
    if (!options.count || self.missingCar) {
        NSValue *primary = self.target;
        return primary ? @[primary] : @[];
    }
    NSMutableArray *points = [NSMutableArray array];
    for (NSDictionary *option in options) {
        simd_float2 p;
        if (!HPoint(option[@"zone"], &p)) p = [self personNamed:option[@"target"]].position;
        [points addObject:HBox(p)];
    }
    return points;
}
- (float)heightForVisibleTarget:(simd_float2)point {
    BOOL visible=NO;
    for(NSValue *target in self.targets)if(simd_distance_squared(HVec(target),point)<.0001f){visible=YES;break;}
    if(!visible)return NAN;
    NSValue *zone=self.targetZone;
    if(zone&&simd_distance_squared(HVec(zone),point)<.0001f)return self.targetZoneLevel;
    for(NSDictionary *option in [self visibleGoalOptions]){
        simd_float2 p;
        if(HPoint(option[@"zone"],&p)&&simd_distance_squared(p,point)<.0001f){
            NSNumber *level=[_questLevels objectForKey:option];return level?level.floatValue:NAN;
        }
    }
    HPerson *person=[self personNamed:self.targetID];HCar *car=nil;
    if(person&&simd_distance_squared(person.position,point)<.0001f)car=[self carNamed:person.vehicleIdentifier];
    else car=[self carNamed:self.targetID];
    if(car&&simd_distance_squared(car.position,point)<.01f)return [_city surface:point from:car.travelHeight];
    return [_city bed:point];
}
- (NSString *)missionPrompt {
    NSDictionary *step = _missions.step;
    if (step[@"moved"] && self.movedCar) return step[@"moved"];
    if (step[@"rejoin"] && self.missingCar && !_missions.loadedCar) return step[@"rejoin"];
    return [_missions promptAt:_elapsed];
}
- (HCarPose *)driverPose {
    HCarPose *pose = [HCarPose new];
    if (_carTransition.progress) {
        pose.identifier = _carTransition.identifier; pose.side = _carTransition.side;
        pose.direction = _carTransition.direction; pose.progress = _carTransition.progress.floatValue;
        pose.sample = _carTransition.sample;
    } else {
        HCar *car = self.currentCar;
        if (!car) return nil;
        pose.identifier = car.identifier; pose.side = HCarSideLeft; pose.direction = HCarEntry;
        pose.sample = _tracks[car.model.identifier][HCarSideLeft].seat; pose.progress = 1; pose.seated = YES;
    }
    return pose;
}

- (HCarPose *)civilianExitPose {
    if(!_civilianExit)return nil;
    HCarPose *pose=[HCarPose new];
    pose.identifier=_civilianExit.identifier;pose.side=_civilianExit.side;
    pose.direction=HCarExit;pose.progress=_civilianExit.progress.floatValue;pose.sample=_civilianExit.sample;
    return pose;
}

// MARK: - Traffic and population

- (HPatrol *)flowRoute:(NSInteger)flow next:(NSInteger)next {
    HPatrol *path=Route([_city flowPoints:flow],[_city flowSpeed:flow],next);
    path.flow=@(flow);
    if (_gradeTraffic) path.heights=[_city flowHeights:flow];
    if ([_city respondsToSelector:@selector(flowSpeedProfile:)]) path.speedProfile=[_city flowSpeedProfile:flow];
    if ([_city respondsToSelector:@selector(flowYieldScopes:)]) path.yieldScopes=[_city flowYieldScopes:flow];
    if ([_city respondsToSelector:@selector(flowYieldSegments:)]) path.yieldSegments=[_city flowYieldSegments:flow];
    return path;
}
- (void)updateRouteHeight:(HCar *)car {
    if (!car.patrol.heights) return;
    float y=[car.patrol routeHeightNear:car.position];
    // The cooked lane has already been checked against the actual deck.
    // Carry its reference height without loading every distant terrain tile.
    if (isfinite(y)) car.travelHeight=@(y);
}
- (HCar *)trafficCar:(NSInteger)flow style:(NSInteger)style start:(NSInteger)start {
    NSArray *points = [_city flowPoints:flow];
    simd_float2 pos = HVec(points[start]);
    HCar *car = [[HCar alloc] initWithID:[NSString stringWithFormat:@"through-%ld",(long)style]
        position:pos yaw:HBearing(HVec(points[start+1])-pos) style:style model:_models[style%_models.count]];
    car.patrol=[self flowRoute:flow next:start+1];
    [self updateRouteHeight:car];
    [car assignCivilianOccupants];
    if(_servicePilot&&[_serviceRoles containsObject:car.identifier])car.cityServiceRole=YES;
    car.industrialDelivery=_delivery && [car.model.identifier isEqual:@"muelle"] && car.civilianDriver!=nil;
    return car;
}

- (BOOL)available:(simd_float2)p {
    if (simd_distance(p,_player.position) <= 14) return NO;
    for (HCar *car in _fleet) if (simd_distance(car.position,p) < 8) return NO;
    for (HPerson *person in _people) if (simd_distance(person.position,p) < 4) return NO;
    return YES;
}
- (NSInteger)throughFlowCount { return [_city respondsToSelector:@selector(throughFlowCount)] ? _city.throughFlowCount : _city.flowCount; }
- (void)seedThrough:(NSInteger)flow style:(NSInteger)style start:(NSInteger)start {
    NSString *identifier=[NSString stringWithFormat:@"through-%ld",(long)style];
    if(![_persistent containsObject:identifier])[_fleet addObject:[self trafficCar:flow style:style start:start]];
}
- (void)seedTraffic {
    NSInteger style = 0;
    for (NSInteger i = 0; i < self.throughFlowCount; i++) {
        NSArray *points = [_city flowPoints:i];
        NSArray<NSNumber *> *spawns=[_city respondsToSelector:@selector(flowSpawns:)] ? [_city flowSpawns:i] : nil;
        if (spawns) {
            for (NSNumber *j in spawns) if ([self available:HVec(points[j.integerValue])])
                [self seedThrough:i style:style++ start:j.integerValue];
            continue;
        }
        float spacing = [_city flowSpacing:i], remaining = spacing*.5f;
        for (NSInteger j = 1; j < points.count; j++) {
            simd_float2 p = HVec(points[j-1]);
            remaining -= simd_distance(p,HVec(points[j]));
            if (remaining > 0) continue;
            if ([self available:p]) [self seedThrough:i style:style++ start:j-1];
            remaining += spacing;
        }
    }
}
- (BOOL)seedBusServices:(NSError **)error {
    if (![_city respondsToSelector:@selector(busServices)] || !_city.busServices.count) return YES;
    NSArray<HCarModel *> *models=[HCarModel busesIn:[HDataDirectory() URLByAppendingPathComponent:@"vehicles"] error:error];
    if (!models) return NO;
    NSDictionary *byID=[NSDictionary dictionaryWithObjects:models forKeys:[models valueForKey:@"identifier"]];
    for (NSDictionary *row in _city.busServices) {
        NSInteger flow=[row[@"flow"] integerValue];NSArray *points=[_city flowPoints:flow];
        NSMutableArray *signs=[NSMutableArray array];
        for (id sign in row[@"stops"]) {simd_float2 p;if (!HPoint(sign,&p)) {HInvalid(error,@"Invalid public bus stop");return NO;}[signs addObject:HBox(p)];}
        NSArray *roster=row[@"models"],*starts=row[@"starts"];
        for (NSUInteger ordinal=0;ordinal<roster.count;++ordinal) {
            HCarModel *model=byID[roster[ordinal]];
            if (!model) {HInvalid(error,@"Unknown scheduled bus model");return NO;}
            HBusRun *run=[[HBusRun alloc] initWithRoute:points signs:signs model:model error:error];
            if (!run) return NO;
            [run configureServiceNumber:row[@"id"] name:row[@"name"] city:_city];
            NSInteger preferred=[starts[ordinal] integerValue],start=-1,count=points.count-1;simd_float2 at=0;float yaw=0;
            // Try real adjacent stations, never a new artificial spawn pose.
            // All service vehicles seed once at load, after ordinary traffic.
            for (NSInteger n=0;n<count;++n) {
                NSInteger step=(n+1)/2*(n%2?1:-1),i=(preferred+step+count)%count;
                simd_float2 p=HVec(points[i]),u=simd_normalize(HVec(points[i+1])-p);
                at=p+u*model.rearOffset;yaw=HBearing(u);
                if ([self available:at]) {start=i;break;}
            }
            if (start<0) {HInvalid(error,@"No clear starting station on scheduled bus circuit");return NO;}
            HCar *car=[[HCar alloc]initWithID:[NSString stringWithFormat:@"bus-%@-%lu",row[@"id"],(unsigned long)ordinal]
                position:at yaw:yaw style:ordinal model:model];
            car.patrol=[self flowRoute:flow next:start+1];car.patrol.circuit=YES;
            car.bus=run;[run startAtIndex:start];[car assignCivilianOccupants];
            [_fleet addObject:car];
        }
    }
    return YES;
}

// These are a small additional pool, not another city-wide traffic layer.
// IDs and models survive latent travel. Base through routes, local trips,
// parking, and mission vehicles keep their original independent lifecycles.
- (void)seedTrafficStream {
    if (!_vehicleJourneys || ![_city respondsToSelector:@selector(flowSpawns:)] || !self.throughFlowCount ||
        ![_city flowSpawns:0].count) return;
    NSInteger base=0;
    for (HCar *car in _fleet) if (car.flow && !car.patrol.journeyDestination) ++base;
    NSInteger capacity=MAX(0,MIN(48,320-base));
    NSMutableArray *slots=[NSMutableArray arrayWithCapacity:capacity];
    _throughSlots=[NSMutableDictionary dictionaryWithCapacity:capacity];
    for (NSInteger i=0;i<capacity;++i) {
        NSInteger style=1000+i;
        NSString *identifier=[NSString stringWithFormat:@"through-%ld",(long)style];
        if([_persistent containsObject:identifier])continue;
        HThroughSlot *slot=[HThroughSlot new];
        slot.car=[[HCar alloc] initWithID:identifier
                                    position:(simd_float2){0,0} yaw:0 style:style model:_models[style%_models.count]];
        [slot.car assignCivilianOccupants];
        slot.car.industrialDelivery=_delivery && [slot.car.model.identifier isEqual:@"muelle"] && slot.car.civilianDriver!=nil;
        [slots addObject:slot]; _throughSlots[slot.car.identifier]=slot;
    }
    _streams=[slots copy];
}
- (void)finishStream:(HThroughSlot *)slot remaining:(float)remaining {
    // A latent car completes the rest of its real route before making
    // another trip. Allow travel + a short off-map dwell; no instant reuse.
    float seconds=remaining/fmaxf(3,slot.car.patrol.speed*.72f);
    if (remaining>0 && slot.car.patrol.speedProfile) {
        float fitted=[slot.car.patrol remainingTripTimeFrom:slot.car.position];
        if (isfinite(fitted))seconds=fitted;
    }
    slot.ready=_elapsed + seconds + 18+(slot.car.style*13)%31;
    slot.active=NO;
}
- (void)updateTrafficStream {
    if (!_streams.count || _elapsed<_nextTrafficStream) return;
    _nextTrafficStream=_elapsed+.85f;
    simd_float2 observer=_player.position;
    float observerY=_gradeTraffic ? self.playerBase : 0;
    float observerRise=_gradeTraffic ? observerY-[_city trafficGround:observer] : 0;
    NSInteger nearby=0;
    HThroughSlot *available=nil;
    for (HThroughSlot *slot in _streams) {
        HCar *car=slot.car;
        if (slot.active) {
            HPatrol *path=car.patrol;
            if(car==_delivery.owner){++nearby;continue;} // whole private gate reserved until moving handoff
            // A player-owned car is never recycled, including after parking.
            if (!path.flow || [_persistent containsObject:car.identifier] || [_carTransition.identifier isEqual:car.identifier]) continue;
            float distance=simd_distance(car.position,observer);
            if (distance<StreamExit) { ++nearby;continue; }
            // If the upcoming directed path does not return to the district,
            // retire only far outside even the follow camera's visibility.
            float length=0;BOOL returns=NO;simd_float2 previous=car.position;
            for (NSInteger i=path.next;i<path.route.count;++i) {
                simd_float2 point=HVec(path.route[i]);length+=simd_distance(previous,point);previous=point;
                if (length<800 && simd_distance(point,observer)<StreamEntryFar) { returns=YES;break; }
            }
            if (returns) { ++nearby;continue; }
            [self finishStream:slot remaining:length];
            [_fleet removeObjectIdenticalTo:car];
        } else if (!available && _elapsed>=slot.ready) available=slot;
    }
    if (!available || nearby>=30) return;
    NSInteger bestFlow=-1,bestPoint=-1;float best=-INFINITY;
    for (NSInteger flow=0;flow<self.throughFlowCount;++flow) {
        NSArray<NSValue *> *route=[_city flowPoints:flow];
        NSData *profile=_gradeTraffic ? [_city flowHeights:flow] : nil;
        const float *levels=profile.bytes;
        // Scan backwards, carrying distance along the legal route to the
        // next point in the catchment (not straight-line distance to player).
        float metres=INFINITY; NSInteger routeLoad=0;
        for (HCar *other in _fleet) if ([other.flow isEqual:@(flow)] && simd_distance(other.position,observer)<StreamExit) ++routeLoad;
        for (NSInteger i=(NSInteger)route.count-3;i>1;--i) {
            simd_float2 at=HVec(route[i]), forward=HVec(route[i+1])-at;
            float step=simd_length(forward),distance=simd_distance(at,observer);
            if (distance<StreamCatchment) {
                BOOL reachesLevel=YES;
                if (_gradeTraffic) {
                    float bed=[_city trafficGround:at],y=levels ? levels[i] : bed,rise=y-bed;
                    // A car in the tunnel below the observer is not traffic
                    // for the street above, even though its map point is near.
                    reachesLevel=fabsf(observerRise)<1.5f ? fabsf(rise)<2.25f :
                        rise*observerRise>0 && fabsf(y-observerY)<5;
                }
                if (reachesLevel) {metres=0;continue;}
            }
            metres+=step;
            if (metres>530 || distance<StreamEntryNear || distance>StreamEntryFar || step<2.8f) continue;
            forward/=step;
            if (simd_dot(forward,observer-at)<distance*.28f) continue;
            // Mount on straight lane segments with clear spacing, not inside
            // a tight turn or alongside a stopped car at a junction.
            simd_float2 before=HVec(route[i-2]),after=HVec(route[i+2]);
            if (simd_dot(simd_normalize(at-before),forward)<.985f || simd_dot(simd_normalize(after-at),forward)<.985f) continue;
            float gap=85; BOOL blocked=NO;
            for (HCar *other in _fleet) {
                simd_float2 offset=other.position-at;float d=simd_length(offset);
                if (d<8) {blocked=YES;break;}
                if (d>=fmaxf(gap,24)) continue;
                float lateral=fabsf(forward.x*offset.y-forward.y*offset.x);
                if (lateral<3 && simd_dot(HForward(other.yaw),forward)>.65f) {
                    if (d<24 && lateral<2.7f) {blocked=YES;break;}
                    gap=fminf(gap,d);
                }
            }
            if (blocked) continue;
            for (HPerson *p in _people) if (simd_distance(p.position,at)<4) {blocked=YES;break;}
            if (blocked) continue;
            float score=gap*.95f-metres*.24f-routeLoad*12;
            // Prefer a different next trip if there is another real route.
            if ([available.car.flow isEqual:@(flow)]) score-=180;
            if (score>best) {best=score;bestFlow=flow;bestPoint=i;}
        }
    }
    if (bestFlow<0) return;
    NSArray *points=[_city flowPoints:bestFlow];HCar *car=available.car;
    car.position=HVec(points[bestPoint]);car.yaw=HBearing(HVec(points[bestPoint+1])-car.position);
    car.speed=0;car.steering=0;car.travelHeight=nil;
    car.patrol=[self flowRoute:bestFlow next:bestPoint+1];[self updateRouteHeight:car];
    available.active=YES;[_fleet addObject:car];
}

// Local routes are a graph of physically connected curb bays. A car reserves
// its destination until it actually parks and chooses a new outgoing arc.
- (HPatrol *)journey:(NSDictionary *)route ordinal:(NSUInteger)ordinal {
    NSInteger index=[route[@"flow"] integerValue];
    HPatrol *path=[self flowRoute:index next:1];
    path.journeyOrigin=route[@"origin"];path.journeyDestination=route[@"destination"];
    path.journeyCount=ordinal;
    return path;
}
- (BOOL)journeyFree:(NSNumber *)destination excluding:(HCar *)car {
    NSArray *stops=_vehicleJourneys[@"destinations"];
    if (!destination || destination.integerValue>=stops.count) return NO;
    simd_float2 point;
    if (!HPoint(stops[destination.integerValue][@"point"],&point)) return NO;
    for (HCar *other in _fleet) if (other!=car &&
        ([other.patrol.journeyDestination isEqual:destination] || simd_distance(other.position,point)<4.5f)) return NO;
    return YES;
}
- (void)seedLocalTraffic {
    if (!_journeyModels.count) return;
    NSArray *routes=_vehicleJourneys[@"journeys"];
    NSMutableSet *reserved=[NSMutableSet set];
    NSInteger limit=[_vehicleJourneys[@"budget"] integerValue],style=0;
    // Spread first departures across distinct vacant bays. Some residents
    // are already underway at startup; favor verified central route segments.
    for (NSDictionary *row in routes) {
        if (style>=limit || [reserved containsObject:row[@"origin"]] || [reserved containsObject:row[@"destination"]]) continue;
        HPatrol *path=[self journey:row ordinal:0]; NSArray *points=path.route;
        NSInteger begin=0;
        if (style%3!=0) {
            float best=INFINITY;
            NSInteger phase=(points.count*(26+style*23%48))/100;
            for (NSInteger i=12;i+12<points.count;i+=4) {
                simd_float2 p=HVec(points[i]);
                float distance=fabsf((float)i-phase);
                if (distance<best && [self available:p]) { best=distance; begin=i; }
            }
        }
        simd_float2 at=HVec(points[begin]);
        if (![self available:at] || ![self journeyFree:path.journeyDestination excluding:nil]) continue;
        NSString *identifier=[NSString stringWithFormat:@"commuter-%ld",(long)style];
        if([_persistent containsObject:identifier]){++style;continue;}
        HCar *car=[[HCar alloc] initWithID:identifier position:at
                                      yaw:HBearing(HVec(points[begin+1])-at) style:style+300 model:_journeyModels[style%_journeyModels.count]];
        path.next=begin+1;car.patrol=path;[self updateRouteHeight:car];
        [car assignCivilianOccupants];
        [_fleet addObject:car];
        [reserved addObject:row[@"origin"]];[reserved addObject:row[@"destination"]];++style;
    }
}
- (void)advanceJourney:(HCar *)car {
    HPatrol *path=car.patrol;
    if (!path.dwellUntil) {
        if (path.next>=path.route.count-6 && simd_distance(car.position,HVec(path.route.lastObject))<.85f && car.speed<.35f) {
            NSArray *stops=_vehicleJourneys[@"destinations"];
            NSString *purpose=stops[path.journeyDestination.integerValue][@"purpose"];
            float pause=[purpose isEqual:@"home"] ? 27 : [purpose isEqual:@"delivery"] ? 16 : 12;
            path.dwellUntil=_elapsed+pause+(car.style*13+path.journeyCount*17)%19;
        }
        return;
    }
    if (_elapsed<path.dwellUntil) return;
    NSArray *routes=_vehicleJourneys[@"journeys"];
    NSMutableArray *choices=[NSMutableArray array];
    for (NSDictionary *row in routes) {
        if (![row[@"origin"] isEqual:path.journeyDestination] || ![self journeyFree:row[@"destination"] excluding:car]) continue;
        if (![row[@"destination"] isEqual:path.journeyOrigin]) [choices insertObject:row atIndex:0];
        else [choices addObject:row];
    }
    if (!choices.count) { path.dwellUntil=_elapsed+3;return; }
    // Prefer a new destination; only take the return arc when alternatives
    // are occupied. A short wait is real time at the parked location.
    if (choices.count>1 && [choices.lastObject[@"destination"] isEqual:path.journeyOrigin]) [choices removeLastObject];
    NSDictionary *route=choices[(car.style*7+path.journeyCount)%choices.count];
    car.patrol=[self journey:route ordinal:path.journeyCount+1];
}

- (void)advanceTraffic {
    if (!_city.flowCount) return;
    NSMutableArray *waiting = [NSMutableArray array], *departed=[NSMutableArray array];
    for (HCar *slot in _arrivals) {
        NSInteger flow = slot.flow.integerValue;
        if ((!slot.patrol.dwellUntil || _elapsed>=slot.patrol.dwellUntil) && [self available:HVec(slot.patrol.route[0])]) [_fleet addObject:[self trafficCar:flow style:slot.style start:0]];
        else [waiting addObject:slot];
    }
    for (HCar *car in _fleet) {
        HPatrol *path = car.patrol;
        if(car==_delivery.owner)continue;
        if (path.journeyDestination) { [self advanceJourney:car]; continue; }
        if (path.lastLeg && simd_distance(car.position,HVec(path.route[path.next])) < 2.5f) {
            HThroughSlot *stream=_throughSlots[car.identifier];
            if (stream) { [self finishStream:stream remaining:0];[departed addObject:car];continue; }
            [waiting addObject:car];
            if (_vehicleJourneys && self.throughFlowCount>1) {
                // They leave the world on a real road, spend time off-map,
                // and next enter on another real road. Never warp a visible car.
                NSInteger next=(path.flow.integerValue+1+car.style%(self.throughFlowCount-1))%self.throughFlowCount;
                if ([_city respondsToSelector:@selector(flowSpawns:)]) {
                    NSInteger greatest=NSIntegerMin;
                    for (NSInteger i=0;i<self.throughFlowCount;++i) {
                        if (i==path.flow.integerValue) continue;
                        NSArray *quota=[_city flowSpawns:i];
                        if (!quota.count) continue;
                        NSInteger count=0;
                        for (HCar *other in _fleet) if (other!=car && !_throughSlots[other.identifier] && [other.flow isEqual:@(i)]) ++count;
                        for (HCar *other in _arrivals) if ([other.flow isEqual:@(i)]) ++count;
                        NSInteger deficit=(NSInteger)quota.count-count;
                        if (deficit>greatest) { greatest=deficit;next=i; }
                    }
                }
                HPatrol *returnPath=[self flowRoute:next next:1];
                returnPath.dwellUntil=_elapsed+18+(car.style*13)%31;
                car.patrol=returnPath;
            }
        }
    }
    if (waiting.count) [_fleet removeObjectsInArray:waiting];
    _arrivals = waiting;
    if (departed.count) [_fleet removeObjectsInArray:departed];
    [self updateTrafficStream];
    if(_delivery && !_delivery.owner)for(HCar *car in _fleet){
        if(!car.industrialDelivery || ![car.flow isEqual:@(_delivery.sourceFlow)] || [_persistent containsObject:car.identifier] || [_carIDs containsObject:car.identifier] || [_carTransition.identifier isEqual:car.identifier] || [_civilianExit.identifier isEqual:car.identifier])continue;
        if(car.patrol.next<_delivery.sourceBegin || car.patrol.next>_delivery.sourceBegin+1)continue;
        if([_delivery consider:car city:_city path:[self flowRoute:_delivery.flow next:1] time:_elapsed])break;
    }
}

- (void)populate:(BOOL)initial {
    simd_float2 here = _populationOrigin = _player.position;
    for (NSInteger i = (NSInteger)_people.count-1; self.ambientPopulationEnabled && i >= 0; i--) {
        HPerson *p = _people[i];
        if (!p.agenda && p != _ward && p != _pike && ![_missionActors containsObject:p.identifier] && simd_distance(p.position,here) > 220)
            [_people removeObjectAtIndex:i];
    }
    for (NSInteger i = (NSInteger)_fleet.count-1; i >= 0; i--) {
        HCar *car = _fleet[i];
        if (car.flow || [_persistent containsObject:car.identifier] || simd_distance(car.position,here) <= 205) continue;
        if (car.damage) _damage[car.identifier] = @(car.damage);
        [_fleet removeObjectAtIndex:i];
    }
    NSArray *cast = HCivilianCast();
    for (NSInteger i = 0; self.ambientPopulationEnabled && i < _city.walkCount; i++) {
        if (_walkNetwork && ![_walkNetwork.reservedWalks containsIndex:i]) continue;
        NSArray *points = [_city walkPoints:i];
        id<HSignal> cycle = [_city crossing:i];
        NSInteger start = cycle ? (i%2)*(points.count/2) : i%points.count;
        simd_float2 pos = HVec(points[start]);
        if (simd_distance(here,pos) >= 160) continue;
        NSString *name = [NSString stringWithFormat:@"walker-%ld",(long)i];
        if ([self personNamed:name]) continue;
        HPerson *walker = [[HPerson alloc] initWithID:name position:pos yaw:0 appearance:cast[i%cast.count]];
        HPatrol *path = Route(points,1.25f+(i%4)*.17f,(start+1)%points.count);
        path.crossing = cycle; path.waiting = cycle != nil;
        [walker startPatrol:path];
        [_people addObject:walker];
    }
    // A cached public route table says nothing about the time of its live forecasts.
    // Publish ordinary dated offers before this neighborhood assigns new trips.
    if(self.ambientPopulationEnabled && self.transitSchedulePilotEnabled && _trafficStarted) [self refreshTransitOffers];
    if(self.ambientPopulationEnabled)[_walkNetwork populate:_people near:here initial:initial time:_elapsed];
    _nextPedestrians=_elapsed+3.0f;
    [self populateParking:initial];
}

- (NSDictionary *)fittedParkingAt:(NSInteger)i {
    return i>=_publicParkingCount&&i<_parkedModels.count?_fittedParking[i-_publicParkingCount]:nil;
}
- (NSNumber *)parkingGenerationKey:(NSInteger)i {
    NSNumber *address=[self fittedParkingAt:i][@"address"];
    return address?FittedParkingGenerationKey(address.unsignedIntegerValue):@(i);
}
- (NSString *)parkingIdentifier:(NSInteger)i generation:(NSInteger)generation {
    NSNumber *address=[self fittedParkingAt:i][@"address"];
    NSString *name=address?[NSString stringWithFormat:@"sitepark-%@",address]:[NSString stringWithFormat:@"parked-%ld",(long)i];
    if(generation)name=[name stringByAppendingFormat:@"-%ld",(long)generation];
    return name;
}
- (HCar *)parkedCar:(NSInteger)i generation:(NSInteger)generation {
    simd_float3 pose = [_city parkingPose:i];
    NSNumber *address=[self fittedParkingAt:i][@"address"];
    NSInteger style=address?FittedParkingStyle(address.unsignedIntegerValue):i+FirstParkingStyle;
    return [[HCar alloc] initWithID:[self parkingIdentifier:i generation:generation] position:pose.xy yaw:pose.z style:style model:_parkedModels[i]];
}

- (BOOL)spaceFor:(HCar *)car excluding:(HCar *)original {
    for (HCar *other in _fleet) if (other != original && [car overlaps:other margin:.15f]) return NO;
    for (HPerson *p in _people)
        if (p.activity == HActivityOnFoot && [car bodyDistanceTo:p.position] < .42f) return NO;
    return YES;
}

- (void)populateParking:(BOOL)initial {
    _retry = 0;
    simd_float2 here = _player.position;
    NSMutableDictionary<NSString *, HCar *> *active = [NSMutableDictionary dictionaryWithCapacity:_fleet.count];
    for (HCar *car in _fleet) active[car.identifier] = car;
    float hour=_fittedParking.count&&[_city respondsToSelector:@selector(hourAtSimulationTime:)]?[_city hourAtSimulationTime:_elapsed]:12;
    for (NSInteger i = 0; i < _city.parkingCount; i++) {
        simd_float3 pose=[_city parkingPose:i];float range=simd_distance(here,pose.xy);
        // No need to construct a vehicle model instance at every one of the
        // city's latent addresses every time the observer moves.
        NSNumber *address=i>=_publicParkingCount?[self fittedParkingAt:i][@"address"]:nil;
        if(address&&range>205)[_fittedAvailability removeObjectForKey:address];
        if(range>=155&&(range<=205||!_persistent.count))continue;
        NSNumber *key=[self parkingGenerationKey:i];
        NSInteger generation = _generations[key].integerValue;
        NSString *identifier=[self parkingIdentifier:i generation:generation];
        HCar *incumbent = active[identifier];
        if (incumbent) {
            if (range > 205 && [_persistent containsObject:identifier] &&
                ![incumbent overlaps:[self parkedCar:i generation:generation] margin:1])
                _generations[key] = @(generation+1);
            continue;
        }
        if (range >= 155) continue;
        if(address){
            // Freeze the remote schedule for this area admission, even for
            // an empty slot. Crossing a clock boundary cannot make a parked
            // car appear/disappear while its district is still in view.
            NSNumber *present=_fittedAvailability[address];
            if(!present){
                NSArray *away=[self fittedParkingAt:i][@"away"];BOOL missing=NO;
                if(away.count==2){float lo=[away[0] floatValue],hi=[away[1] floatValue];missing=lo<hi?(hour>=lo&&hour<hi):(hour>=lo||hour<hi);}
                _fittedAvailability[address]=present=@(!missing);
            }
            if(!present.boolValue)continue;
        }
        HCar *car = [self parkedCar:i generation:generation];
        if ((!initial && range <= 14) || [car bodyDistanceTo:here] <= .42f || ![self spaceFor:car excluding:nil]) {
            _retry = _elapsed+1;
            continue;
        }
        [_carIDs addObject:car.identifier];
        car.damage = _damage[car.identifier].unsignedIntValue;
        [_damage removeObjectForKey:car.identifier];
        [_fleet addObject:car];
    }
}

// MARK: - Mission-boundary checkpoints

- (float)checkpointLevel:(simd_float2)p reference:(float)reference deck:(BOOL)deck {
    if (!isfinite(reference) || ![_city contains:p margin:.1f]) return NAN;
    NSNumber *floor=deck?[_city deckSurfaceAt:p elevation:reference tolerance:.65f]:[_city groundSurfaceAt:p];
    if(!floor)return NAN;
    float level=floor.floatValue;
    // Match #75's actual physical surface selector, not merely a nearby
    // stored elevation. A missing ground/deck must never become zero.
    return isfinite(level)&&fabsf(level-reference)<=.65f&&
           fabsf([_city surface:p from:floor]-level)<.5f?level:NAN;
}
- (NSDictionary *)checkpointPose:(simd_float2)p yaw:(float)yaw base:(float)base {
    if (!isfinite(base) || !isfinite(yaw)) return nil;
    float ground=[self checkpointLevel:p reference:base deck:NO], upper=[self checkpointLevel:p reference:base deck:YES];
    BOOL onDeck=isfinite(upper)&&(!isfinite(ground)||fabsf(upper-base)<fabsf(ground-base));
    if (!onDeck&&!isfinite(ground)) return nil;
    return @{@"position":@[@(p.x),@(p.y)],@"yaw":@(HShortAngle(yaw)),@"level":@(onDeck?upper:ground),@"deck":@(onDeck)};
}
// A station landing is not a drivable "deck". Mark only on-foot player
// poses; strict readback rejects missing treads, a track coordinate or
// a pedestrian-only pose offered as a vehicle/contact checkpoint.
- (float)stationCheckpointAt:(simd_float2)p height:(float)height {
    if(!_pedestrianContact||!isfinite(height)||![_city contains:p margin:.38f])return NAN;
    float ordinary=[_city surface:p from:@(height)];
    if(fabsf(ordinary-height)<.08f)return NAN;
    float foot=[_city pedestrianStepFrom:p to:p height:height radius:.38f];
    return isfinite(foot)&&fabsf(foot-height)<.035f?foot:NAN;
}
- (NSDictionary *)playerCheckpointPose {
    simd_float2 p=_player.position;float y=self.playerBase;
    if(_player.activity==HActivityOnFoot&&isfinite([self stationCheckpointAt:p height:y]))
        return @{@"position":@[@(p.x),@(p.y)],@"yaw":@(HShortAngle(_player.yaw)),@"level":@(y),@"station":@YES};
    return [self checkpointPose:p yaw:_player.yaw base:y];
}
- (BOOL)decodePlayerCheckpoint:(NSDictionary *)row position:(simd_float2 *)p yaw:(float *)yaw level:(float *)level {
    if(![row isKindOfClass:NSDictionary.class]||!row[@"station"])
        return [self decodeCheckpointPose:row position:p yaw:yaw level:level];
    if(!HCheckpointKeys(row,@[@"position",@"yaw",@"level",@"station"],@[])||!HBoolean(row[@"station"])||
       ![row[@"station"] boolValue]||!HPoint(row[@"position"],p)||!HNumber(row[@"level"])||
       !HNumber(row[@"yaw"])||fabsf([row[@"yaw"] floatValue])>(float)M_PI+.001f)return NO;
    *yaw=[row[@"yaw"] floatValue];*level=[self stationCheckpointAt:*p height:[row[@"level"] floatValue]];
    return isfinite(*level);
}
- (BOOL)decodeCheckpointPose:(NSDictionary *)row position:(simd_float2 *)p yaw:(float *)yaw level:(float *)level {
    if (!HCheckpointKeys(row,@[@"position",@"yaw",@"level",@"deck"],@[]) || !HPoint(row[@"position"],p) ||
        !HNumber(row[@"yaw"]) || fabsf([row[@"yaw"] floatValue])>(float)M_PI+.001f ||
        !HNumber(row[@"level"]) || !HBoolean(row[@"deck"])) return NO;
    *yaw=[row[@"yaw"] floatValue];
    *level=[self checkpointLevel:*p reference:[row[@"level"] floatValue] deck:[row[@"deck"] boolValue]];
    return isfinite(*level);
}
- (BOOL)checkpointPointClear:(simd_float2)p level:(float)level radius:(float)radius {
    return [_city contains:p margin:radius]&&![_city blocks:p radius:radius altitude:-INFINITY travelHeight:@(level)];
}
- (BOOL)checkpointCarClear:(HCar *)car {
    // Use the same oriented footprint and native collision barriers as
    // vehicle physics. Slight existing bumper contact is permissible, not
    // a saved body intersecting a wall or rail.
    float level=car.travelHeight.floatValue;
    if(![self checkpointPointClear:car.position level:level radius:.02f])return NO;
    for(NSValue *boxed in [_city barriersNear:car.position radius:simd_length(car.model.halfSize)+.15f level:level]){
        HBarrier barrier=HBarrierUnbox(boxed);
        if(HFootprintsOverlap(car.position,car.yaw,car.model.halfSize,
                              barrier.center,-barrier.yaw,barrier.half,-.04f))return NO;
    }
    for(int i=0;i<4;++i){
        simd_float2 wheel=[car worldPoint:[car.model center:i].xz];
        float y=[_city surface:wheel from:car.travelHeight];
        if(!isfinite(y)||fabsf(y-level)>2.25f||
           (!isfinite([self checkpointLevel:wheel reference:y deck:NO])&&!isfinite([self checkpointLevel:wheel reference:y deck:YES])))return NO;
    }
    for(int x=-1;x<=1;x+=2)for(int z=-1;z<=1;z+=2) {
        simd_float2 corner=[car worldPoint:(simd_float2){x*car.model.halfSize.x,z*car.model.halfSize.y}];
        if(![_city contains:corner margin:.02f])return NO;
    }
    return YES;
}
- (void)collectMissionIDs:(HMissionLog *)log from:(NSUInteger)start actors:(NSMutableSet *)actors cars:(NSMutableSet *)cars {
    for (NSUInteger i=start;i<log.definitions.count;++i) for (NSDictionary *step in log.definitions[i][@"steps"]) {
        if (step[@"target"]) [([step[@"kind"] isEqual:@"drive"]?cars:actors) addObject:step[@"target"]];
        if (step[@"requireCar"]) [cars addObject:step[@"requireCar"]];
        for (NSDictionary *option in step[@"options"]) if(option[@"target"])[actors addObject:option[@"target"]];
        for(NSString *key in @[@"boardOnComplete",@"requirePassenger",@"dropOnComplete"])
            if(step[key])[actors addObject:step[key]];
    }
}
- (NSDictionary *)makeCompletedCheckpoint {
    NSDictionary *progress=[_missions completedBoundary];
    if (!progress || _carTransition || !isfinite(_elapsed) || _elapsed>172800) return nil;
    NSMutableSet *actorIDs=[NSMutableSet set],*carIDs=[NSMutableSet set];
    [self collectMissionIDs:_missions from:_missions.missionIndex actors:actorIDs cars:carIDs];
    if (self.occupiedCar) [carIDs addObject:self.occupiedCar];
    if (_lastCar) [carIDs addObject:_lastCar];
    for (HPerson *p in _people) if (p.activity==HActivityRiding && !p.transitPilot) {
        if (!p.vehicleIdentifier) return nil;
        [actorIDs addObject:p.identifier];[carIDs addObject:p.vehicleIdentifier];
    }
    NSDictionary *player=[self playerCheckpointPose];
    if (!player) return nil;
    NSMutableArray *cars=[NSMutableArray array],*actors=[NSMutableArray array];
    for (NSString *identifier in [carIDs.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
        HCar *car=[self carNamed:identifier];
        if (!car || car.bus || car.civilianDriver || car.civilianPassenger) return nil;
        float base=[_city surface:car.position from:car.travelHeight];
        NSDictionary *pose=[self checkpointPose:car.position yaw:car.yaw base:base];
        if (!pose) return nil;
        [cars addObject:@{@"id":identifier,@"model":car.model.identifier,@"style":@(car.style),@"damage":@(car.damage),@"pose":pose}];
    }
    for (NSString *identifier in [actorIDs.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
        HPerson *actor=[self personNamed:identifier];
        if (!actor || actor.activity==HActivityDriving) return nil;
        NSMutableDictionary *row=[@{@"id":identifier} mutableCopy];
        if (actor.activity==HActivityRiding) {
            row[@"vehicle"]=actor.vehicleIdentifier;row[@"yaw"]=@(HShortAngle(actor.yaw));
        } else {
            // Ordinary walking contacts live on ground; a restored rider
            // follows the validated saved car, not a projected road below.
            NSNumber *floor=[_city groundSurfaceAt:actor.position];
            NSDictionary *pose=floor?[self checkpointPose:actor.position yaw:actor.yaw base:floor.floatValue]:nil;
            if (!pose || [pose[@"deck"] boolValue]) return nil;
            row[@"pose"]=pose;
            if (actor.patrol && !actor.agenda) row[@"patrolNext"]=@(actor.patrol.next);
        }
        [actors addObject:row.copy];
    }
    NSMutableDictionary *result=[@{@"progress":progress,@"elapsed":@(_elapsed),@"player":player,@"cars":cars.copy,@"contacts":actors.copy} mutableCopy];
    if (self.occupiedCar) result[@"current"]=self.occupiedCar;
    if (_lastCar) result[@"last"]=_lastCar;
    // Never replace a valid earlier save with a newly generated record that
    // could not pass the exact same cold-restore validation.
    NSError *error=nil;
    if(![self validateCheckpoint:result apply:NO error:&error]){
        NSLog(@"Harbor checkpoint rejected boundary: %@",error.localizedDescription);return nil;
    }
    return result.copy;
}
- (void)recordCompletedCheckpoint {
    // Called after beginStep has staged the next mission (including an
    // exchange's actors). This is before a following event can advance it.
    if(!_checkpointingEnabled)return;
    _checkpointPending=YES;
    NSDictionary *boundary=[self makeCompletedCheckpoint];
    if(boundary)_completedCheckpoint=boundary;
}
- (NSDictionary *)takeCompletedCheckpoint:(BOOL *)completed {
    if (completed) *completed=_checkpointPending;
    NSDictionary *record=_completedCheckpoint;
    _checkpointPending=NO;_completedCheckpoint=nil;
    return record;
}

static BOOL CheckpointIDPart(NSString *text, NSUInteger maximum, NSUInteger *out) {
    if (!HString(text) || text.length>10) return NO;
    NSInteger number=text.integerValue;
    if (number<0 || (NSUInteger)number>maximum || ![text isEqual:[NSString stringWithFormat:@"%ld",(long)number]])return NO;
    if(out)*out=(NSUInteger)number;return YES;
}
- (BOOL)checkpointCarID:(NSString *)identifier model:(HCarModel *)model style:(NSUInteger)style generations:(NSMutableDictionary *)generations {
    if (!HString(identifier))return NO;
    NSArray *parts=[identifier componentsSeparatedByString:@"-"];
    NSUInteger index=0,generation=0;
    if(parts.count<2)return NO;
    if([parts[0] isEqual:@"sitepark"]){
        if(!CheckpointIDPart(parts[1],INT32_MAX,&index)||parts.count>3||
           (parts.count==3&&(!CheckpointIDPart(parts[2],100000,&generation)||!generation))||
           style!=FittedParkingStyle(index)||![_models containsObject:model])return NO;
        // A later city cook may fit another car at this address or lose the
        // site entirely. Preserve an already acquired real model and style;
        // a future latent slot independently checks current physical clearance.
        NSNumber *key=FittedParkingGenerationKey(index);
        generations[key]=@(MAX(generation,[generations[key] unsignedIntegerValue]));
        return YES;
    }
    if (!CheckpointIDPart(parts[1],100000,&index))return NO;
    if ([parts[0] isEqual:@"parked"]) {
        if (parts.count>3 || (parts.count==3&&(!CheckpointIDPart(parts[2],100000,&generation)||!generation)) ||
            index>=_publicParkingCount || model!=_parkedModels[index] || style!=index+FirstParkingStyle)return NO;
        generations[@(index)]=@(MAX(generation,[generations[@(index)] unsignedIntegerValue]));
        return YES;
    }
    // A car acquired from a civilian is no longer an ambient route slot.
    // Its exact model and paint style are retained even if the current
    // traffic generator chose different starting poses this launch.
    if (parts.count!=2)return NO;
    if ([parts[0] isEqual:@"through"]) return style==index&&_models.count&&model==_models[index%_models.count];
    if ([parts[0] isEqual:@"commuter"]) return style==index+300&&_journeyModels.count&&model==_journeyModels[index%_journeyModels.count];
    return NO;
}
- (BOOL)restoreCompletedCheckpoint:(NSDictionary *)row error:(NSError **)error {
    if (_elapsed!=0||_trafficStarted||_missions.missionIndex||_missions.stepIndex)
        return HInvalid(error,@"Restore is only permitted before a new world's traffic starts");
    return [self validateCheckpoint:row apply:YES error:error];
}
- (BOOL)validateCheckpoint:(NSDictionary *)row apply:(BOOL)apply error:(NSError **)error {
    // Validate and prepare all objects before changing any game state,
    // fleet, actor, route pool or mission log. The writer uses this same
    // validation to protect the last good save.
    if (!HCheckpointKeys(row,@[@"progress",@"elapsed",@"player",@"cars",@"contacts"],@[@"current",@"last"]) ||
        !HNumber(row[@"elapsed"]) || [row[@"elapsed"] floatValue]<0 || [row[@"elapsed"] floatValue]>172800 ||
        ![row[@"cars"] isKindOfClass:NSArray.class] || [row[@"cars"] count]>64 ||
        ![row[@"contacts"] isKindOfClass:NSArray.class] || [row[@"contacts"] count]>64 ||
        (row[@"current"]&&!HString(row[@"current"])) || (row[@"last"]&&!HString(row[@"last"])))
        return HInvalid(error,@"Invalid checkpoint world");
    float time=[row[@"elapsed"] floatValue],yaw=0,level=0;
    simd_float2 playerPosition;
    HMissionLog *progress=[_missions restoredBoundary:row[@"progress"] time:time error:error];
    if (!progress) return NO;
    if (![self decodePlayerCheckpoint:row[@"player"] position:&playerPosition yaw:&yaw level:&level] ||
        (row[@"current"]&&row[@"player"][@"station"]))
        return HInvalid(error,@"Checkpoint player has no matching physical floor");
    NSMutableSet *allActors=[NSMutableSet set],*neededActors=[NSMutableSet set],*neededCars=[NSMutableSet set];
    [self collectMissionIDs:progress from:0 actors:allActors cars:nil];
    [self collectMissionIDs:progress from:progress.missionIndex actors:neededActors cars:neededCars];
    NSMutableDictionary<NSString *, HCar *> *cars=[NSMutableDictionary dictionary];
    NSMutableDictionary *generations=[_generations mutableCopy];
    for (NSDictionary *saved in row[@"cars"]) {
        simd_float2 position;float carYaw,base;NSUInteger style,damage;
        if (!HCheckpointKeys(saved,@[@"id",@"model",@"style",@"damage",@"pose"],@[]) ||
            !HString(saved[@"id"]) || cars[saved[@"id"]] || !HString(saved[@"model"]) ||
            !HCheckpointInteger(saved[@"style"],100000,&style) || !HCheckpointInteger(saved[@"damage"],UINT32_MAX,&damage) ||
            ![self decodeCheckpointPose:saved[@"pose"] position:&position yaw:&carYaw level:&base])
            return HInvalid(error,@"Invalid, duplicate or ungrounded checkpoint car");
        HCarModel *model=nil;
        for (HCarModel *candidate in _models) if ([candidate.identifier isEqual:saved[@"model"]]){model=candidate;break;}
        if (!model || ![self checkpointCarID:saved[@"id"] model:model style:style generations:generations])
            return HInvalid(error,@"Checkpoint car identity/model no longer matches");
        HCar *car=[[HCar alloc]initWithID:saved[@"id"] position:position yaw:carYaw style:style model:model];
        car.damage=(uint32_t)damage;car.travelHeight=@(base);
        if (![self checkpointCarClear:car])return HInvalid(error,@"Checkpoint vehicle intersects the city");
        for (HCar *other in cars.allValues)
            if (fabsf(other.travelHeight.floatValue-base)<2.25f && [car overlaps:other margin:0])
                return HInvalid(error,@"Checkpoint vehicles overlap");
        cars[car.identifier]=car;
    }
    HCar *current=row[@"current"]?cars[row[@"current"]]:nil,*last=row[@"last"]?cars[row[@"last"]]:nil;
    if ((row[@"current"]&&(!current || current!=last || simd_distance(current.position,playerPosition)>.05f ||
        fabsf(current.travelHeight.floatValue-level)>.05f || fabsf(HShortAngle(current.yaw-yaw))>.05f)) ||
        (row[@"last"]&&!last) || ![neededCars isSubsetOfSet:[NSSet setWithArray:cars.allKeys]])
        return HInvalid(error,@"Missing or inconsistent checkpoint mission car");
    if (!current) {
        if (!row[@"player"][@"station"]&&![self checkpointPointClear:playerPosition level:level radius:.38f])return HInvalid(error,@"Checkpoint player intersects the city");
        for(HCar *car in cars.allValues)
            if(fabsf(car.travelHeight.floatValue-level)<2.25f&&[car bodyDistanceTo:playerPosition]<.38f)
                return HInvalid(error,@"Checkpoint player intersects a saved car");
    }
    NSMutableDictionary<NSString *, HPerson *> *actors=[NSMutableDictionary dictionary];
    NSMutableSet *riderCars=[NSMutableSet set],*riderIDs=[NSMutableSet set];
    for (NSDictionary *saved in row[@"contacts"]) {
        if(!HCheckpointKeys(saved,@[@"id"],@[@"pose",@"vehicle",@"patrolNext",@"yaw"]) || !HString(saved[@"id"]) ||
            actors[saved[@"id"]] || ![allActors containsObject:saved[@"id"]] ||
            (!!saved[@"pose"]==!!saved[@"vehicle"]))return HInvalid(error,@"Invalid checkpoint contact");
        HPerson *original=[self personNamed:saved[@"id"]];
        if(!original)return HInvalid(error,@"Checkpoint contact is not part of this cast");
        HPerson *contact=[[HPerson alloc]initWithID:original.identifier position:original.position yaw:original.yaw appearance:original.appearance];
        if (saved[@"vehicle"]) {
            HCar *car=HString(saved[@"vehicle"])?cars[saved[@"vehicle"]]:nil;
            if(!car || saved[@"patrolNext"] || !HNumber(saved[@"yaw"]) || fabsf([saved[@"yaw"] floatValue])>(float)M_PI+.001f)
                return HInvalid(error,@"Checkpoint passenger car or facing is invalid");
            [contact enter:HActivityRiding vehicle:car.identifier at:car.position];contact.yaw=[saved[@"yaw"] floatValue];
            [riderCars addObject:car.identifier];[riderIDs addObject:contact.identifier];
        } else {
            simd_float2 p;float facing,base;
            if(saved[@"yaw"] || ![self decodeCheckpointPose:saved[@"pose"] position:&p yaw:&facing level:&base] ||
                [saved[@"pose"][@"deck"] boolValue] || ![self checkpointPointClear:p level:base radius:.30f])
                return HInvalid(error,@"Checkpoint contact pose is invalid");
            [contact enter:HActivityOnFoot vehicle:nil at:p];contact.yaw=facing;
            NSUInteger next=0;
            if(saved[@"patrolNext"] && !HCheckpointInteger(saved[@"patrolNext"],100000,&next))
                return HInvalid(error,@"Checkpoint contact patrol index is invalid");
            if(saved[@"patrolNext"] && next<original.patrol.route.count) {
                // Only retain an authored route if the saved position is
                // still on its original segment. A moved contact remains
                // stationed rather than walking straight through a block.
                NSArray *route=original.patrol.route;
                simd_float2 a=HVec(route[(next+route.count-1)%route.count]),b=HVec(route[next]),ab=b-a;
                float t=HClamp(simd_dot(p-a,ab)/fmaxf(.0001f,simd_length_squared(ab)),0,1);
                if(simd_distance(a+t*ab,p)<.65f){contact.patrol=[original.patrol copy];contact.patrol.next=next;}
            }
        }
        actors[contact.identifier]=contact;
    }
    NSMutableSet *allowedActors=[neededActors mutableCopy];[allowedActors unionSet:riderIDs];
    if(![allowedActors isEqualToSet:[NSSet setWithArray:actors.allKeys]])
        return HInvalid(error,@"Checkpoint has missing or unrelated mission contacts");
    NSMutableSet *allowedCars=[neededCars mutableCopy];[allowedCars unionSet:riderCars];
    if(last)[allowedCars addObject:last.identifier];if(current)[allowedCars addObject:current.identifier];
    if(![allowedCars isEqualToSet:[NSSet setWithArray:cars.allKeys]])return HInvalid(error,@"Checkpoint includes unrelated fleet state");
    if(!apply)return YES;
    // All validation above is read-only. Commit the prepared boundary at
    // startup, rebuilding ambient population independently.
    _missions=progress;_elapsed=time;_generations=generations;
    [_persistent addObjectsFromArray:cars.allKeys];[_carIDs addObjectsFromArray:cars.allKeys];
    if(current)[_player enter:HActivityDriving vehicle:current.identifier at:playerPosition];
    else [_player enter:HActivityOnFoot vehicle:nil at:playerPosition];
    _player.yaw=_cameraYaw=yaw;_travelHeight=@(level);_lastCar=last.identifier;
    _followCamera=HarborFollowCameraMake();
    if(current)HarborFollowCameraFollowCar(&_followCamera,(simd_float3){playerPosition.x,level,playerPosition.y});
    // Only the initial parked sample exists before traffic starts. Reserve
    // restored cars and player first; ordinary traffic and buses will seed
    // against these actual poses, never delete an already seeded service.
    for (NSInteger i=(NSInteger)_fleet.count-1;i>=0;--i) {
        HCar *other=_fleet[i];
        // These initial optional sites were admitted before the restored
        // clock/player position was known. Only restored owned cars survive.
        BOOL remove=cars[other.identifier]!=nil||[other.identifier hasPrefix:@"sitepark-"];
        float base=[_city surface:other.position from:other.travelHeight];
        if(!current&&fabsf(base-level)<2.25f&&[other bodyDistanceTo:playerPosition]<.42f)remove=YES;
        for(HCar *car in cars.allValues)if(fabsf(car.travelHeight.floatValue-base)<2.25f&&[car overlaps:other margin:.15f])remove=YES;
        if(remove)[_fleet removeObjectAtIndex:i];
    }
    for(NSString *identifier in [cars.allKeys sortedArrayUsingSelector:@selector(compare:)])
        [_fleet addObject:cars[identifier]];
    for(NSInteger i=(NSInteger)_people.count-1;i>=0;--i) {
        HPerson *p=_people[i];
        if(actors[p.identifier] || p.agenda) [_people removeObjectAtIndex:i];
    }
    if(_ward)[_people removeObjectIdenticalTo:_ward];if(_pike)[_people removeObjectIdenticalTo:_pike];
    _ward=_pike=nil;_exchangeStart=_wrapAt=0;
    for(NSString *identifier in [actors.allKeys sortedArrayUsingSelector:@selector(compare:)])
        [_people addObject:actors[identifier]];
    if(_city.pedestrianNetwork)_walkNetwork=[[HWalkNetwork alloc]initWithData:_city.pedestrianNetwork city:_city];
    [self retainMissionActors];[self beginStep];
    // #88's day clock derives from elapsed; re-seed fresh schedules at the
    // restored simulation hour, not a copied ambient fleet or wall clock.
    [_fittedAvailability removeAllObjects];
    [self populate:YES];
    _nextTrafficStream=_elapsed+.85f;
    return YES;
}

// MARK: - Missions and line of sight

- (NSNumber *)validatedQuestLevel:(simd_float2)point definition:(NSDictionary *)definition error:(NSError **)error {
    HQuestSurface surface;if(!HQuestSurfaceDecode(definition?:@{},&surface)){HInvalid(error,@"Invalid quest layer");return nil;}
    NSNumber *level=QuestLevel(_city,point,definition);
    if(!level||![_city contains:point margin:.38f]||[_city blocks:point radius:.38f altitude:-INFINITY travelHeight:level]){
        HInvalid(error,surface.layer==HQuestDeck?@"Target zone is not on the specified deck elevation":@"Target zone is outside playable ground");return nil;
    }
    for(HGarageGate *gate in _gates)if(fabsf(gate.floor-level.floatValue)<=2.25f&&[gate blocks:point radius:.38f]){
        HInvalid(error,@"Target zone is obstructed");return nil;
    }
    return level;
}
- (BOOL)loadMissions:(NSData *)data allowEmpty:(BOOL)allowEmpty error:(NSError **)error {
    if (_elapsed != 0) return HInvalid(error, @"Runtime already started");
    NSSet *actors = [NSSet setWithArray:[_people valueForKey:@"identifier"]];
    NSArray *custom = HDecodeMissions(data, actors, _carIDs, allowEmpty, error);
    if (!custom) return NO;
    NSArray *combined = [custom arrayByAddingObjectsFromArray:_missions.definitions];
    if ([NSSet setWithArray:[combined valueForKey:@"id"]].count != combined.count)
        return HInvalid(error, @"Duplicate mission");
    // Store exact physical heights once after successful validation. The
    // immutable definitions/option objects are shared by the pure mission log
    // and its transactional copies, so markers and contact use this one floor.
    NSMapTable *levels=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsStrongMemory|NSPointerFunctionsObjectPointerPersonality
                                           valueOptions:NSPointerFunctionsStrongMemory];
    for (NSDictionary *mission in combined) for (NSDictionary *step in mission[@"steps"]) {
        simd_float2 zone;
        for (NSString *key in @[@"zone", @"search", @"place", @"wrongZone", @"pickupAt", @"dropAt"])if(HPoint(step[key],&zone)){
            BOOL authoredZone=[key isEqual:@"zone"];
            NSNumber *level=[self validatedQuestLevel:zone definition:authoredZone?step:nil error:error];
            if(!level)return NO;if(authoredZone)[levels setObject:level forKey:step];
        }
        for (NSDictionary *option in step[@"options"])if(HPoint(option[@"zone"],&zone)){
            NSNumber *level=[self validatedQuestLevel:zone definition:option error:error];
            if(!level)return NO;[levels setObject:level forKey:option];
        }
    }
    _questLevels=levels;
    _missions = [[HMissionLog alloc] initWithDefinitions:combined];
    if(_servicePilot&&_serviceStoryPeople){
        [_serviceStoryPeople removeAllObjects];[_serviceStoryCars removeAllObjects];
        [self collectMissionIDs:_missions from:0 actors:_serviceStoryPeople cars:_serviceStoryCars];
    }
    [self retainMissionActors];
    [self beginStep];
    return YES;
}
- (void)retainMissionActors {
    [_missionActors removeAllObjects];
    for(HPerson *person in _people)if(person.activity==HActivityRiding&&!person.transitPilot)[_missionActors addObject:person.identifier];
    [self collectMissionIDs:_missions from:_missions.missionIndex actors:_missionActors cars:_persistent];
}
- (BOOL)installQuestPack:(NSData *)data error:(NSError **)error {
    return [self loadMissions:data allowEmpty:NO error:error];
}
- (void)notice:(NSString *)message { _toast = [message copy]; _toastTicks = 2.8f; }
- (BOOL)unobstructed:(simd_float2)p radius:(float)radius {
    if (![_city contains:p margin:radius] || [_city blocks:p radius:radius altitude:-INFINITY travelHeight:_travelHeight]) return NO;
    for (HGarageGate *gate in _gates) if ([gate blocks:p radius:radius]) return NO;
    return YES;
}
- (BOOL)clear:(simd_float2)p radius:(float)radius {
    return [self unobstructed:p radius:radius] && [_city surface:p from:_travelHeight] >= 0;
}
- (BOOL)walkStepFrom:(simd_float2)from to:(simd_float2)point level:(float)level {
    float next=level;
    if(_pedestrianContact){
        next=[_city pedestrianStepFrom:from to:point height:level radius:.38f];
        if(!isfinite(next))return NO;
        for(HGarageGate *gate in _gates)if(fabsf(gate.floor-next)<=2.25f&&[gate blocks:point radius:.38f])return NO;
    }else if (![self clear:point radius:.38f]) return NO;
    for (HCar *car in _fleet) {
        float reach=simd_length(car.model.halfSize)+.38f;
        if (simd_distance_squared(point,car.position)>reach*reach) continue;
        // The entire rotated body blocks walking, including the hood and
        // trunk. A signed distance lets an already-overlapping actor escape.
        float distance=[car bodySignedDistanceTo:point];
        if (distance>=.38f || distance>=[car bodySignedDistanceTo:from]) continue;
        if (_gradeTraffic && fabsf([_city surface:car.position from:car.travelHeight]-level)>2.25f) continue;
        return NO;
    }
    if(_pedestrianContact)_travelHeight=@(next);
    return YES;
}

- (simd_float2)slide:(simd_float2)p delta:(simd_float2)d {
    float level=(_gradeTraffic||_pedestrianContact)?self.playerBase:0;
    simd_float2 q = {p.x+d.x,p.y};
    if ([self walkStepFrom:p to:q level:level]) { p=q; if(_pedestrianContact)level=_travelHeight.floatValue; }
    q = (simd_float2){p.x,p.y+d.y};
    return [self walkStepFrom:p to:q level:level] ? q : p;
}
- (BOOL)canReach:(simd_float2)b {
    simd_float2 a = _player.position;
    int steps = MAX(1,(int)ceilf(simd_distance(a,b)*4));
    float y = self.playerBase+1.6f, end = [_city bed:b]+1.6f;
    for (int i = 1; i < steps; i++) {
        float t = (float)i/steps;
        if ([_city blocks:a+(b-a)*t radius:.05f altitude:y+(end-y)*t travelHeight:nil]) return NO;
    }
    return YES;
}
- (NSSet *)photoTargets:(float)aspect {
    simd_float2 f = HForward(_cameraYaw), r = {-f.y,f.x};
    float halfTan = tanf(53*(float)M_PI/360), base = self.playerBase;
    float c = cosf(_cameraPitch), s = sinf(_cameraPitch);
    NSMutableSet *seen = [NSMutableSet set];
    for (HPerson *p in _people) {
        if (p.activity != HActivityOnFoot) continue;
        simd_float2 d = p.position-_player.position;
        float range = simd_length(d);
        if (range < 1.8f || range > 23) continue;
        float depth = simd_dot(d,f), side = simd_dot(d,r), height = [_city bed:p.position]-base-.07f;
        float z = depth*c+height*s, y = height*c-depth*s;
        if (z > 0 && fabsf(side/z) < halfTan*aspect*.52f && fabsf(y/z) < halfTan*.64f && [self canReach:p.position])
            [seen addObject:p.identifier];
    }
    return seen;
}

// MARK: - Staged encounters

// A designated car may have been driven away long before its mission.
- (void)recoverCar:(HCar *)car {
    if (!car || fabsf(self.currentCar.speed) >= 2) { [self notice:@"harbor.notice.stop_for_tow"]; return; }
    NSInteger index = car.style - FirstParkingStyle;
    if (index < 0 || index >= _publicParkingCount) return;
    HCar *spot = [self parkedCar:index generation:0];
    simd_float2 home = spot.position;
    for (NSInteger i = 0; i < _publicParkingCount; ++i) {
        simd_float3 pose = [_city parkingPose:(index+i)%_publicParkingCount];
        if (simd_distance(home,pose.xy) > 40) continue;
        spot.position = pose.xy;
        spot.yaw = pose.z;
        if (![self spaceFor:spot excluding:car]) continue;
        car.position = spot.position;
        car.yaw = spot.yaw;
        car.speed = car.steering = 0;
        car.travelHeight = nil;
        if (car == self.currentCar) { _player.position = car.position; _travelHeight = nil; }
        if (!self.carClue) [_missions restartAt:_elapsed];
        [self notice:@"harbor.notice.towed"];
        return;
    }
    [self notice:@"harbor.notice.no_tow_space"];
}
- (void)beginStep {
    NSDictionary *step = _missions.step;
    simd_float2 point;
    _misses = 0;
    if (HPoint(step[@"place"], &point)) {
        HPerson *contact = [self personNamed:step[@"target"]];
        contact.patrol = nil;
        [contact enter:HActivityOnFoot vehicle:nil at:point];
    }
    if ([step[@"kind"] isEqual:@"exchange"]) {
        HPoint(step[@"zone"], &point);
        simd_float2 offset = {.7f,0};
        _ward = [[HPerson alloc] initWithID:@"ward" position:point-offset yaw:M_PI_2 appearance:@"local"];
        _pike = [[HPerson alloc] initWithID:@"pike" position:point+offset yaw:-M_PI_2 appearance:@"street"];
        [_people addObjectsFromArray:@[_ward, _pike]];
        _exchangeStart = _wrapAt = 0;
    }
}
- (float)exchangePhase {
    if (!_exchangeStart) return -1;
    return fmodf((_wrapAt ? _wrapAt-.25f : _elapsed) - _exchangeStart, 8);
}
- (void)updateExchange {
    if (_wrapAt && _elapsed >= _wrapAt) {
        [_people removeObject:_ward];
        [_people removeObject:_pike];
        _ward = _pike = nil;
        _exchangeStart = _wrapAt = 0;
        return;
    }
    if (!_exchangeStart && _photoMode && simd_distance(_player.position,_ward.position) < 24) _exchangeStart = _elapsed;
    float phase = self.exchangePhase;
    // Sample the reach part of the arm pose without issuing a player strike.
    _ward.swingAge = _pike.swingAge = HExchanging(phase) ? @(HSwingContact * HClamp(MIN(phase-2,6-phase)*3,0,1)) : nil;
}
- (NSString *)photoMiss:(NSSet *)seen {
    if (!HExchanging(self.exchangePhase)) return @"harbor.notice.wait_for_exchange";
    if (![seen containsObject:@"ward"]) return @"harbor.notice.frame_ward";
    if (![seen containsObject:@"pike"]) return @"harbor.notice.frame_pike";
    // Looking along the line between the two men hides the handoff.
    simd_float2 view = _player.position - (_ward.position+_pike.position)*.5f;
    if (fabsf(view.y) < simd_length(view)*.35f) return @"harbor.notice.side_view";
    return nil;
}
- (BOOL)shotReady:(float)aspect {
    if (!_photoMode || (!_ward && !self.targetID)) return NO;
    NSSet *seen = [self photoTargets:aspect];
    if ([_missions.step[@"kind"] isEqual:@"exchange"]) return ![self photoMiss:seen];
    return [_missions.step[@"kind"] isEqual:@"photo"] && [seen containsObject:self.targetID];
}
- (void)missionPassed {
    [self retainMissionActors];
    [self notice:_missions.mission ? @"harbor.notice.mission_passed" : @"harbor.notice.mission_passed_free_roam"];
}
- (void)advance:(NSString *)kind actor:(NSString *)name seen:(NSSet *)seen {
    NSDictionary *step = _missions.step;
    if (![step[@"kind"] isEqual:kind]) return;
    if (step[@"search"] && ![name isEqual:step[@"target"]]) {
        [self notice:++_misses >= 2 ? @"harbor.notice.car_marked" : @"harbor.notice.wrong_car"];
        return;
    }
    simd_float2 wrong;
    if (HPoint(step[@"wrongZone"], &wrong) && [self.occupiedCar isEqual:step[@"requireCar"]] &&
        simd_distance(_player.position,wrong) <= [step[@"radius"] floatValue] && fabsf(self.currentCar.speed) < 2 &&
        [self questContactMatches:@{@"zone":step[@"wrongZone"]}])
        [self notice:@"harbor.notice.wrong_bay"];
    NSInteger old = _missions.missionIndex;
    HMissionLog *next = step[@"dropOnComplete"] ? [_missions copy] : _missions;
    HCar *car = self.currentCar;
    HPerson *board = [self personNamed:step[@"boardOnComplete"]];
    if (step[@"pickupAt"]) {
        // Actual nearby foot contact, before mutating the mission or rider.
        // The ordinary arrival record below additionally enforces the
        // authored ground zone, exact car identity and stopped threshold.
        simd_float2 point;
        NSNumber *floor=board?[_city groundSurfaceAt:board.position]:nil;
        if(!car || !board || board.activity!=HActivityOnFoot || !floor ||
           !HPoint(step[@"pickupAt"],&point) || simd_distance(board.position,point)>1.5f ||
           fabsf(self.playerBase-floor.floatValue)>2.25f || ![self personSharesPlayerLevel:board] ||
           simd_distance(car.position,board.position)>5.5f || fabsf(car.speed)>=2) return;
    }
    if (![next record:kind actor:name position:_player.position driving:self.occupiedCar != nil
                speed:car.speed actors:seen ?: self.ridersInCurrentCar time:_elapsed
                permitsZone:^BOOL(NSDictionary *zone){return [self questContactMatches:zone];}]) return;
    // Keep the arrival pending until the passenger has a safe place to stand.
    HPerson *drop = [self personNamed:step[@"dropOnComplete"]];
    if (step[@"dropAt"]) {
        simd_float2 p;
        if(!drop || !car || drop.activity!=HActivityRiding ||
           ![drop.vehicleIdentifier isEqual:car.identifier] || !HPoint(step[@"dropAt"],&p) ||
           simd_distance(car.position,p)>5.5f) return;
        NSNumber *ground=[_city groundSurfaceAt:p];
        if(!ground || fabsf(self.playerBase-ground.floatValue)>2.25f || ![self entryClear:p excluding:nil]) return;
        for(HPerson *person in _people)if(person!=drop && person.activity==HActivityOnFoot &&
            [self personSharesPlayerLevel:person] && simd_distance(person.position,p)<.76f) return;
        // Commit only after the actual intended pavement is available.
        drop.patrol=nil;
        [drop enter:HActivityOnFoot vehicle:nil at:p];
    } else if (drop && car) {
        simd_float2 f = HForward(car.yaw), r = {-f.y,f.x};
        simd_float2 offsets[] = {r*3.1f, -r*3.1f, -f*3.1f, f*3.1f};
        int i = 0;
        while (i < 4 && ![self clear:car.position+offsets[i] radius:.38f]) i++;
        if (i == 4) return;
        // The previous walking route may now be several blocks away.
        drop.patrol = nil;
        [drop enter:HActivityOnFoot vehicle:nil at:car.position+offsets[i]];
    }
    if (board && car) [board enter:HActivityRiding vehicle:car.identifier at:car.position];
    _missions = next;
    if ([kind isEqual:@"exchange"]) _wrapAt = _elapsed+.25f; // Keep the frame for the photo capture.
    if (old != next.missionIndex) [self missionPassed];
    if (step != next.step) [self beginStep];
    if (old != next.missionIndex) [self recordCompletedCheckpoint];
}

// A walking approach is a live transaction until the actual door take begins.
// Check the current map elevation and real oriented vehicle footprints; cars
// crossing a bridge above the player must not obstruct the street below.
- (BOOL)carSharesPlayerLevel:(HCar *)car {
    return !_gradeTraffic || fabsf([_city surface:car.position from:car.travelHeight]-self.playerBase)<=2.25f;
}

- (BOOL)entryClear:(simd_float2)point excluding:(HCar *)car {
    if (![self clear:point radius:.38f]) return NO;
    for (HCar *other in _fleet) {
        if (other == car || [other bodyDistanceTo:point]>=.38f) continue;
        if ([self carSharesPlayerLevel:other]) return NO;
    }
    return YES;
}

- (BOOL)entryDoorClear:(HCarTransition *)transition car:(HCar *)car {
    HCarClear free=^BOOL(simd_float2 point) { return [self entryClear:point excluding:car]; };
    for (HCarTracks *track in _tracks[car.model.identifier]) {
        if (track.side!=transition.side) continue;
        return [track doorClearOn:car free:free] && free([car worldPoint:track.stance]);
    }
    return NO;
}

- (void)cancelCarApproach:(BOOL)blocked {
    _carTransition = nil;
    _walkSpeed = 0;
    _player.speed = 0;
    if (blocked) [self notice:@"harbor.notice.approach_interrupted"];
}

- (BOOL)planDisplaced:(HPerson *)actor car:(HCar *)car destination:(NSValue *)destination {
    if(!_walkNetwork)return NO;
    float level=self.playerBase;
    return [_walkNetwork routeDisplacedPerson:actor destination:destination time:_elapsed clear:^BOOL(simd_float2 point) {
        if([car bodyDistanceTo:point]<.30f || simd_distance(self->_player.position,point)<.72f) return NO;
        if(self->_gradeTraffic && fabsf([self->_city surface:point from:nil]-level)>2.25f)return NO;
        return [self entryClear:point excluding:car];
    }];
}

// The first interaction politely asks a safely stopped lone driver to
// leave; the player boards the cleared car on a second interaction.
// Passengers are never silently ejected or replaced by the player.
- (void)requestCivilianCar:(HCar *)car {
    if(car.civilianPassenger){[self notice:@"harbor.notice.civilian_passenger"];return;}
    if(fabsf(car.speed)>.20f){[self notice:@"harbor.notice.wait_stopped_car"];return;}
    HVehicleOccupant *driver=car.civilianDriver;
    if(!driver)return;
    NSValue *destination=nil;
    NSArray *stops=_vehicleJourneys[@"destinations"];
    NSNumber *goal=car.patrol.journeyDestination;
    simd_float2 point;
    if(goal && goal.unsignedIntegerValue<stops.count && HPoint(stops[goal.integerValue][@"point"],&point))destination=HBox(point);
    else destination=car.patrol.route.lastObject;
    HCarClear free=^BOOL(simd_float2 p) {
        return simd_distance(self->_player.position,p)>=.72f && [self entryClear:p excluding:car];
    };
    for(HCarTracks *track in _tracks[car.model.identifier]) {
        simd_float2 stance=[car worldPoint:track.stance];
        if(!free(stance)||![track doorClearOn:car free:free])continue;
        BOOL separates=YES;
        for(NSUInteger i=0;i<track.frameCount;++i) {
            simd_float2 sweep=[car worldPoint:[track frame:i].offset];
            if([car bodyDistanceTo:sweep]>.10f && simd_distance(sweep,_player.position)<.72f){separates=NO;break;}
        }
        if(!separates)continue;
        HPerson *actor=[[HPerson alloc]initWithID:driver.identifier position:stance yaw:car.yaw appearance:driver.appearance];
        if(![self planDisplaced:actor car:car destination:destination])continue;
        // Transfer route ownership before starting the take. The car
        // remains a persistent stationary vehicle and cannot be recycled
        // by the traffic pool while its original driver is departing.
        [_persistent addObject:car.identifier];
        car.patrol=nil;car.speed=0;car.steering=0;
        _civilianExitActor=actor;_civilianDestination=destination;_civilianPlannedStance=stance;
        [actor enter:HActivityDriving vehicle:car.identifier at:car.position];
        _civilianExit=[[HCarTransition alloc]initExiting:car.identifier tracks:track];
        _walkSpeed=0;_player.speed=0;_player.swingAge=nil;
        return;
    }
    [self notice:@"harbor.notice.civilian_no_exit"];
}

- (void)advanceCivilianExit:(float)dt {
    if(!_civilianExit)return;
    HCar *car=[self carNamed:_civilianExit.identifier];
    if(!car){_civilianExit=nil;_civilianExitActor=nil;_civilianDestination=nil;return;}
    [_civilianExit step:_civilianExitActor car:car dt:dt];
    if(_civilianExit.progress.floatValue<1)return;
    HPerson *actor=_civilianExitActor;
    simd_float2 stance=[car worldPoint:_civilianExit.stance];
    [actor enter:HActivityOnFoot vehicle:nil at:stance];
    // An external vehicle impact can displace the stationary car during
    // the take. Never walk from a stale connector or teleport the actor.
    if(simd_distance(stance,_civilianPlannedStance)>.10f) {
        actor.agenda=nil;actor.patrol=nil;
        [self planDisplaced:actor car:car destination:_civilianDestination];
    }
    car.civilianDriver=nil;
    [_carIDs addObject:car.identifier];
    [_people addObject:actor];
    _civilianExit=nil;_civilianExitActor=nil;_civilianDestination=nil;
    [self notice:@"harbor.notice.civilian_car_clear"];
}

- (void)interact {
    if (_photoMode) { _photoMode = NO; _cameraPitch = 0; return; }
    HCar *car = self.currentCar;
    if (car) {
        if (fabsf(car.speed) >= 2.8f) { [self notice:@"harbor.notice.slow_down_before_exit"]; return; }
        HCarClear free = ^BOOL(simd_float2 point) { return [self entryClear:point excluding:car]; };
        for (HCarTracks *track in _tracks[car.model.identifier]) {
            if (![track doorClearOn:car free:free] || !free([car worldPoint:track.stance])) continue;
            car.speed = 0;
            _carTransition = [[HCarTransition alloc] initExiting:car.identifier tracks:track];
            return;
        }
        [self notice:@"harbor.notice.no_room_to_exit"];
        return;
    }
    if ([_missions.step[@"kind"] isEqual:@"talk"]) {
        HPerson *p = [self personNamed:self.targetID];
        if (p && p.activity == HActivityOnFoot && simd_distance(p.position,_player.position) < 3.2f && [self personSharesPlayerLevel:p]) {
            [p react:HReactionTalking];
            [self advance:@"talk" actor:p.identifier seen:nil];
            return;
        }
    }
    float nearest = 4.5f,civilianDistance=4.5f;
    HCar *civilian=nil;
    for (HCar *candidate in _fleet) {
        if (candidate.bus || candidate==_delivery.owner) continue; // public service boarding is not the sedan door take
        float d = simd_distance(candidate.position,_player.position);
        if(d<nearest && fabsf(candidate.speed)<1.2f && [_carIDs containsObject:candidate.identifier] &&
           [self carSharesPlayerLevel:candidate]) {car=candidate;nearest=d;}
        else if(d<civilianDistance && candidate.civilianDriver && [self carSharesPlayerLevel:candidate]){
            civilian=candidate;civilianDistance=d;
        }
    }
    // Preserve authored parked/mission vehicle interactions before
    // offering an occupied civilian vehicle.
    if(!car && civilian){[self requestCivilianCar:civilian];return;}
    if (!car) { [self notice:@"harbor.notice.move_closer_to_contact"]; return; }
    HCarClear free = ^BOOL(simd_float2 point) { return [self entryClear:point excluding:car]; };
    float shortest = INFINITY;
    for (HCarTracks *track in _tracks[car.model.identifier]) {
        if (![track doorClearOn:car free:free]) continue;
        simd_float2 p = _player.position;
        NSArray *route = [car approachFrom:p to:track.stance clear:free];
        if (!route) continue;
        float length = 0;
        for (NSValue *point in route) { simd_float2 q = HVec(point); length += simd_distance(p,q); p = q; }
        if (length >= shortest) continue;
        shortest = length;
        _carTransition = [[HCarTransition alloc] initEntering:car.identifier route:route tracks:track];
    }
    if (_carTransition) _player.swingAge = nil;
    else [self notice:@"harbor.notice.car_doors_blocked"];
}

// MARK: - Fixed simulation tick

- (void)stepVehicles:(HarborInput)input driver:(NSString *)driver dt:(float)dt {
    NSString *loaded = driver ?: (_carTransition.onSeat ? _carTransition.identifier : nil);
    HCar *car = [self carNamed:loaded];
    HPhysicsDriver *load = nil;
    if (car) {
        load = [HPhysicsDriver new];
        load.carID = loaded; load.seat = car.model.seat;
        load.sittingDown = _carTransition && _carTransition.direction == HCarEntry;
    }
    NSString *parked = _carTransition.needsSuspension ? _carTransition.identifier : nil;
    [self advanceTraffic];
    HCar *serviceCar=_delivery.owner;float serviceCap=INFINITY;
    if(serviceCar){
        serviceCap=[_delivery speedCapIn:_city cars:_fleet people:_people player:_player playerLevel:self.playerBase dt:dt];
        if(_delivery.readyToResume && [_delivery resumeIfReady:[self flowRoute:_delivery.sourceFlow next:_delivery.sourceRejoin+1] time:_elapsed]){serviceCap=INFINITY;serviceCar=nil;}
    }
    HTrafficSnapshot traffic = {.driver=driver ? car : nil,.gradeCity=_gradeTraffic ? _city : nil,
                                .playerLevel=_gradeTraffic ? self.playerBase : 0};
    NSMutableDictionary *stops = [NSMutableDictionary dictionary];
    NSDictionary *limits = nil;
    if (_city.flowCount) {
        // Capture all positions before stepping any vehicle. Every driver sees
        // the same inputs without boxing points or fetching models per pair.
        if (!_carObstacles) _carObstacles = [NSMutableData data];
        if (!_walkerPositions) _walkerPositions = [NSMutableData data];
        _carObstacles.length = _fleet.count * sizeof(HCarObstacle);
        _walkerPositions.length = 2 * _people.count * sizeof(simd_float2);
        HCarObstacle *cars = _carObstacles.mutableBytes;
        simd_float2 *walkers = _walkerPositions.mutableBytes;
        traffic.cars = cars;
        traffic.walkers = walkers;
        NSArray<LCLocalZebraCrossing *> *local=[_city respondsToSelector:@selector(localYieldCrossings)]?_city.localYieldCrossings:nil;
        NSMutableArray<LCLocalZebraCrossing *> *occupied=nil;
        if(local.count){
            occupied=[NSMutableArray array];
            NSMutableSet<LCLocalZebraCrossing *> *seen=[NSMutableSet set];
            BOOL spatial=[_city respondsToSelector:@selector(localYieldCrossingsAt:)];
            void (^inspect)(HPerson *)=^(HPerson *person){
                if(person.activity!=HActivityOnFoot)return;
                NSArray<LCLocalZebraCrossing *> *near=spatial?[self->_city localYieldCrossingsAt:person.position]:local;
                if(!near.count)return;
                float level=NAN;
                for(LCLocalZebraCrossing *cross in near){
                    if([seen containsObject:cross]||simd_distance(person.position,cross.first)>cross.length+34.f)continue;
                    if(!isfinite(level))level=person==self->_player?self.playerBase:(person.transitHeight?person.transitHeight.floatValue:[self->_city surface:person.position from:nil]);
                    if(HZebraPedestrianEngaged(cross,person,level)){[seen addObject:cross];[occupied addObject:cross];}
                }
            };
            inspect(_player);for(HPerson *person in _people)inspect(person);
#if TARGET_OS_OSX
            if(HPRouteTraceActive)for(LCLocalZebraCrossing *cross in local)if(cross.walk==3117){
                printf("ACTUAL_LIVE_ZEBRA t=%.3f walk=%ld occupied=%d first=(%.4f,%.4f) last=(%.4f,%.4f) paint=(%.4f,%.4f) half=%.3f\n",self->_elapsed,(long)cross.walk,[occupied containsObject:cross],cross.first.x,cross.first.y,cross.last.x,cross.last.y,cross.deckMin,cross.deckMax,cross.paintHalfWidth);
                for(HPerson *person in self->_people)if(person.activity==HActivityOnFoot&&HPRouteTraceAtSite(person.position,16.f)){
                    float level=person.transitHeight?person.transitHeight.floatValue:[self->_city surface:person.position from:nil];
                    simd_float2 q=person.position-cross.first;HPatrol *path=person.patrol;
                    printf("ACTUAL_LIVE_ZEBRA_PED t=%.3f id=%s xy=(%.5f,%.5f) yaw=%.4f speed=%.3f level=%.3f along=%.4f lateral=%.4f engaged=%d next=%ld\n",self->_elapsed,person.identifier.UTF8String?:"-",person.position.x,person.position.y,person.yaw,person.speed,level,simd_dot(q,cross.direction),simd_dot(q,cross.normal),HZebraPedestrianEngaged(cross,person,level),(long)path.next);
                }
            }
#endif
        }
        for (HCar *other in _fleet) {
            if (_gradeTraffic && other.patrol.heights && !other.travelHeight) [self updateRouteHeight:other];
            // NAN denotes ordinary ground traffic; resolve height only for
            // a nearby pair where one participant uses a different level.
            float level=_gradeTraffic && other.travelHeight ? other.travelHeight.floatValue : NAN;
            cars[traffic.carCount++] = (HCarObstacle){other.position,other.model.halfSize,other,level};
            if (other.flow && _city.hasSignals) stops[other.identifier] = [other signalLimitIn:_city time:_elapsed];
            if(other.flow)for(LCLocalZebraCrossing *cross in occupied)for(LCLocalZebraApproach *approach in cross.approaches){
                NSNumber *stop=HZebraVehicleLimit(cross,approach,other);
                NSNumber *old=stops[other.identifier];
#if TARGET_OS_OSX
                if(cross.walk==3117&&other.flow.integerValue==approach.flow&&HPRouteTraceAtSite(other.position,38.f)){
                    simd_float2 f=HForward(other.yaw),r={-f.y,f.x},half=other.model.halfSize;
                    float extent=fabsf(simd_dot(f,approach.normal))*half.y+fabsf(simd_dot(r,approach.normal))*half.x;
                    printf("ACTUAL_LIVE_ZEBRA_STOP t=%.3f id=%s model=%s flow=%ld xy=(%.5f,%.5f) yaw=%.5f speed=%.3f half=(%.4f,%.4f) actualNoseGap=%.5f sourceStop=(%.5f,%.5f) pathNext=%ld stopSegment=%ld projectedLimit=%.5f priorSignal=%.5f\n",_elapsed,other.identifier.UTF8String,other.model.identifier.UTF8String,(long)approach.flow,other.position.x,other.position.y,other.yaw,other.speed,half.x,half.y,simd_dot(approach.stopPoint-other.position,approach.normal)-extent,approach.stopPoint.x,approach.stopPoint.y,(long)other.patrol.next,(long)approach.stopSegment,stop?stop.floatValue:INFINITY,old?old.floatValue:INFINITY);
                }
#endif
                if(stop&&(!old||stop.floatValue<old.floatValue))stops[other.identifier]=stop;
            }
        }
        limits=[HCar approachLimits:_fleet signals:stops gradeCity:traffic.gradeCity];
        for (HPerson *p in _people) if (p.activity == HActivityOnFoot) {
            walkers[traffic.walkerCount++] = p.position;
            walkers[traffic.walkerCount++] = p.position + HForward(p.yaw)*(p.speed*1.1f);
        }
    }
    HTrafficIndex indexStorage,*trafficIndex=&indexStorage;
    int carLinks[MAX(1,traffic.carCount)], walkerLinks[MAX(1,traffic.walkerCount)];
    HIndexTraffic(trafficIndex,traffic,carLinks,walkerLinks);
    HPhysicsStreet *street = [HPhysicsStreet new];
    street.city = _city; street.driving = driver; street.level = _travelHeight; street.serviceVehicle=serviceCar.identifier;
    NSValue *pedestrian = driver ? nil : HBox(_player.position);
    for (HGarageGate *gate in _gates) [gate updateCars:_fleet pedestrian:pedestrian dt:dt];
    [self.physics step:_fleet dt:dt driver:load street:street gates:_gates controls:^BOOL(HCar *c, HCarControls *out) {
        if ([driver isEqual:c.identifier]) *out = [c drive:input dt:dt];
        else if ([parked isEqual:c.identifier]) *out = HControls(0,0,0);
        else if (!c.patrol) return NO;
        else {
            HCarObstacle nearbyCars[MAX(1,traffic.carCount)];
            simd_float2 nearbyWalkers[MAX(1,traffic.walkerCount)];
            HTrafficSnapshot near=HNearbyTraffic(trafficIndex,traffic,c,nearbyCars,nearbyWalkers);
            *out = [c trafficControls:dt player:self->_player.position traffic:near approach:limits[c.identifier]];
#if TARGET_OS_OSX
            if(HPRouteTraceAtSite(c.position,38.f))HPRouteTraceCar(c,near,*out,stops[c.identifier],limits[c.identifier],self->_elapsed);
#endif
            if(c==serviceCar && isfinite(serviceCap)){float effort=fminf(out->drive-out->brake,HClamp((serviceCap-c.speed)/dt,-7.5f,2.6f));out->drive=fmaxf(0,effort);out->brake=fmaxf(0,-effort);}
        }
        return YES;
    }];
    if (_gradeTraffic) for (HCar *other in _fleet) [self updateRouteHeight:other];
    HPhysicsStrike *hit = _physics.strike;
    if(hit){
        [_city strike:hit.origin direction:hit.direction reach:hit.reach height:self.playerBase+1.05f time:_elapsed];
        if(_servicePilot&&driver)[self reportCivicStrike:hit car:[self carNamed:driver] demand:input.gas-input.brake];
    }
}

// MARK: - Opt-in fictional city service; no NPCs are spawned or repositioned
- (BOOL)enableServiceResponsePilot {
    if(_trafficStarted||_servicePilot||!_gradeTraffic||![_city respondsToSelector:@selector(serviceBays)]||!_city.serviceBays.count)return NO;
    _servicePilot=YES;
    HCityResponseReset(&_responseState);
    return YES;
}
- (BOOL)serviceEligible:(HCar *)car {
    return car && [car.model.identifier isEqualToString:@"regent"] &&
        car.civilianDriver && !car.bus && !car.damage && car.flow &&
        car.flow.integerValue>=0 && car.flow.integerValue<self.throughFlowCount &&
        !car.patrol.circuit && !car.patrol.journeyDestination &&
        ![_persistent containsObject:car.identifier] && ![_carIDs containsObject:car.identifier] &&
        ![_carTransition.identifier isEqual:car.identifier] &&
        ![_civilianExit.identifier isEqual:car.identifier] &&
        ![self.occupiedCar isEqual:car.identifier] &&
        [car.identifier hasPrefix:@"through-"] && !_throughSlots[car.identifier] &&
        [_fleet indexOfObjectIdenticalTo:car]!=NSNotFound;
}
- (void)allocateServiceRoles {
    _serviceStoryPeople=[NSMutableSet set];_serviceStoryCars=[NSMutableSet set];_serviceDuties=[NSMutableArray arrayWithCapacity:2];
    [self collectMissionIDs:_missions from:0 actors:_serviceStoryPeople cars:_serviceStoryCars];
    NSMutableData *rows=[NSMutableData dataWithLength:_fleet.count*sizeof(HServiceRoleCandidate)];
    HServiceRoleCandidate *candidates=rows.mutableBytes;
    for(NSUInteger i=0;i<_fleet.count;i++){
        HCar *car=_fleet[i];
        BOOL eligible=[self serviceEligible:car];
        if(eligible&&[_city respondsToSelector:@selector(serviceBays)]&&_city.serviceBays.count){
            // Actual city-service beats are independent of incidents/player input.
            BOOL served=NO;for(NSDictionary *bay in _city.serviceBays)if([bay[@"flow"] isEqual:car.flow]&&[bay[@"enter"] integerValue]>car.patrol.next){served=YES;break;}
            eligible=served;
        }
        NSNumber *ground=eligible?[_city groundSurfaceAt:car.position]:nil;
        BOOL groundCar=ground&&(!car.travelHeight||fabsf(car.travelHeight.floatValue-ground.floatValue)<=.5f);
        candidates[i]=(HServiceRoleCandidate){(uint64_t)car.style+1,car.position.x,car.position.y,groundCar&&eligible};
        // Only eligible actors participate in the uniqueness check; local/bus
        // style namespaces are unrelated to ordinary through vehicles.
        if(!candidates[i].eligible)candidates[i].identity=0;
    }
    uint64_t ids[HServiceRoleLimit];
    simd_float2 lo=_city.low,hi=_city.high;
    float half=fmaxf(fmaxf(fabsf(lo.x),fabsf(lo.y)),fmaxf(fabsf(hi.x),fabsf(hi.y)));
    size_t count=HServiceRoles(candidates,_fleet.count,half,ids);
    NSMutableArray *roles=[NSMutableArray array];
    for(size_t n=0;n<count;n++)for(NSUInteger i=0;i<_fleet.count;i++)
        if(candidates[i].eligible&&candidates[i].identity==ids[n]){HCar *car=_fleet[i];car.cityServiceRole=YES;[roles addObject:car.identifier];break;}
    _serviceRoles=[roles copy];
}
- (unsigned)civicAlert {return _servicePilot?_responseState.level:0;}
- (NSDictionary *)serviceResponseReview {
    NSMutableArray *roles=[NSMutableArray array];
    for(NSString *identifier in _serviceRoles){
        HCar *car=[self carNamed:identifier];
        [roles addObject:@{@"id":identifier,@"active":@([self serviceEligible:car]&&car.cityServiceRole),
            @"flow":car.flow?:@(-1),@"next":@(car.patrol.next),@"x":@(car?car.position.x:0),@"z":@(car?car.position.y:0)}];
    }
    HCivicDuty *active=_serviceDuties.firstObject;for(HCivicDuty *d in _serviceDuties)if(d.eventID){active=d;break;}
    NSMutableArray *duties=[NSMutableArray array];for(HCivicDuty *d in _serviceDuties)[duties addObject:@{@"id":d.actor.identifier,@"event":@(d.eventID),@"bay":@[@(d.route.serviceDock.destination.x),@(d.route.serviceDock.destination.y)],@"atStop":@(d.atStop)}];
    return @{@"duties":duties,@"enabled":@(_servicePilot),@"roles":roles,@"contacts":@(_serviceContacts),@"unseen":@(_serviceUnseen),
        @"reports":@(_serviceReports),@"deferred":@(_serviceDeferred),@"released":@(_serviceReleased),
        @"dockEvent":@(active.eventID),@"reportedDockStops":@(_serviceReportedStops),@"reportedDockReturns":@(_serviceReportedReturns), @"routineBay":active.route.serviceDock?@[ @(active.route.serviceDock.destination.x),@(active.route.serviceDock.destination.y) ]:@[], @"dockStops":@(_serviceDockStops),@"dockReturns":@(_serviceDockReturns),@"assignments":@(_serviceAssignments),@"level":@(_responseState.level),@"assignment":active.actor.identifier?:@"",@"lastReport":_serviceLastReport?:@{}};
}
- (BOOL)serviceOrdinaryPerson:(HPerson *)p {
    return p && p.activity==HActivityOnFoot && p!=_ward && p!=_pike && (p.agenda||p.patrol) &&
        ![_missionActors containsObject:p.identifier] && ![_serviceStoryPeople containsObject:p.identifier];
}
- (BOOL)serviceClearSight:(simd_float2)a level:(float)ay to:(simd_float2)b level:(float)by excluding:(HCar *)ignored {
    if(!isfinite(ay)||!isfinite(by)||fabsf(ay-by)>1.5f)return NO;
    simd_float3 eye={a.x,ay+1.55f,a.y}, target={b.x,by+1.35f,b.y};
    if([_city cameraScale:eye boom:target-eye]<.999f || [_city cameraScale:target boom:eye-target]<.999f)return NO;
    // City camera geometry is static; closed gates and actual vehicle bodies
    // must also obstruct the scene observation.
    int steps=MAX(1,(int)ceilf(simd_distance(a,b)*4));
    for(int i=1;i<steps;i++){
        float t=(float)i/steps;simd_float2 q=a+(b-a)*t;float y=eye.y+(target.y-eye.y)*t;
        for(HGarageGate *gate in _gates)if(fabsf(gate.floor-y)<2.25f&&[gate blocks:q radius:.05f])return NO;
    }
    // Analytic ray in each nearby vehicle's oriented frame: one test per
    // body, rather than a full fleet scan for every quarter metre of ray.
    float length=simd_distance(a,b);
    for(HCar *car in _fleet){
        if(car==ignored||simd_distance_squared(a,car.position)<.0001f||
           simd_distance(a,car.position)>length+simd_length(car.model.halfSize)+.1f)continue;
        float floor=car.travelHeight?car.travelHeight.floatValue:[_city bed:car.position];
        float h=car.model.height*.5f,mid=floor+h;
        simd_float2 f=HForward(car.yaw),r={-f.y,f.x},da=a-car.position,db=b-car.position;
        const float u[]={simd_dot(da,r),eye.y-mid,simd_dot(da,f)},v[]={simd_dot(db,r),target.y-mid,simd_dot(db,f)};
        const float half[]={car.model.halfSize.x+.05f,h,car.model.halfSize.y+.05f};
        if(HCitySightCrossesBox(u,v,half))return NO;
    }
    return YES;
}
// Select an ordinary municipal service round before/independently of any
// simulated incident, or a nearby public bay for a reported game event.
// A miss simply defers: never spawn, teleport, change layers or waive traffic.
- (HCivicDuty *)chooseServiceDock:(HResponsePoint)place routine:(BOOL)routine {
    NSUInteger responders=0;for(HCivicDuty *d in _serviceDuties)responders+=(d.eventID!=0);
    if(!routine&&responders<HCityResponseBudget(&_responseState)){
        for(HCivicDuty *d in _serviceDuties){
            HCar *car=d.actor;HServiceDock *dock=d.route.serviceDock;
            if(d.eventID||d.atStop||!dock||car.patrol!=d.route||!car.cityServiceRole||!car.civilianDriver)continue;
            simd_float2 q=dock.destination;float remaining=simd_distance(car.position,q);
            if(remaining<8.f||remaining>205.f||fabsf([_city trafficGround:q]-place.elevation)>1.5f||simd_distance(q,(simd_float2){place.x,place.z})>28.f)continue;
            if([dock acceptReportBeforeStopping]){d.eventID=_responseState.latestEventID;return d;}
        }
    }
    if(_serviceDuties.count>=2||(routine&&_serviceDuties.count)||(!routine&&responders>=HCityResponseBudget(&_responseState))||
       ![_city respondsToSelector:@selector(serviceBays)]||!_city.serviceBays.count)return nil;
    NSInteger bestStyle=NSIntegerMax;float bestDistance=INFINITY;NSDictionary *chosen=nil;HCar *actor=nil;
    for(NSString *identifier in _serviceRoles){
        HCar *car=[self carNamed:identifier];if(![self serviceEligible:car]||!car.cityServiceRole||car.patrol.serviceDock)continue;
        for(NSDictionary *bay in _city.serviceBays){
            if(![car.flow isEqual:bay[@"flow"]])continue;simd_float2 q=HVec(bay[@"stop"]);
            if(!routine&&(simd_distance(q,(simd_float2){place.x,place.z})>28.f||fabsf([_city trafficGround:q]-place.elevation)>1.5f||simd_distance(car.position,q)>205))continue;
            NSInteger entry=[bay[@"enter"] integerValue],next=car.patrol.next;
            if(next<1||entry<=next||entry+1>=car.patrol.route.count)continue;
            float run=simd_distance(car.position,HVec(car.patrol.route[next]));
            for(NSInteger j=next;j<entry&&run<300;j++)run+=simd_distance(HVec(car.patrol.route[j]),HVec(car.patrol.route[j+1]));
            if(run<8||run>300||run>bestDistance+.01f||(fabsf(run-bestDistance)<.01f&&car.style>=bestStyle))continue;
            BOOL free=YES;for(HCar *other in _fleet)if(other!=car&&simd_distance(other.position,q)<7){free=NO;break;}
            for(HCivicDuty *d in _serviceDuties)if(simd_distance(d.route.serviceDock.destination,q)<8)free=NO;
            if(!free)continue;chosen=bay;actor=car;bestDistance=run;bestStyle=car.style;
        }
    }
    if(!actor)return nil;HPatrol *branch=[HServiceDock branch:actor.patrol bay:chosen];if(!branch||(!routine&&![branch.serviceDock acceptReportBeforeStopping]))return nil;
    HCivicDuty *d=[HCivicDuty new];d.actor=actor;d.route=branch;d.eventID=routine?0:_responseState.latestEventID;
    [_serviceDuties addObject:d];actor.patrol=branch;++_serviceAssignments;return d;
}
- (void)updateServicePass {
    // Retry an active original report at most once per simulated second. No
    // teleport/spawn on a miss. Once decay clears it there is no stale dispatch.
    if(_pendingCivicEvent&&(!_responseState.level||_pendingCivicEvent!=_responseState.latestEventID))_pendingCivicEvent=0;
    if(_pendingCivicEvent&&_elapsed>=_nextCivicAttempt){_nextCivicAttempt=_elapsed+1;
        HCivicDuty *d=[self chooseServiceDock:_pendingCivicPlace routine:NO];if(d){_pendingCivicEvent=0;NSMutableDictionary *r=[_serviceLastReport mutableCopy];r[@"actor"]=d.actor.identifier;_serviceLastReport=[r copy];}}
    if(!_serviceDuties.count&&!_responseState.level&&_elapsed>=_nextCivicRound){_nextCivicRound=_elapsed+120;[self chooseServiceDock:(HResponsePoint){0} routine:YES];}
    for(NSInteger n=(NSInteger)_serviceDuties.count-1;n>=0;n--){HCivicDuty *d=_serviceDuties[n];HCar *car=d.actor;HPatrol *path=car.patrol;
        BOOL valid=path==d.route&&[self carNamed:car.identifier]==car&&car.civilianDriver&&car.cityServiceRole&&path.serviceDock;
        if(!valid){++_serviceReleased;[_serviceDuties removeObjectAtIndex:n];continue;}
        // Cosmetic body wear cannot strand a car half way through a maneuver.
        HServiceDock *dock=path.serviceDock;
        if(dock.stopped&&!d.atStop){++_serviceDockStops;if(d.eventID)++_serviceReportedStops;d.atStop=YES;}
        if([dock rejoined:path car:car]){car.patrol=dock.original;++_serviceDockReturns;if(d.eventID)++_serviceReportedReturns;++_serviceReleased;[_serviceDuties removeObjectAtIndex:n];}
    }
}
- (void)reportCivicStrike:(HPhysicsStrike *)hit car:(HCar *)car demand:(float)demand {
    unsigned severity=HCityStaticContactSeverity(hit.newBarrier,hit.otherVehicle,hit.damageAdvanced,hit.priorSpeed,hit.normalLoss,demand);
    if(!severity||!car||![self.occupiedCar isEqual:car.identifier]||_carTransition||_civilianExit||
       [_serviceStoryCars containsObject:car.identifier]||[self.missions.step[@"requireCar"] isEqual:car.identifier])return;
    simd_float2 point=car.position;NSNumber *ground=[_city groundSurfaceAt:point];
    if(!ground||fabsf(self.playerBase-ground.floatValue)>.5f)return;
    ++_serviceContacts;HPerson *witness=nil;

    for(HPerson *person in _people){
        if(![self serviceOrdinaryPerson:person]||simd_distance_squared(point,person.position)>18*18)continue;
        NSNumber *height=[_city groundSurfaceAt:person.position];if(!height||fabsf(height.floatValue-ground.floatValue)>1.5f||
            simd_dot(HForward(person.yaw),point-person.position)<=0)continue;
        if([self serviceClearSight:person.position level:height.floatValue to:point level:ground.floatValue excluding:car]){witness=person;break;}
    }
    if(!witness){++_serviceUnseen;return;}
    // Use real logical vehicle identity, not collision position or an array slot.
    uint64_t subject=14695981039346656037ull;for(const unsigned char *c=(const unsigned char *)car.identifier.UTF8String;*c;c++)subject=(subject^*c)*1099511628211ull;
    HResponsePoint place={point.x,point.y,ground.floatValue};HCityIncident event={++_responseSequence,subject?:1,HIncidentDamage,severity,true,true,true,false,place};
    if(!HCityResponseReport(&_responseState,event))return;++_serviceReports;HCivicDuty *duty=[self chooseServiceDock:place routine:NO];_pendingCivicEvent=duty?0:event.eventID;if(!duty){++_serviceDeferred;_pendingCivicPlace=place;_nextCivicAttempt=_elapsed+1;}
    _serviceLastReport=@{@"event":@(event.eventID),@"kind":@"static game contact",@"severity":@(severity),@"subject":car.identifier,@"witness":witness.identifier,
        @"x":@(point.x),@"z":@(point.y),@"actor":duty.actor.identifier?:@""};
}

// A fresh local index after physics keeps the pedestrians' decisions based
// on actual current vehicle poses. Mission characters keep their authored
// behavior and cold itineraries remain analytical, not part of this update.
// Optional first passenger pilot. The only paths outside the coach are
// short connectors from/to exact authored off-through walk anchors; every
// sample is tested against the actual collision map and nearby actors.
// This neither changes a bus schedule nor adds a population/traffic slot.
static NSValue *TransitPoint(simd_float2 point,float y) {
    return [NSValue valueWithSCNVector3:SCNVector3Make(point.x,y,point.y)];
}
static simd_float3 TransitPosition(NSValue *value) {
    SCNVector3 p=value.SCNVector3Value;return (simd_float3){p.x,p.y,p.z};
}
static float TransitPathTime(simd_float3 origin,NSArray<NSValue *> *path,float yaw) {
    float seconds=0;
    for(NSValue *value in path) {
        simd_float3 next=TransitPosition(value),delta=next-origin;
        if(simd_length_squared(delta.xz)>.0001f) {
            float bearing=HBearing(delta.xz);
            seconds+=fabsf(HShortAngle(bearing-yaw))/5.f;yaw=bearing;
        }
        seconds+=simd_length(delta)/1.75f;origin=next;
    }
    return seconds+.12f; // fixed-step margin
}
- (NSUInteger)transitBoardedCount {return _transitBoardedCount;}
- (NSUInteger)transitAlightedCount {return _transitAlightedCount;}
- (NSUInteger)transitMatchedWaits {return _transitMatchedWaits;}
- (NSUInteger)transitRejectedGeometry {return _transitRejectedGeometry;}
- (NSUInteger)transitRejectedTime {return _transitRejectedTime;}
- (NSString *)transitPilotResident {return _transitPassenger.person.identifier;}
- (NSString *)transitPilotBus {return _transitPassenger.car.identifier;}
- (NSInteger)transitPilotPhase {return _transitPassenger.phase;}
- (BOOL)transitPilotFault {return _transitPilotFault;}
- (BOOL)transitClear:(simd_float3)p person:(HPerson *)person bus:(HCar *)bus outside:(BOOL)outside {
    NSNumber *ground=[_city groundSurfaceAt:p.xz];
    if(!ground||fabsf(p.y-ground.floatValue)>.75f||![_city contains:p.xz margin:.24f]||
       [_city blocks:p.xz radius:.24f altitude:p.y+.25f travelHeight:ground])return NO;
    if(outside&&[bus bodyDistanceTo:p.xz]<.31f)return NO;
    if(_player.activity==HActivityOnFoot&&simd_distance(_player.position,p.xz)<.85f&&fabsf(self.playerBase-ground.floatValue)<1.2f)return NO;
    for(HCar *car in _fleet)if(car!=bus&&[car bodyDistanceTo:p.xz]<.35f&&
        fabsf([_city surface:car.position from:car.travelHeight]-ground.floatValue)<1.2f)return NO;
    for(HPerson *other in _people)if(other!=person&&other.activity==HActivityOnFoot&&simd_distance(other.position,p.xz)<.50f&&
        fabsf([_city surface:other.position from:nil]-ground.floatValue)<1.2f)return NO;
    return YES;
}
- (BOOL)transitPathClear:(NSArray<NSValue *> *)path from:(simd_float3)origin person:(HPerson *)person bus:(HCar *)bus outside:(BOOL)outside {
    for(NSValue *value in path) {
        simd_float3 end=TransitPosition(value);int checks=MAX(1,(int)ceilf(simd_distance(origin,end)/.12f));
        for(int i=1;i<=checks;++i)if(![self transitClear:simd_mix(origin,end,(float)i/checks) person:person bus:bus outside:outside])return NO;
        origin=end;
    }
    return YES;
}
// A short outside connector is fitted to actual native support and
// collision geometry, never to a manufactured sign or pose. Existing
// straight path remains first choice. Alternatives are measured local
// deviations around a real pole and cannot cross the projected bus side.
- (BOOL)transitStaticConnector:(NSArray<NSValue *> *)path from:(simd_float3)origin level:(float)level
                   sideOrigin:(simd_float2)sideOrigin side:(simd_float2)side minimum:(float)minimum {
    for(NSValue *value in path){
        simd_float3 target=TransitPosition(value);int checks=MAX(1,(int)ceilf(simd_distance(origin.xz,target.xz)/.12f));
        for(int i=0;i<=checks;++i){
            simd_float2 point=simd_mix(origin.xz,target.xz,(float)i/checks);NSNumber *ground=[_city groundSurfaceAt:point];
            if(!ground||fabsf(ground.floatValue-level)>.3f||![_city contains:point margin:.24f]||
               [_city blocks:point radius:.24f altitude:ground.floatValue+.25f travelHeight:ground]||
               (minimum>0&&simd_dot(point-sideOrigin,side)<minimum-.0001f))return NO;
        }
        origin=target;
    }
    return YES;
}
- (NSArray<NSValue *> *)transitBendFrom:(simd_float3)origin to:(simd_float3)target level:(float)level
                    sideOrigin:(simd_float2)sideOrigin side:(simd_float2)side minimum:(float)minimum
                    person:(HPerson *)person bus:(HCar *)bus {
    if(!self.transitBendConnectorsEnabled)return nil;
    simd_float2 d=target.xz-origin.xz;float distance=simd_length(d);if(distance<.45f||distance>4.f)return nil;
    simd_float2 u=d/distance,lateral={-u.y,u.x};NSArray<NSValue *> *best=nil;float bestLength=INFINITY;
    // Same finite candidate set as the packed-geometry feasibility audit.
    // Keep shortest clear path; do not modify radius, physical door or dwell.
    for(int k=0;k<5;++k)for(int sign=-1;sign<=1;sign+=2)for(int shape=0;shape<4;++shape){
        float offset=(.30f+.15f*k)*sign;NSMutableArray *path=[NSMutableArray array];BOOL valid=YES;
        float f[2]={shape==3?.32f:(.35f+.15f*shape),.68f};int bends=shape==3?2:1;
        for(int j=0;j<bends;++j){simd_float2 p=origin.xz+d*f[j]+lateral*offset;NSNumber *ground=[_city groundSurfaceAt:p];
            if(!ground){valid=NO;break;}[path addObject:TransitPoint(p,ground.floatValue)];}
        if(!valid)continue;[path addObject:TransitPoint(target.xz,target.y)];
        float length=0;simd_float3 previous=origin;for(NSValue *value in path){simd_float3 point=TransitPosition(value);length+=simd_distance(previous.xz,point.xz);previous=point;}
        if(length>=bestLength||length>distance+1.6f||![self transitStaticConnector:path from:origin level:level sideOrigin:sideOrigin side:side minimum:minimum])continue;
        if(person&&bus&&![self transitPathClear:path from:origin person:person bus:bus outside:YES])continue;
        best=path.copy;bestLength=length;
    }
    return best;
}
- (NSArray<NSValue *> *)transitOutsideFrom:(simd_float3)origin to:(simd_float3)target level:(float)level
                    person:(HPerson *)person bus:(HCar *)bus {
    // Preserve original exact direct native path and dynamic gate first.
    NSArray *straight=@[TransitPoint(target.xz,target.y)];if([self transitPathClear:straight from:origin person:person bus:bus outside:YES])return straight;
    simd_float2 nose=HForward(bus.yaw),side={-nose.y,nose.x};
    return [self transitBendFrom:origin to:target level:level sideOrigin:bus.position side:side minimum:bus.model.halfSize.x+.31f person:person bus:bus];
}
- (NSArray<NSValue *> *)transitDoorPath:(HCar *)bus sign:(simd_float2)sign {
    // bus.py's original shell: door center along hinge+.5m, two measured
    // tread surfaces .35/.49m and contiguous aisle floor .61m. The front
    // right first row has no seat, leaving this exact standing vestibule.
    if(!bus.bus||(![bus.model.identifier isEqual:@"bus1"]&&![bus.model.identifier isEqual:@"bus2"])||
       fabsf(bus.speed)>.05f||bus.bus.opening<.96f||bus.damage)return nil;
    float w=bus.model.halfSize.x,z=bus.model.hinge.y+.5f;
    simd_float2 nose=HForward(bus.yaw),right={-nose.y,nose.x},door=[bus worldPoint:(simd_float2){w,z}],
        delta=sign-door,stance=[bus worldPoint:(simd_float2){w+.36f,z}];
    NSNumber *base=[_city groundSurfaceAt:bus.position],*kerb=[_city groundSurfaceAt:stance];
    if(!base||!kerb||fabsf(base.floatValue-kerb.floatValue)>.25f||
       fabsf([_city surface:bus.position from:bus.travelHeight]-base.floatValue)>.35f||
       simd_dot(delta,right)<.25f||simd_dot(delta,right)>4.4f||fabsf(simd_dot(delta,nose))>.55f)return nil;
    return @[TransitPoint(stance,kerb.floatValue),
             TransitPoint([bus worldPoint:(simd_float2){w-.14f,z}],base.floatValue+.35f),
             TransitPoint([bus worldPoint:(simd_float2){w-.37f,z}],base.floatValue+.49f),
             TransitPoint([bus worldPoint:(simd_float2){0,z}],base.floatValue+.61f)];
}
- (void)transitSetPath:(NSArray<NSValue *> *)path phase:(HTransitPilotPhase)phase {
    _transitPassenger.path=path;_transitPassenger.next=0;_transitPassenger.phase=phase;
}
- (simd_float3)transitPersonPoint:(HPerson *)person {
    return (simd_float3){person.position.x,person.transitHeight?person.transitHeight.floatValue:[_city bed:person.position],person.position.y};
}
- (BOOL)transitStep:(float)dt outside:(BOOL)outside {
    HTransitPassengerPilot *s=_transitPassenger;HPerson *p=s.person;
    if(s.next>=s.path.count)return YES;
    simd_float3 origin=[self transitPersonPoint:p],target=TransitPosition(s.path[s.next]),delta=target-origin;
    float remain=simd_length(delta);
    if(remain<.012f) { // terminal tolerance: <= one centimetre
        if(![self transitClear:target person:p bus:s.car outside:outside]){p.speed=0;return NO;}
        p.position=target.xz;p.transitHeight=@(target.y);s.next++;p.speed=0;return s.next>=s.path.count;
    }
    float bearing=HBearing(delta.xz);[p turnToward:bearing dt:dt];
    if(fabsf(HShortAngle(bearing-p.yaw))>.23f){p.speed=0;return NO;}
    float step=fminf(remain,1.75f*dt);simd_float3 point=origin+delta*(step/remain);
    if(![self transitClear:point person:p bus:s.car outside:outside]){p.speed=0;return NO;}
    p.position=point.xz;p.transitHeight=@(point.y);p.speed=step/dt;
    return NO;
}
- (void)transitResumeAt:(NSNumber *)node alighted:(BOOL)alighted {
    HTransitPassengerPilot *s=_transitPassenger;HPerson *p=s.person;
    // Both arrival and cancelled approach rejoin the ordinary agenda only
    // at the exact graph node physically reached through the connector.
    if(![_walkNetwork resumeTransitPerson:p node:node time:_elapsed]){_transitPilotFault=YES;return;}
    [p enter:HActivityOnFoot vehicle:nil at:p.position];p.transitPilot=NO;p.transitHeight=nil;p.transitLanding=nil;
    if(alighted)++_transitAlightedCount;
    _transitPassenger=nil;
}
// A projected future door position is a static preflight, not a rider
// spawn or a forced bus pose. The real stop must still pass dynamic checks
// on actual arrival. Excludes through-pole connectors before boarding.
- (NSArray<NSValue *> *)transitProjectedConnector:(HBusStop *)stop anchor:(NSNumber *)node model:(HCarModel *)model {
    simd_float2 u=stop.direction,right={-u.y,u.x},stance=stop.doorLanePoint+right*(model.halfSize.x+.36f),
        goal=[_walkNetwork transitAnchorPosition:node];
    NSNumber *level=[_city groundSurfaceAt:stance],*goalLevel=[_city groundSurfaceAt:goal];if(!level||!goalLevel)return nil;
    simd_float3 origin={goal.x,goalLevel.floatValue,goal.y},target={stance.x,level.floatValue,stance.y};
    NSArray *straight=@[TransitPoint(stance,level.floatValue)];
    // Original preflight exact support and collision checks (minimum zero
    // preserves existing direct allowance). No changed central route.
    if([self transitStaticConnector:@[TransitPoint(goal,goalLevel.floatValue)] from:target level:level.floatValue sideOrigin:stop.doorLanePoint side:right minimum:0])return straight;
    return [self transitBendFrom:origin to:target level:level.floatValue sideOrigin:stop.doorLanePoint side:right minimum:model.halfSize.x+.31f person:nil bus:nil];
}
- (BOOL)transitFutureStop:(HBusStop *)stop anchor:(NSNumber *)node model:(HCarModel *)model {
    return [self transitProjectedConnector:stop anchor:node model:model]!=nil;
}
- (NSArray<NSDictionary *> *)transitConnectorReview {
    // Actual native model, stop and graph attachment; static path only.
    NSMutableArray *rows=[NSMutableArray array];
    for(HCar *bus in _fleet)if(bus.bus)for(NSUInteger i=0;i<bus.bus.stops.count;++i){
        HBusStop *stop=bus.bus.stops[i];NSNumber *node=[_walkNetwork transitAnchorAtSign:stop.sign];if(!node)continue;
        NSArray *path=[self transitProjectedConnector:stop anchor:node model:bus.model];simd_float2 origin=[_walkNetwork transitAnchorPosition:node];
        NSMutableArray *points=[NSMutableArray arrayWithObject:@[@(origin.x),@(origin.y)]];float metres=0;simd_float2 previous=origin;
        for(NSValue *value in path){simd_float3 p=TransitPosition(value);[points addObject:@[@(p.x),@(p.z)]];metres+=simd_distance(previous,p.xz);previous=p.xz;}
        [rows addObject:@{@"vehicle":bus.identifier,@"model":bus.model.identifier,@"sign":@[@(stop.sign.x),@(stop.sign.y)],@"node":node,
                          @"valid":@(path!=nil),@"bends":@(path.count?path.count-1:0),@"points":points,@"length":@(metres)}];
    }
    return rows;
}
// Geometry-only: neither a preflight query nor a review may publish service or alter residents.
- (NSMutableDictionary<NSString *,HWalkTransitOffer *> *)boardableTransitPairsFor:(NSArray<HCar *> *)fleet {
    NSMutableDictionary *pairs=[NSMutableDictionary dictionary];
    for(HCar *bus in fleet)if(bus.bus)for(NSUInteger i=0;i<bus.bus.stops.count;++i){
        HBusStop *stop=bus.bus.stops[i];NSNumber *origin=[_walkNetwork transitAnchorAtSign:stop.sign];if(!origin)continue;
        // Bound by the real service topology, not an arbitrary number of
        // metres: exactly the next scheduled stop, including across its seam.
        if(bus.bus.stops.count<2)continue;
        NSUInteger nextIndex=(i+1)%bus.bus.stops.count;
        HBusStop *next=bus.bus.stops[nextIndex];NSNumber *destination=[_walkNetwork transitAnchorAtSign:next.sign];
        if(!destination||[destination isEqual:origin]||![self transitFutureStop:stop anchor:origin model:bus.model]||![self transitFutureStop:next anchor:destination model:bus.model])continue;
        HWalkTransitOffer *pair=[HWalkTransitOffer new];pair.vehicle=bus.identifier;pair.serviceNumber=bus.bus.serviceNumber;pair.origin=origin;pair.destination=destination;
        NSNumber *reserve=[_walkNetwork reservePadAtStop:origin];
        if(reserve&&[self transitFutureStop:stop anchor:reserve model:bus.model])pair.alternateOrigin=reserve;
        pairs[[NSString stringWithFormat:@"%@/%lu",bus.identifier,(unsigned long)i]]=pair;
    }
    return pairs;
}
- (void)prepareTransitLegs {
    if(_transitLegs)return;
    _transitLegs=[self boardableTransitPairsFor:(_scheduledCoaches?:_fleet)];
    if(self.transitSchedulePilotEnabled) {
        [_walkNetwork publishTransitLegs:_transitLegs.allValues];
        NSMutableDictionary *byDeparture=[NSMutableDictionary dictionary];NSMutableArray *all=[NSMutableArray array];
        for(HCar *bus in (_scheduledCoaches?:_fleet))if(bus.bus.stops.count>=2&&bus.patrol.speed>0){
            NSArray *stops=bus.bus.stops;NSMutableDictionary *signedNodes=[NSMutableDictionary dictionary];
            for(NSUInteger i=0;i<stops.count;i++){
                HBusStop *stop=stops[i];NSNumber *node=[_walkNetwork transitAnchorAtSign:stop.sign];
                if(node&&[self transitFutureStop:stop anchor:node model:bus.model])signedNodes[@(i)]=node;
            }
            for(NSUInteger i=0;i<stops.count;i++){
                NSNumber *origin=signedNodes[@(i)];if(!origin)continue;
                NSNumber *pad=[_walkNetwork reservePadAtStop:origin];
                if(pad&&![self transitFutureStop:stops[i] anchor:pad model:bus.model])pad=nil;
                NSMutableArray *reachable=[NSMutableArray array];
                for(NSUInteger n=1;n<stops.count;n++){
                    NSUInteger j=(i+n)%stops.count;NSNumber *dest=signedNodes[@(j)];
                    if(!dest||[dest isEqual:origin])continue;
                    float ride=[bus.bus rideSecondsFrom:i to:j cruise:bus.patrol.speed];if(!isfinite(ride)||ride<=0)continue;
                    HWalkTransitOffer *l=[HWalkTransitOffer new];l.commuteOnly=YES;l.vehicle=bus.identifier;l.serviceNumber=bus.bus.serviceNumber;
                    l.origin=origin;l.alternateOrigin=pad;l.destination=dest;l.alightingIndex=j;l.rideSeconds=ride;[reachable addObject:l];[all addObject:l];
                }
                if(reachable.count)byDeparture[[NSString stringWithFormat:@"%@/%lu",bus.identifier,(unsigned long)i]]=reachable.copy;
            }
        }
        _commuteLegs=byDeparture.copy;[_walkNetwork publishCommuterLegs:all];
    }
}
- (NSArray<NSDictionary *> *)transitBoardableLegs {
    NSDictionary *pairs=_transitLegs?:[self boardableTransitPairsFor:_fleet];
    NSMutableArray *arcs=[NSMutableArray array];
    for(HCar *bus in _fleet)if(bus.bus)for(NSUInteger i=0;i<bus.bus.stops.count;i++){
        HWalkTransitOffer *pair=pairs[[NSString stringWithFormat:@"%@/%lu",bus.identifier,(unsigned long)i]];if(!pair)continue;
        NSUInteger next=(i+1)%bus.bus.stops.count;HBusStop *a=bus.bus.stops[i],*b=bus.bus.stops[next];
        [arcs addObject:@{@"bus":bus.identifier,@"service":pair.serviceNumber?:@"",@"fromStop":@(i),@"nextStop":@(next),@"stopCount":@(bus.bus.stops.count),
            @"origin":pair.origin,@"destination":pair.destination,@"alternateOrigin":pair.alternateOrigin?:NSNull.null,@"chord":@(simd_distance(a.sign,b.sign))}];
    }return arcs;
}
// Timetables are derived exclusively from original live coaches. Population
// may stream before the post-physics observation; let a new neighborhood see
// the same dated offers without recording a fake door or an arrival sample.
- (NSArray<HWalkTransitOffer *> *)liveTransitOffers {
    if(!self.transitSchedulePilotEnabled)return @[];
    NSMutableArray<HWalkTransitOffer *> *offers=[NSMutableArray array];
    for(HCar *bus in (_scheduledCoaches ?: _fleet)){
        HBusRun *run=bus.bus;if(![self transitHasFreeVestibule:bus])continue;
        simd_float2 rear=bus.position-HForward(bus.yaw)*bus.model.rearOffset;
        for(NSUInteger i=0;i<run.stops.count;++i){
            NSString *key=[NSString stringWithFormat:@"%@/%lu",bus.identifier,(unsigned long)i];
            HWalkTransitOffer *pair=_transitLegs[key];NSArray *through=_commuteLegs[key];if(!pair&&!through.count)continue;
            float eta=[run predictedArrivalAtStop:i path:bus.patrol rear:rear time:_elapsed];if(!isfinite(eta)||eta>220.f)continue;
            if(pair)[offers addObject:[pair datedAt:_elapsed+eta]];
            for(HWalkTransitOffer *l in through){
                float at=_elapsed+eta;NSInteger dest=l.alightingIndex;HPatrol *patrol=bus.patrol;
                HWalkTransitOffer *date=[l datedAt:at];
                // Price later only if a real social walk is otherwise viable.
                date.rideForecast=^float{return [run forecastRideFrom:(NSInteger)i to:dest path:patrol boardingTime:at];};
                [offers addObject:date];
            }
        }
    }
    [offers sortUsingComparator:^NSComparisonResult(HWalkTransitOffer *a,HWalkTransitOffer *b){if(a.arrival<b.arrival)return NSOrderedAscending;if(a.arrival>b.arrival)return NSOrderedDescending;return [a.vehicle compare:b.vehicle];}];
    return offers;
}
- (BOOL)startScheduledPassengers {
    if(!_trafficStarted || !_walkNetwork || !self.ambientPopulationEnabled || _scheduledCoaches)return NO;
    NSMutableArray *coaches=[NSMutableArray array];
    for(HCar *c in _fleet)if(c.bus.stops.count>=2&&c.bus.serviceNumber.length&&c.flow&&c.patrol&&c.civilianDriver)[coaches addObject:c];
    if(!coaches.count)return NO;
    _scheduledCoaches=coaches.copy;
    _transitLegs=nil;_commuteLegs=nil; // a prior unscheduled pilot is not this restored roster
    self.transitPassengerPilotEnabled=YES;self.transitSchedulePilotEnabled=YES;self.transitBendConnectorsEnabled=YES;
    // The full authored roster now exists. Publish its immutable route graph before
    // assigning the next neighborhood. Keep initial actor/fleet placement and
    // restored addresses intact; no passenger or departure is created here.
    [self prepareTransitLegs];
    return YES;
}
- (void)refreshTransitOffers {
    if(!self.transitPassengerPilotEnabled || !_walkNetwork || _elapsed<_nextTransitOffer)return;
    _nextTransitOffer=_elapsed+.25f;[self prepareTransitLegs];
    [_walkNetwork updateTransitOffers:[self liveTransitOffers] time:_elapsed];
}
- (BOOL)transitHasFreeVestibule:(HCar *)bus {
    if(!bus||!bus.bus||!bus.civilianDriver||!bus.patrol||!bus.flow||bus.damage||
       bus.civilianPassenger||_transitPassenger.car==bus)return NO;
    if(_player.activity!=HActivityOnFoot&&[_player.vehicleIdentifier isEqual:bus.identifier])return NO;
    for(HPerson *person in _people)
        if(person.activity!=HActivityOnFoot&&[person.vehicleIdentifier isEqual:bus.identifier])return NO;
    return YES;
}
- (void)beginTransitPassenger {
    if(!self.transitPassengerPilotEnabled||_transitPilotFault||!_walkNetwork||_transitPassenger)return;
    // One resident at a time, actual bus dwell and matched original anchor.
    // A long wait never creates a passenger or moves the bus/actor.
    for(HCar *bus in (_scheduledCoaches ?: _fleet)) {
        HBusRun *run=bus.bus;if(!run||run.dwell<4.05f||run.opening<.96f||run.next<0||run.next>=(NSInteger)run.stops.count||![self transitHasFreeVestibule:bus])continue;
        // An existing active resident and real bus meeting physically suffice;
        // the player's range does not determine whether a ticket is valid.
        [self prepareTransitLegs];
        NSString *key=[NSString stringWithFormat:@"%@/%ld",bus.identifier,(long)run.next];
        HWalkTransitOffer *adjacent=_transitLegs[key];NSArray *through=_commuteLegs[key];if(!adjacent&&!through.count)continue;
        HBusStop *stop=run.stops[run.next];
        NSArray<NSValue *> *door=[self transitDoorPath:bus sign:stop.sign];
        for(HPerson *p in _people) {
            if([_missionActors containsObject:p.identifier]||![p.identifier hasPrefix:@"resident-"])continue;
            NSNumber *origin=[_walkNetwork waitingTransitPerson:p sign:stop.sign time:_elapsed];if(!origin)continue;
            HWalkTransitOffer *ticket=[_walkNetwork commuterLegFor:p from:through],*leg=ticket?:adjacent;
            if(!leg||(![origin isEqual:leg.origin]&&![origin isEqual:leg.alternateOrigin])||![_walkNetwork transitPerson:p acceptsLeg:leg])continue;
            NSUInteger nextIndex=ticket?(NSUInteger)ticket.alightingIndex:((NSUInteger)run.next+1)%run.stops.count;NSNumber *destination=leg.destination;
            ++_transitMatchedWaits;if(!door){++_transitRejectedGeometry;continue;}
            simd_float3 point=[self transitPersonPoint:p];
            // No dwell extension/forced stop. Admit only if the entire
            // preflight route plus turn margin fits genuine remaining dwell.
            // The original direct central connector stays the first choice.
            // Its time gate is an inexpensive lower bound on every detour.
            if(TransitPathTime(point,door,p.yaw)>run.dwell-.80f){++_transitRejectedTime;continue;}
            simd_float3 stance=TransitPosition(door.firstObject);NSArray *inside=[door subarrayWithRange:NSMakeRange(1,door.count-1)];
            NSArray *approach=[self transitOutsideFrom:point to:stance level:stance.y person:p bus:bus];
            if(!approach||![self transitPathClear:inside from:stance person:p bus:bus outside:NO]){++_transitRejectedGeometry;continue;}
            if(TransitPathTime(point,[approach arrayByAddingObjectsFromArray:inside],p.yaw)>run.dwell-.80f){++_transitRejectedTime;continue;}
            HTransitPassengerPilot *s=[HTransitPassengerPilot new];s.person=p;s.car=bus;s.route=bus.patrol.route;s.flow=bus.flow;
            s.origin=origin;s.destination=destination;s.boardingStop=run.next;s.alightingStop=(NSInteger)nextIndex;
            s.lastCarPosition=bus.position;s.lastCarYaw=bus.yaw;_transitPassenger=s;
            simd_float2 anchorPoint=[_walkNetwork transitAnchorPosition:origin];
            s.approach=approach;s.approachOrigin=TransitPoint(anchorPoint,[_city bed:anchorPoint]);
            p.transitPilot=YES;p.transitHeight=@(point.y);[self transitSetPath:approach phase:HTransitPilotApproach];return;
        }
    }
}
- (void)updateTransitPassenger:(float)dt {
    if(!_transitPassenger){[self beginTransitPassenger];return;}
    HTransitPassengerPilot *s=_transitPassenger;HCar *bus=s.car;HPerson *p=s.person;HBusRun *run=bus.bus;
    if(![_fleet containsObject:bus]||![_people containsObject:p]||!run||bus.patrol.route!=s.route||![bus.flow isEqual:s.flow]) {
        // Explicit fault, never manufacture a replacement or teleport to a
        // distant footway. A corrupted route cannot authorize a transfer.
        _transitPilotFault=YES;return;
    }
    BOOL moved=simd_distance(bus.position,s.lastCarPosition)>.055f||fabsf(HShortAngle(bus.yaw-s.lastCarYaw))>.035f;
    if(s.phase==HTransitPilotApproach) {
        NSArray *door=[self transitDoorPath:bus sign:run.stops[s.boardingStop].sign];
        NSArray *remaining=door;
        if(door&&s.approach.count>1){
            NSArray *tail=s.next<s.approach.count?[s.approach subarrayWithRange:NSMakeRange(s.next,s.approach.count-s.next)]:@[];
            remaining=[tail arrayByAddingObjectsFromArray:[door subarrayWithRange:NSMakeRange(1,door.count-1)]];
        }
        if(moved||!door||run.next!=s.boardingStop||TransitPathTime([self transitPersonPoint:p],remaining,p.yaw)>run.dwell-.70f) {
            // Retrace precisely the already traversed outside segments, not
            // a diagonal through the pole or a synthetic graph rejoin.
            NSMutableArray *back=[NSMutableArray array];
            for(NSInteger j=(NSInteger)MIN(s.next,s.approach.count)-1;j>=0;--j)[back addObject:s.approach[j]];
            [back addObject:s.approachOrigin];[self transitSetPath:back phase:HTransitPilotRetreat];return;
        }
        if([self transitStep:dt outside:YES]) {
            [self transitSetPath:[door subarrayWithRange:NSMakeRange(1,door.count-1)] phase:HTransitPilotBoard];
            s.lastCarPosition=bus.position;s.lastCarYaw=bus.yaw;
        }
    } else if(s.phase==HTransitPilotBoard) {
        if(moved||run.next!=s.boardingStop||run.opening<.89f||fabsf(bus.speed)>.05f) {_transitPilotFault=YES;return;}
        if([self transitStep:dt outside:NO]) {
            [p enter:HActivityRiding vehicle:bus.identifier at:p.position];s.phase=HTransitPilotRide;++_transitBoardedCount;
        }
    } else if(s.phase==HTransitPilotRide) {
        // Exact same resident and agenda, attached to original standing
        // vestibule. World logical pose follows actual native vehicle.
        p.position=[bus worldPoint:(simd_float2){0,bus.model.hinge.y+.5f}];p.yaw=bus.yaw;
        p.transitHeight=@([_city surface:bus.position from:bus.travelHeight]+.61f);p.speed=0;
        if(run.next!=s.alightingStop||run.dwell<3.4f||run.opening<.96f)return;
        // The ticket retains the actual contracted stop. When obstructed,
        // remain aboard the real coach and try this stop on a later circuit.
        NSNumber *anchor=[_walkNetwork transitAnchorAtSign:run.stops[run.next].sign];if(!anchor||![anchor isEqual:s.destination]||[anchor isEqual:s.origin])return;
        NSArray *door=[self transitDoorPath:bus sign:run.stops[run.next].sign];if(!door)return;
        NSArray *exit=[[[door subarrayWithRange:NSMakeRange(0,door.count-1)] reverseObjectEnumerator] allObjects];
        simd_float3 point=[self transitPersonPoint:p];simd_float2 goal=[_walkNetwork transitAnchorPosition:anchor];
        simd_float3 stance=TransitPosition(door.firstObject),target={goal.x,[_city bed:goal],goal.y};
        NSArray *leave=[self transitOutsideFrom:stance to:target level:stance.y person:p bus:bus];
        if(TransitPathTime(point,exit,p.yaw)>run.dwell-.80f||![self transitPathClear:exit from:point person:p bus:bus outside:NO])return;
        NSNumber *landing=anchor;
        if(!leave){
            // A signed stop can own a second, separately certified physical
            // pad. Keep the ticket's stop/route canonical. No alternate station,
            // through-walk waypoint, occupied pad or synthesized curb is legal.
            NSNumber *other=[_walkNetwork availableLandingForStop:anchor except:p];
            if(!other)return;
            simd_float2 alt=[_walkNetwork transitAnchorPosition:other];
            leave=[self transitOutsideFrom:stance to:(simd_float3){alt.x,[_city bed:alt],alt.y} level:stance.y person:p bus:bus];
            if(!leave)return;landing=other;
        }
        s.landingNode=landing;p.transitLanding=landing;
        s.leave=leave;
        s.destination=anchor;s.alightingStop=run.next;s.lastCarPosition=bus.position;s.lastCarYaw=bus.yaw;
        [p enter:HActivityOnFoot vehicle:nil at:p.position];[self transitSetPath:exit phase:HTransitPilotExit];
    } else if(s.phase==HTransitPilotExit) {
        if(moved||run.next!=s.alightingStop||run.opening<.89f||fabsf(bus.speed)>.05f){_transitPilotFault=YES;return;}
        if([self transitStep:dt outside:NO]) {
            [self transitSetPath:s.leave phase:HTransitPilotLeave];
        }
    } else if(s.phase==HTransitPilotLeave||s.phase==HTransitPilotRetreat) {
        if([self transitStep:dt outside:YES]) [self transitResumeAt:s.phase==HTransitPilotLeave?(s.landingNode?:s.destination):s.origin alighted:s.phase==HTransitPilotLeave];
    }
}

- (void)updatePeople:(float)dt {
    BOOL activeAgenda=NO;
    for (HPerson *p in _people) if (p.agenda) {activeAgenda=YES;break;}
    if (!_fleet.count || !activeAgenda) {
        for (HPerson *p in _people) if(!p.transitPilot)[p update:dt near:_player time:_elapsed];
        return;
    }
    NSUInteger count=_fleet.count;
    HCarObstacle cars[MAX(1,count)];
    int carLinks[MAX(1,count)], walkerLinks[1];
    HTrafficIndex index;
    HTrafficSnapshot snapshot={.cars=cars,.carCount=count,.gradeCity=_gradeTraffic?_city:nil};
    for (NSUInteger i=0;i<count;++i) {
        HCar *car=_fleet[i];
        float level=_gradeTraffic && car.travelHeight ? car.travelHeight.floatValue : NAN;
        cars[i]=(HCarObstacle){car.position,car.model.halfSize,car,level};
    }
    HIndexTraffic(&index,snapshot,carLinks,walkerLinks);
    // The block and its immutable snapshot are synchronous, never stored.
    const HTrafficIndex *local=&index;
    for (HPerson *p in _people) {
        if(p.transitPilot)continue;
        if (!p.agenda) { [p update:dt near:_player time:_elapsed];continue; }
        HWalkTrafficCheck traffic=^BOOL(simd_float2 from,simd_float2 next,BOOL crossing,simd_float2 *hazard) {
            BOOL risk=HWalkTrafficHazard(local,snapshot,from,next,NAN,crossing,hazard);
#if TARGET_OS_OSX
            if(HPRouteTraceAtSite(from,16.f)){
                HCar *body=nil;float closest=INFINITY;
                if(risk)for(NSUInteger i=0;i<snapshot.carCount;i++){
                    HCar *c=snapshot.cars[i].car;float d=simd_distance_squared(snapshot.cars[i].position,*hazard);
                    if(d<closest){closest=d;body=c;}
                }
                printf("ACTUAL_PED_PROPOSED t=%.3f id=%s from=(%.4f,%.4f) next=(%.4f,%.4f) crossing=%d hazard=%d center=(%.4f,%.4f) body=%s before=%.4f after=%.4f\n",
                  self->_elapsed,p.identifier.UTF8String?:"-",from.x,from.y,next.x,next.y,crossing,risk,risk?(*hazard).x:NAN,risk?(*hazard).y:NAN,body.identifier.UTF8String?:"-",
                  body?[body bodySignedDistanceTo:from]:NAN,body?[body bodySignedDistanceTo:next]:NAN);
            }
#endif
            return risk;
        };
        [p update:dt near:_player time:_elapsed traffic:traffic];
#if TARGET_OS_OSX
        if(HPRouteTraceAtSite(p.position,16.f)&&fabsf(p.speed)<.25f){
            HPatrol *path=p.patrol;NSInteger j=path.next;simd_float2 prev={NAN,NAN},target=prev;
            if(path&&j>0&&j<path.route.count){prev=HVec(path.route[j-1]);target=HVec(path.route[j]);}
            printf("ACTUAL_PED_STATE t=%.3f id=%s xy=(%.3f,%.3f) speed=%.4f next=%ld waiting=%d cross=%d walkGreen=%d transit=%d reaction=%ld previous=(%.4f,%.4f) target=(%.4f,%.4f) trips=%lu dwell=%.3f\n",
              _elapsed,p.identifier.UTF8String?:"-",p.position.x,p.position.y,p.speed,(long)j,path.waiting,path.crossing!=nil,path.crossing?[path.crossing allowsWalkingAt:_elapsed]:-1,p.transitPilot,(long)p.reaction,prev.x,prev.y,target.x,target.y,(unsigned long)p.agenda.completedTrips,p.agenda.dwellUntil);
        }
#endif
    }
}

- (void)finishTransition {
    HCarTransition *move = _carTransition;
    HCar *car = [self carNamed:move.identifier];
    if (!car) {
        _carTransition = nil;
        [_player enter:HActivityOnFoot vehicle:nil at:_player.position];
    } else if (move.progress.floatValue == 1) {
        _carTransition = nil;
        if (move.direction == HCarEntry) {
            [_persistent addObject:car.identifier]; _lastCar = car.identifier;
            [_player enter:HActivityDriving vehicle:car.identifier at:car.position];
            _player.yaw = car.yaw;
            [self advance:@"drive" actor:car.identifier seen:nil];
        } else [_player enter:HActivityOnFoot vehicle:nil at:[car worldPoint:move.stance]];
    }
}

- (void)followCar:(HCar *)car dt:(float)dt {
    float ground = [_city surface:car.position from:car.travelHeight ?: _travelHeight];
    car.travelHeight = _travelHeight = @(ground);
    _player.position = car.position; _player.yaw = car.yaw;
    HarborFollowCameraFollowCar(&_followCamera,(simd_float3){car.position.x,ground,car.position.y});
    for (HPerson *p in _people)
        if (p.activity == HActivityRiding && [p.vehicleIdentifier isEqual:car.identifier]) p.position = car.position;
    if (_manualHold == 0 && fabsf(car.speed) > 2)
        _cameraYaw = HShortAngle(_cameraYaw + HShortAngle(car.yaw-_cameraYaw)*fminf(1,dt*2.3f));
}

- (void)walk:(HarborInput)input dt:(float)dt {
    [_player advanceJump:input.jump && !_photoMode && !input.interact && !input.togglePhoto dt:dt];
    if (_photoMode || _player.jumpElapsed || input.interact || input.togglePhoto) _player.swingAge = nil;
    else if (input.shutter && !input.jump && !_player.swingAge) {
        _player.yaw = _cameraYaw; _player.swingAge = @0;
    }
    if (_player.swingAge) {
        float previous = _player.swingAge.floatValue, age = previous+dt;
        if (previous < HSwingContact && age >= HSwingContact)
            [_city strike:_player.position direction:HForward(_player.yaw) reach:.95f height:self.playerBase+1.32f time:_elapsed];
        _player.swingAge = age < HSwingDuration ? @(age) : nil;
    }
    simd_float2 f = HForward(_cameraYaw), r = {-f.y,f.x}, move = f*input.move.y + r*input.move.x;
    float magnitude = simd_length(move);
    simd_float2 start = _player.position;
    float speed = 0;
    if (!_player.swingAge && dt > 0) {
        float desired = 0;
        if (magnitude > .01f) {
            float bearing = HBearing(move);
            // Give the player a quicker turn than pedestrians, but keep the
            // facing continuous across reversals and the ±π wrap.
            _player.yaw = HShortAngle(_player.yaw + HClamp(HShortAngle(bearing-_player.yaw),-10*dt,10*dt));
            // Do not accelerate while still facing across or away from intent.
            desired = fminf(1,magnitude)*(_photoMode ? 2.5f : 6.5f) *
                fmaxf(0,simd_dot(HForward(_player.yaw),move/magnitude));
        }
        float previous = _walkSpeed;
        speed = desired > previous ? fminf(desired,previous+32*dt) : fmaxf(desired,previous-44*dt);
        // Releasing the controls smoothly stops the gait; a reversal must
        // never carry old forward momentum into a backward run.
        if (magnitude > .01f && simd_dot(HForward(_player.yaw),move) < 0) speed = 0;
    }
    _walkSpeed=speed;
    if (speed > 0) _player.position=[self slide:start delta:HForward(_player.yaw)*speed*dt];
    _player.speed = dt > 0 ? simd_distance(start,_player.position)/dt : 0;
}

- (HEffects)tick:(HarborInput)input dt:(float)dt aspect:(float)aspect {
    dt = HClamp(dt,0,1.0f/30);
    _elapsed += dt;
    if (simd_distance(_player.position,_populationOrigin) > 24) [self populate:NO];
    else if (_retry && _elapsed >= _retry) [self populateParking:NO];
    if (_toastTicks > 0 && (_toastTicks -= dt) <= 0) _toast = @"";
    NSInteger previous = _missions.missionIndex;
    BOOL expired = [_missions retryIfExpiredAt:_elapsed];
    if (expired && previous == _missions.missionIndex) [self notice:@"harbor.notice.time_up"];
    if (!expired && !_carTransition && input.shutter && self.occupiedCar) {
        if (_missions.canFinish) [_missions finishAt:_elapsed];
        else if ([_missions.step[@"kind"] isEqual:@"load"]) [self advance:@"load" actor:self.occupiedCar seen:nil];
    }
    if (previous != _missions.missionIndex) { [self missionPassed]; [self beginStep]; [self recordCompletedCheckpoint]; }
    // A second interaction cancels only the walking part. Lock input once
    // the actor has reached the door so the original authored animation,
    // latch state and seat/suspension handover complete atomically.
    if (_carTransition && _carTransition.direction == HCarEntry && !_carTransition.progress && input.interact) {
        HCar *approached = [self carNamed:_carTransition.identifier];
        if (!approached || simd_distance(_player.position,[approached worldPoint:_carTransition.stance])>.08f) {
            [self cancelCarApproach:NO];
            input.interact=false;
        }
    }
    if (!_carTransition && !_civilianExit && input.interact && !_player.jumpElapsed) [self interact];
    if(_civilianExit) {
        // Keep the doorway clear throughout the short authored take.
        input.move=0;input.interact=input.togglePhoto=input.shutter=input.jump=false;
        _walkSpeed=0;
    }
    if (!_carTransition && input.togglePhoto && !_player.jumpElapsed) {
        if (_player.activity == HActivityOnFoot) { _photoMode = !_photoMode; _cameraPitch = 0; }
        else if (self.carClue || _missions.step[@"requireCar"])
            [self recoverCar:[self carNamed:_missions.step[@"requireCar"] ?: self.targetID]];
        else [self notice:@"harbor.notice.step_out_for_camera"];
    }
    simd_float2 delta = input.look*(simd_float2){2.4f,1.6f}*dt + input.lookDelta;
    BOOL looking = fabsf(input.look.x) >= .08f || fabsf(input.look.y) >= .08f || input.lookDelta.x || input.lookDelta.y;
    _manualHold = looking ? 1.35f : fmaxf(0,_manualHold-dt);
    // Relative mouse input is accumulated before the fixed tick. Never
    // discard part of a fast flick merely because rendering stalled.
    if (isfinite(delta.x)) _cameraYaw = HShortAngle(_cameraYaw+delta.x);
    _cameraPitch = HClamp(_cameraPitch+delta.y,-.75f,_photoMode ? .75f : .32f);
    HCar *moving = [self carNamed:_carTransition.identifier];
    if (moving) {
        float ground = [_city surface:moving.position from:moving.travelHeight ?: _travelHeight];
        simd_float3 center = {moving.position.x,ground,moving.position.y};
        simd_float3 origin = {_player.position.x,self.playerBase,_player.position.y};
        BOOL approaching = _carTransition.direction == HCarEntry && !_carTransition.progress;
        if (approaching && (fabsf(moving.speed)>=1.2f || ![self carSharesPlayerLevel:moving] ||
                            ![_carTransition routeStillFitsCar:moving] || ![self entryDoorClear:_carTransition car:moving])) {
            [self cancelCarApproach:YES];
        } else {
            float yaw = _player.yaw;
            [_carTransition step:_player car:moving dt:dt];
            // Revalidate the actual route step, not just the selected endpoint.
            // Roll back before entering any obstruction that appeared after planning.
            if (approaching && !_carTransition.progress &&
                ![self entryClear:_player.position excluding:moving]) {
                _player.position=origin.xz;
                _player.yaw=yaw;
                [self cancelCarApproach:YES];
            }
        }
        if (_carTransition && _carTransition.direction == HCarEntry) {
            if (!_carTransition.progress) HarborFollowCameraWalk(&_followCamera,dt);
            else HarborFollowCameraEnter(&_followCamera,origin,center,_carTransition.onSeat,&_cameraYaw,_manualHold == 0,moving.yaw,dt);
        } else if (_carTransition) HarborFollowCameraFollowCar(&_followCamera,center);
        else HarborFollowCameraWalk(&_followCamera,dt);
    } else if (!self.occupiedCar) HarborFollowCameraWalk(&_followCamera,dt);
    [self advanceCivilianExit:dt];
    NSString *driver = _carTransition ? nil : self.occupiedCar;
    [self stepVehicles:input driver:driver dt:dt];
    HCar *car = [self carNamed:driver];
    if (_carTransition) { _walkSpeed=0; [self finishTransition]; }
    else if (car) { _walkSpeed=0; [self followCar:car dt:dt]; }
    else [self walk:input dt:dt];
    if (_player.activity == HActivityOnFoot) _travelHeight = @(self.playerBase);
    else if (!self.currentCar) _travelHeight = nil;
    [self refreshTransitOffers];
    if (self.ambientPopulationEnabled && _walkNetwork && _elapsed>=_nextPedestrians) {
        [_walkNetwork populate:_people near:_player.position initial:NO time:_elapsed];_nextPedestrians=_elapsed+3.0f;
    }
    if(_servicePilot){
        HResponsePoint live={0};BOOL seen=NO;
        if(_responseState.level&&_elapsed>=_nextCivicSight&&!_carTransition&&!_civilianExit){_nextCivicSight=_elapsed+.25f;
            HCar *c=self.currentCar;simd_float2 q=c?c.position:_player.position;float y=c.travelHeight?c.travelHeight.floatValue:self.playerBase;
            for(HCivicDuty *d in _serviceDuties){if(!d.eventID)continue;HCar *actor=d.actor;float cy=actor.travelHeight?actor.travelHeight.floatValue:[_city trafficGround:actor.position];
                if(simd_distance(q,actor.position)>20||fabsf(cy-y)>1.5f||simd_dot(HForward(actor.yaw),q-actor.position)<=0)continue;
                if([self serviceClearSight:actor.position level:cy to:q level:y excluding:c]){live=(HResponsePoint){q.x,q.y,y};seen=YES;break;}}
        }
        HCityResponseTick(&_responseState,dt,seen,live);[self updateServicePass];
    }
    [self updatePeople:dt];
    [self updateTransitPassenger:dt];
    if (_ward) [self updateExchange];
    if (!_carTransition) {
        NSDictionary *step = _missions.step;
        if ([step[@"kind"] isEqual:@"board"]) {
            car = self.currentCar;
            HPerson *rider = [self personNamed:step[@"target"]];
            float radius = step[@"radius"] ? [step[@"radius"] floatValue] : 5.5f;
            if (car && fabsf(car.speed) < 2 && rider && rider.activity == HActivityOnFoot &&
                simd_distance(car.position,rider.position) <= radius && [self personSharesPlayerLevel:rider]) {
                [rider enter:HActivityRiding vehicle:car.identifier at:car.position];
                [self advance:@"board" actor:rider.identifier seen:nil];
            }
        }
        if (!expired) [self advance:@"arrive" actor:self.occupiedCar seen:nil];
    }
    BOOL shot = input.shutter && _photoMode;
    if (shot) {
        NSSet *seen = [self photoTargets:aspect];
        if ([_missions.step[@"kind"] isEqual:@"exchange"]) {
            NSString *miss = [self photoMiss:seen];
            if (miss) [self notice:miss];
            else [self advance:@"exchange" actor:nil seen:seen];
        } else [self advance:@"photo" actor:nil seen:seen];
    }
    return (HEffects){ .photoTaken = shot, .flash = shot };
}
@end

