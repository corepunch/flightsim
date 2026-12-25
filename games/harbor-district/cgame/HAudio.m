#if HARBOR_AUDIO_REVIEW
#import "HCharacterVisual.h"
#endif
#import "Harbor.h"
#import "Audio.h"
#import <AVFoundation/AVFoundation.h>

// Private graph nodes are owned and mutated only by Harbor's audio queue.
// Fixed mono PCM voice pool: player motor, three nearby motors, road,
// two backgrounds and two overlapping foot contacts. No per-car node.
@interface HSoundVoice : NSObject
@property(nonatomic,strong) AVAudioPlayerNode *player;
@property(nonatomic,strong) AVAudioUnitVarispeed *pitch;
@property(nonatomic,strong) AVAudioMixerNode *mix;
@property(nonatomic,copy) NSString *identity,*asset;
@property(nonatomic) float gain,pan,rate;
@property(nonatomic) BOOL scheduled;
@end
@implementation HSoundVoice
@end

// Curated, compact CC0 field-recording edits. Source URL, license,
// original hash, trim and seam measurements are documented in audio/sources.json.
// Missing optional audio is silent; do not generate or substitute new sounds.
static const float HSampleRate=24000;
static AVAudioPCMBuffer *SoundRead(NSString *name) {
    NSURL *url=[[HDataDirectory() URLByAppendingPathComponent:@"audio" isDirectory:YES]
        URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"caf"]];
    NSError *error=nil;
    AVAudioFile *file=[[AVAudioFile alloc]initForReading:url error:&error];
    if(!file || file.length<=0 || file.length>HSampleRate*8 ||
        file.processingFormat.channelCount!=1 || file.processingFormat.sampleRate!=HSampleRate ||
        file.processingFormat.commonFormat!=AVAudioPCMFormatFloat32 || file.processingFormat.interleaved) {
        NSLog(@"Harbor audio: %@ is unavailable or invalid (%@)",name,error.localizedDescription ?: @"format");return nil;
    }
    AVAudioPCMBuffer *buffer=[[AVAudioPCMBuffer alloc]initWithPCMFormat:file.processingFormat
                                                        frameCapacity:(AVAudioFrameCount)file.length];
    if(!buffer || ![file readIntoBuffer:buffer error:&error] || buffer.frameLength!=file.length) {
        NSLog(@"Harbor audio: %@ could not decode (%@)",name,error.localizedDescription);return nil;
    }
    return buffer;
}
static AVAudioPCMBuffer *SoundRotate(AVAudioPCMBuffer *base, NSUInteger shift) {
    if(!base || !base.frameLength)return nil;
    NSUInteger n=base.frameLength,at=shift%n;
    AVAudioPCMBuffer *copy=[[AVAudioPCMBuffer alloc]initWithPCMFormat:base.format frameCapacity:base.frameLength];
    copy.frameLength=base.frameLength;
    if(!copy.floatChannelData || !base.floatChannelData)return nil;
    float *out=copy.floatChannelData[0],*in=base.floatChannelData[0];
    memcpy(out,in+at,(n-at)*sizeof(float));memcpy(out+(n-at),in,at*sizeof(float));return copy;
}
static HSoundVoice *SoundVoice(AVAudioEngine *engine,AVAudioFormat *format,BOOL motor) {
    HSoundVoice *v=[HSoundVoice new];v.player=[AVAudioPlayerNode new];v.mix=[AVAudioMixerNode new];
    v.mix.outputVolume=0;v.rate=1;
    [engine attachNode:v.player];[engine attachNode:v.mix];
    if(motor){
        // AVAudioPlayer.rate is pitch-preserving. Varispeed is the correct
        // small resampler for actual engine RPM and gear changes.
        v.pitch=[AVAudioUnitVarispeed new];v.pitch.rate=1;
        [engine attachNode:v.pitch];[engine connect:v.player to:v.pitch format:format];
        [engine connect:v.pitch to:v.mix format:format];
    }else [engine connect:v.player to:v.mix format:format];
    [engine connect:v.mix to:engine.mainMixerNode format:nil];return v;
}
static void SoundStop(HSoundVoice *v) {
    [v.player stop];v.mix.outputVolume=0;v.gain=v.pan=0;v.rate=1;
    v.scheduled=NO;v.identity=v.asset=nil;
}
static NSDictionary *SoundTarget(NSString *identity,NSString *asset,float gain,float rate,float pan) {
    return @{@"id":identity,@"asset":asset,@"gain":@(gain),@"rate":@(rate),@"pan":@(pan)};
}
static BOOL Diesel(HCar *car) { return car.bus!=nil || car.model.halfSize.y>3; }
static NSString *Motor(HCar *car) { return Diesel(car)?@"motor-diesel":@"motor-petrol"; }

@implementation HAudio {
    dispatch_queue_t _queue;
    AVAudioEngine *_engine;
    NSDictionary<NSString *,AVAudioPCMBuffer *> *_assets;
    NSArray<HSoundVoice *> *_motors,*_steps,*_voices;
    HSoundVoice *_road,*_town,*_water;
    AVAudioPlayer *_whistle;
    NSMutableArray *_observers;
    BOOL _active,_interrupted,_playPaused,_playEnabled,_startFailed;
    float _lastMixTime;
    BOOL _hasMixTime;
    NSUInteger _stepVoice,_stepVariant;

    // Simulation/main thread only. Bound identities stabilize the three
    // selected slots; queue switches actual voice after fade under 0.003.
    NSArray *_trafficIDs,*_trafficTargets;
    float _spatialAge,_coastAge,_coast,_shelter,_hiddenFoot,_trafficCount;
    simd_float2 _oldPlayer;
    BOOL _hasPosition,_wasJumping,_wantPause,_wantEnabled;
    // The tiny mailbox coalesces render frames and bounds pending footsteps.
    NSDictionary *_pending;
    NSUInteger _pendingFeet;
    float _pendingFootGain;
    BOOL _drainQueued;
}
- (instancetype)init {
    if(!(self=[super init]))return nil;
    _queue=dispatch_queue_create("HarborDistrict.audio",DISPATCH_QUEUE_SERIAL);
    _observers=[NSMutableArray array];_wantEnabled=_playEnabled=YES;
    _spatialAge=_coastAge=1;
#if TARGET_OS_IOS || TARGET_OS_TV
    _active=UIApplication.sharedApplication.applicationState==UIApplicationStateActive;
    NSString *off=UIApplicationWillResignActiveNotification,*on=UIApplicationDidBecomeActiveNotification;
#else
    _active=NSApp.isActive;
    NSString *off=NSApplicationDidResignActiveNotification,*on=NSApplicationDidBecomeActiveNotification;
#endif
    __weak typeof(self) weak=self;
    NSNotificationCenter *nc=NSNotificationCenter.defaultCenter;
    for(NSString *name in @[off,on]){
        [_observers addObject:[nc addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note){
            typeof(self) owner=weak;if(!owner)return;
            BOOL active=[note.name isEqual:on];
            dispatch_async(owner->_queue,^{owner->_active=active;owner->_startFailed=NO;
                if(!active)[owner suspend];});
        }]];
    }
#if TARGET_OS_IOS || TARGET_OS_TV
    [_observers addObject:AudioSessionObserveInterruptions(nil,^(BOOL interrupted){
        typeof(self) owner=weak;if(!owner)return;
        dispatch_async(owner->_queue,^{owner->_interrupted=interrupted;owner->_startFailed=NO;
            if(interrupted)[owner suspend];});
    })];
#endif
    [_observers addObject:[nc addObserverForName:AVAudioEngineConfigurationChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note){
        typeof(self) owner=weak;if(!owner)return;
        dispatch_async(owner->_queue,^{
            if(note.object!=owner->_engine)return;
            [owner suspend];owner->_engine=nil;owner->_voices=nil;owner->_startFailed=NO;
        });
    }]];
    return self;
}
- (void)dealloc {
    for(id observer in _observers)[NSNotificationCenter.defaultCenter removeObserver:observer];
    [_engine stop];
}
- (void)buildGraph {
    if(_engine)return;
    NSMutableDictionary *assets=[NSMutableDictionary dictionary];
    for(NSString *name in @[@"motor-petrol",@"motor-diesel",@"road",@"town",@"water",@"step-1",@"step-2",@"step-3",@"step-4"]){
        AVAudioPCMBuffer *buffer=SoundRead(name);if(buffer)assets[name]=buffer;
    }
    // Rotate each motor voice's PCM phase once, so identical NPC cars
    // on identical routes do not form a phase-locked chorus.
    for(NSString *name in @[@"motor-petrol",@"motor-diesel"])for(NSUInteger i=1;i<4;i++){
        AVAudioPCMBuffer *rotated=SoundRotate(assets[name],i*10007);
        if(rotated)assets[[NSString stringWithFormat:@"%@-%lu",name,(unsigned long)i]]=rotated;
    }
    _assets=assets.copy;
    _engine=[AVAudioEngine new];
    AVAudioFormat *format=[[AVAudioFormat alloc]initStandardFormatWithSampleRate:HSampleRate channels:1];
    NSMutableArray *motors=[NSMutableArray array],*voices=[NSMutableArray array];
    for(int i=0;i<4;i++){HSoundVoice *voice=SoundVoice(_engine,format,YES);[motors addObject:voice];[voices addObject:voice];}
    _motors=motors.copy;
    _road=SoundVoice(_engine,format,NO);_town=SoundVoice(_engine,format,NO);_water=SoundVoice(_engine,format,NO);
    [voices addObjectsFromArray:@[_road,_town,_water]];
    _steps=@[SoundVoice(_engine,format,NO),SoundVoice(_engine,format,NO)];[voices addObjectsFromArray:_steps];
    _voices=voices.copy;
    _engine.mainMixerNode.outputVolume=.90f;
    // Configure manual/real-time mode before preparing or starting the graph.
}
- (BOOL)canPlay {
    return _active&&!_interrupted&&!_playPaused&&_playEnabled;
}
- (BOOL)start {
    if(!_engine)[self buildGraph];
    if(_engine.isRunning)return YES;
    if(_startFailed)return NO;
#if TARGET_OS_IOS || TARGET_OS_TV
    NSError *sessionError=nil;
    if(!AudioSessionConfigureAmbient(&sessionError))NSLog(@"Harbor audio: %@",sessionError.localizedDescription);
    AudioSessionActivate();
#endif
    NSError *error=nil;
    [_engine prepare];
    if(![_engine startAndReturnError:&error]){
        NSLog(@"Harbor audio: graph unavailable (%@)",error.localizedDescription);_startFailed=YES;return NO;
    }
    return YES;
}
- (void)suspend {
    for(HSoundVoice *v in _voices)SoundStop(v);
    [_whistle stop];_whistle.currentTime=0;
    // Stop hardware/output and reset every node so a later resume cannot replay a buffered pitch/delay tail.
    [_engine stop];[_engine reset];_hasMixTime=NO;
    @synchronized(self){_pending=nil;_pendingFeet=0;_pendingFootGain=0;}
}
- (void)setPaused:(BOOL)paused {
    if(_wantPause==paused)return;
    _wantPause=paused;_hasPosition=NO;_hiddenFoot=0;_wasJumping=NO;_spatialAge=_coastAge=1;
    dispatch_async(_queue,^{self->_playPaused=paused;self->_startFailed=NO;
        if(paused)[self suspend];});
}
- (void)setEnabled:(BOOL)enabled {
    if(_wantEnabled==enabled)return;
    _wantEnabled=enabled;_hasPosition=NO;_hiddenFoot=0;_wasJumping=NO;_spatialAge=_coastAge=1;
    dispatch_async(_queue,^{self->_playEnabled=enabled;self->_startFailed=NO;
        if(!enabled)[self suspend];});
}
- (void)updateVoice:(HSoundVoice *)v target:(NSDictionary *)target slot:(NSUInteger)slot dt:(float)dt {
    NSString *key=target[@"id"],*asset=target[@"asset"];
    float requested=[target[@"gain"] floatValue];
    BOOL changed=key&&(![key isEqual:v.identity]||![asset isEqual:v.asset]);
    if(changed&&v.gain>.002f) {target=nil;requested=0;} // old source fades before moving
    else if(changed) {
        SoundStop(v);v.identity=key;v.asset=asset;v.rate=[target[@"rate"] floatValue];v.pan=[target[@"pan"] floatValue];
    }
    float rate=target?[target[@"rate"] floatValue]:v.rate;
    float pan=target?[target[@"pan"] floatValue]:v.pan;
    v.gain=HSoundApproach(v.gain,requested,dt,.11f);
    v.rate=HSoundApproach(v.rate,rate,dt,.11f);
    v.pan=HSoundApproach(v.pan,pan,dt,.14f);
    v.mix.outputVolume=v.gain;v.mix.pan=v.pan;
    if(v.pitch)v.pitch.rate=v.rate;
    if(requested>.001f&&!v.scheduled){
        NSString *name=slot?[NSString stringWithFormat:@"%@-%lu",v.asset,(unsigned long)slot]:v.asset;
        AVAudioPCMBuffer *buffer=_assets[name]?:_assets[v.asset];
        if(buffer){[v.player scheduleBuffer:buffer atTime:nil options:AVAudioPlayerNodeBufferLoops completionHandler:nil];
            [v.player play];v.scheduled=YES;}
    }
    if(!requested&&v.gain<.001f&&v.scheduled)SoundStop(v);
}
- (void)playWhistle {
    dispatch_async(_queue,^{
        if(![self canPlay]||![self start])return;
        if(!self->_whistle){
            NSURL *url=[HDataDirectory() URLByAppendingPathComponent:@"shift-whistle.wav"];
            self->_whistle=[[AVAudioPlayer alloc]initWithContentsOfURL:url error:nil];
            self->_whistle.volume=.40f;[self->_whistle prepareToPlay];
        }
        self->_whistle.currentTime=0;[self->_whistle play];
    });
}
- (void)playContacts:(NSUInteger)count gain:(float)gain {
    for(NSUInteger i=0;i<count;++i){
        HSoundVoice *v=_steps[_stepVoice++%_steps.count];
        NSString *name=[NSString stringWithFormat:@"step-%lu",(unsigned long)(_stepVariant++%4+1)];
        AVAudioPCMBuffer *buffer=_assets[name];if(!buffer)continue;
        [v.player stop];v.mix.outputVolume=gain;
        v.mix.pan=(_stepVariant&1)?.07f:-.07f;
        [v.player scheduleBuffer:buffer atTime:nil options:0 completionHandler:nil];[v.player play];
    }
}
- (void)apply:(NSDictionary *)frame contacts:(NSUInteger)contacts footGain:(float)gain {
    if(![self canPlay]||![self start])return;
    float clock=[frame[@"time"] floatValue];
    float dt=_hasMixTime?HClamp(clock-_lastMixTime,.015f,.25f):.08f;
    _lastMixTime=clock;_hasMixTime=YES;
    NSArray *sources=frame[@"motors"];
    for(NSUInteger i=0;i<_motors.count;++i){
        NSDictionary *target=[sources[i] isKindOfClass:NSDictionary.class]?sources[i]:nil;
        [self updateVoice:_motors[i] target:target slot:i dt:dt];
    }
    [self updateVoice:_road target:SoundTarget(@"road",@"road",[frame[@"road"] floatValue],1,0) slot:0 dt:dt];
    [self updateVoice:_town target:SoundTarget(@"town",@"town",[frame[@"town"] floatValue],1,0) slot:0 dt:dt];
    [self updateVoice:_water target:SoundTarget(@"water",@"water",[frame[@"water"] floatValue],1,0) slot:0 dt:dt];
    if(contacts)[self playContacts:contacts gain:gain];
}
- (void)submit:(NSDictionary *)frame feet:(NSUInteger)feet gain:(float)gain {
    BOOL schedule=NO;
    @synchronized(self){
        _pending=frame;
        // Don't bunch stale shoe contacts into a burst after a blocked frame.
        if(feet){_pendingFeet=1;_pendingFootGain=fmaxf(_pendingFootGain,gain);}
        if(!_drainQueued){_drainQueued=YES;schedule=YES;}
    }
    if(!schedule)return;
    dispatch_async(_queue,^{
        for(;;){
            NSDictionary *snapshot;NSUInteger contacts;float level;
            @synchronized(self){
                snapshot=self->_pending;self->_pending=nil;
                contacts=self->_pendingFeet;self->_pendingFeet=0;level=self->_pendingFootGain;self->_pendingFootGain=0;
                if(!snapshot){self->_drainQueued=NO;break;}
            }
            [self apply:snapshot contacts:contacts footGain:level];
        }
    });
}
- (void)sampleEnvironment:(HWorld *)world dt:(float)dt {
    _coastAge+=dt;
    if(_coastAge<.8f)return;_coastAge=0;_coast=0;
    simd_float2 p=world.player.position;
    // Actual sea proximity and enclosure, not fictional district-name
    // switches. Relief is a coarse query reused by the city itself.
    const float radii[]={20,45,80},weight[]={1,.60f,.23f};
    for(int r=0;r<3&&!_coast;++r)for(int i=0;i<8;++i){
        float a=(float)(i*M_PI/4);simd_float2 q=p+(simd_float2){cosf(a),sinf(a)}*radii[r];
        if([world.city contains:q margin:0]&&[world.city bed:q]<0){_coast=weight[r];break;}
    }
    float base=world.playerBase,rise=base-[world.city bed:p];
    _shelter=rise<-2.25f?1:0;
    if(!_shelter){
        float roof=[world.city cameraScale:(simd_float3){p.x,base+1.4f,p.y} boom:(simd_float3){0,6,0}];
        if(roof<.80f)_shelter=.65f;
    }
}
- (NSArray *)traffic:(HWorld *)world listener:(simd_float3)eye yaw:(float)yaw count:(float *)count {
    HCar *current=world.currentCar;NSMutableArray *candidates=[NSMutableArray array];*count=0;
    // Cheap planar cull across the actual fleet. Only the eight strongest
    // potential sources query deck height and city geometry, at 8.3 Hz.
    for(HCar *car in world.cars){
        if(car==current||!car.patrol)continue;
        float d2=simd_distance_squared(eye.xz,car.position);
        if(d2<60*60)++*count;
        if(d2>=48*48)continue;
        float rough=HSoundTrafficGain(sqrtf(d2),car.speed,1);
        if(rough<.0015f)continue;
        if([_trafficIDs containsObject:car.identifier])rough*=1.17f;
        [candidates addObject:@{@"car":car,@"rough":@(rough)}];
    }
    [candidates sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){
        NSComparisonResult order=[b[@"rough"] compare:a[@"rough"]];
        return order==NSOrderedSame?[[(HCar *)a[@"car"] identifier] compare:[(HCar *)b[@"car"] identifier]]:order;
    }];
    NSMutableArray *actual=[NSMutableArray array];simd_float2 right={cosf(yaw),sinf(yaw)};
    for(NSUInteger i=0;i<MIN(8,candidates.count);++i){
        HCar *car=candidates[i][@"car"];float base=[world.city surface:car.position from:car.travelHeight];
        simd_float3 emitter={car.position.x,base+.75f,car.position.y};
        simd_float3 ray=emitter-eye;float distance=simd_length(ray);
        float visible=distance<.5f||[world.city cameraScale:eye boom:ray]>.91f?1:0;
        float gain=HSoundTrafficGain(distance,car.speed,visible);
        if(gain<.0015f)continue;
        float pan=HSoundPan(simd_dot(car.position-eye.xz,right),distance);
        float rate=HSoundMotorRate(car.speed,.30f,Diesel(car));
        float score=gain*([_trafficIDs containsObject:car.identifier]?1.17f:1);
        [actual addObject:@{@"target":SoundTarget(car.identifier,Motor(car),gain,rate,pan),@"score":@(score)}];
    }
    [actual sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){
        NSComparisonResult order=[b[@"score"] compare:a[@"score"]];
        return order==NSOrderedSame?[a[@"target"][@"id"] compare:b[@"target"][@"id"]]:order;
    }];
    NSMutableArray *selected=[NSMutableArray array];
    for(NSUInteger i=0;i<MIN(3,actual.count);++i)[selected addObject:actual[i][@"target"]];
    NSMutableArray *slots=[NSMutableArray arrayWithArray:@[NSNull.null,NSNull.null,NSNull.null]];
    for(NSUInteger i=0;i<MIN(3,_trafficIDs.count);++i)for(NSDictionary *target in selected)
        if([target[@"id"] isEqual:_trafficIDs[i]]){slots[i]=target;break;}
    for(NSDictionary *target in selected){
        if([slots containsObject:target])continue;
        NSUInteger gap=[slots indexOfObjectIdenticalTo:NSNull.null];if(gap!=NSNotFound)slots[gap]=target;
    }
    NSMutableArray *ids=[NSMutableArray array];
    for(id target in slots)[ids addObject:[target isKindOfClass:NSDictionary.class]?target[@"id"]:NSNull.null];
    _trafficIDs=ids.copy;return slots.copy;
}
- (void)updateWorld:(HWorld *)world listener:(simd_float3)eye yaw:(float)yaw night:(float)night
             throttle:(float)throttle footContacts:(int)footContacts dt:(float)dt {
    if(_wantPause||!_wantEnabled||!(dt>0))return;
    HPerson *player=world.player;BOOL jumping=player.jumpElapsed!=nil;
    BOOL onFoot=player.activity==HActivityOnFoot&&!world.carTransition;
    BOOL grounded=onFoot&&!jumping&&!player.swingAge;
    BOOL landing=grounded&&_wasJumping;
    float displacement=_hasPosition?simd_distance(player.position,_oldPlayer):0;
    int feet=grounded&&player.speed>.22f?MIN(2,MAX(0,footContacts)):0;
    if(world.photoMode)feet=HSoundHiddenFoot(&_hiddenFoot,displacement,player.speed,dt,grounded&&_hasPosition);
    else _hiddenFoot=0;
    if(landing)feet=1;
    _hasPosition=YES;_oldPlayer=player.position;_wasJumping=jumping;
    _spatialAge+=dt;[self sampleEnvironment:world dt:dt];
    // Main motor/gain envelopes follow every rendered simulation frame.
    // The expensive spatial selection is only refreshed 8.3 times/sec.
    if(_spatialAge>=.12f||!_trafficTargets){
        _spatialAge=0;_trafficTargets=[self traffic:world listener:eye yaw:yaw count:&_trafficCount];
    }
    HCar *car=world.currentCar;
    id own=car?SoundTarget(car.identifier,Motor(car),HSoundPlayerGain(car.speed,throttle),
                           HSoundMotorRate(car.speed,throttle,Diesel(car)),0):NSNull.null;
    NSArray *motors=[@[own] arrayByAddingObjectsFromArray:_trafficTargets];
    NSDictionary *frame=@{@"time":@(world.elapsed),@"motors":motors,
        @"road":@(car?HSoundRoadGain(car.speed):0),@"town":@(HSoundTownGain(_trafficCount,night,_shelter)),@"water":@(HSoundWaterGain(_coast,_shelter))};
    [self submit:frame feet:feet gain:HSoundStepGain(player.speed,landing)];
}

#if HARBOR_AUDIO_REVIEW
// Review-only: render the real bounded AVAudio graph and existing CC0
// assets without a physical output device. This is not a hardware-listen
// or performance claim. The world and skeletal phase advance normally.
- (BOOL)renderOfflineReview:(NSURL *)output {
    [self buildGraph];
    if(_motors.count!=4||_steps.count!=2||_voices.count!=9||_assets.count!=15)return NO;
    NSError *error=nil;
    AVAudioFormat *format=[[AVAudioFormat alloc]initStandardFormatWithSampleRate:HSampleRate channels:2];
    if(![_engine enableManualRenderingMode:AVAudioEngineManualRenderingModeOffline format:format maximumFrameCount:512 error:&error]){
        NSLog(@"Harbor offline audio: %@",error);return NO;
    }
    _active=YES;_interrupted=NO;_playPaused=NO;_playEnabled=YES;
    if(![self start])return NO;
    AVAudioFile *file=[[AVAudioFile alloc]initForWriting:output settings:format.settings error:&error];
    AVAudioPCMBuffer *buffer=[[AVAudioPCMBuffer alloc]initWithPCMFormat:format frameCapacity:512];
    if(!file||!buffer){NSLog(@"Harbor audio review output: %@",error);return NO;}
    HWorld *world=[[HWorld alloc]initWithDirectory:nil content:nil error:&error];
    if(!world){NSLog(@"Harbor audio review world: %@",error);return NO;}
    HCharacterVisualLibrary *characters=[[HCharacterVisualLibrary alloc]initWithError:&error];
    if(!characters)return NO;
    id<HCharacterVisual> rig=[characters characterWithIdentity:world.player.identifier appearance:world.player.appearance clothVariant:world.player.clothVariant];
    if(!rig)return NO;
    [rig setVisible:YES];
    double energy[4]={0};NSUInteger samples[4]={0};float peak=0;int contacts=0;
    simd_float2 walkStart=world.player.position,driveStart={0,0};
    float driveDistance=0,walkDistance=0; HCar *car=nil;
    BOOL (^render)(int)=^BOOL(int phase){
        // This block only renders and writes existing graph output; the
        // actual world updates and async voice selection happen before it.
        (void)phase;
        NSError *e=nil;
        AVAudioEngineManualRenderingStatus status=[self->_engine renderOffline:400 toBuffer:buffer error:&e];
        if(status!=AVAudioEngineManualRenderingStatusSuccess||buffer.frameLength!=400){
            NSLog(@"Harbor audio offline render: %ld %@",(long)status,e);return NO;
        }
        return YES;
    };
    for(int tick=0;tick<510;tick++)@autoreleasepool{
        int phase=tick<180?0:tick<360?1:tick<450?2:3;
        if(tick==180){
            walkDistance=simd_distance(walkStart,world.player.position);
            // Set up the driving review in a real, currently stopped,
            // pre-existing city automobile; no synthetic car or speed.
            float near=INFINITY;
            for(HCar *v in world.cars){
                if(v.patrol||v.bus||fabsf(v.speed)>.01f||v.civilianDriver)continue;
                float d=simd_distance_squared(v.position,world.player.position);
                if(d<near){near=d;car=v;}
            }
            if(!car)return NO;
            driveStart=car.position;
            [world.player enter:HActivityDriving vehicle:car.identifier at:car.position];
        }
        if(tick==360){
            driveDistance=simd_distance(driveStart,world.player.position);
            [self setPaused:YES];dispatch_sync(_queue,^{});
            for(HSoundVoice *voice in _voices)if(voice.scheduled||voice.player.isPlaying||voice.mix.outputVolume!=0)return NO;
            if(_engine.isRunning)return NO;
            // Re-start the manual-rendering engine with no scheduled sources
            // to verify that silencing the pool left no audible buffers.
            [_engine prepare];if(![_engine startAndReturnError:&error])return NO;
        }
        if(tick==450){
            [_engine stop];
            [self setPaused:NO];dispatch_sync(_queue,^{});
        }
        if(phase<2||phase==3){
            HarborInput input=phase==0?(HarborInput){.move={1,0}}:(HarborInput){.gas=1};
            [world tick:input dt:1.f/60 aspect:16.f/9];
            int feet=0;
            if(phase==0){if(![rig playAction:HCharacterActionForActor(world.player) identity:world.player.identifier player:YES deltaTime:1.f/60])return NO;feet=rig.footContacts;contacts+=feet;}
            simd_float2 p=world.player.position;
            [self updateWorld:world listener:(simd_float3){p.x,world.playerBase+1.6f,p.y} yaw:world.cameraYaw night:0
                       throttle:input.gas footContacts:feet dt:1.f/60];
            dispatch_sync(_queue,^{});
            NSMutableSet *identities=[NSMutableSet set];
            for(HSoundVoice *voice in _motors)if(voice.identity&&voice.scheduled){
                if([identities containsObject:voice.identity])return NO;
                [identities addObject:voice.identity];
            }
        }
        if(!render(phase))return NO;
        for(int ch=0;ch<2;ch++)for(AVAudioFrameCount i=0;i<buffer.frameLength;i++){
            float v=buffer.floatChannelData[ch][i];
            if(!isfinite(v))return NO;
            energy[phase]+=v*v;samples[phase]++;peak=fmaxf(peak,fabsf(v));
        }
        if(![file writeFromBuffer:buffer error:&error]){NSLog(@"Harbor audio write: %@",error);return NO;}
    }
    [_engine stop];
    double walk=sqrt(energy[0]/samples[0]),drive=sqrt(energy[1]/samples[1]),paused=sqrt(energy[2]/samples[2]),resumed=sqrt(energy[3]/samples[3]);
    printf("Actual world audio offline: walk %.2fm, %d rendered foot contacts, drive %.2fm, RMS walk %.6f drive %.6f silent %.9f resumed %.6f peak %.4f, nine voices, 15 decoded buffers.\n",
           walkDistance,contacts,driveDistance,walk,drive,paused,resumed,peak);
    return walkDistance>.5&&contacts>0&&driveDistance>.5&&walk>.0001&&drive>.0001&&paused<.00001&&resumed>.0001&&peak<.95f;
}
#endif
@end

