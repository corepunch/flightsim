#import "SkeletalCharacterMotion.h"
#import <math.h>

typedef struct {
    simd_quatd rotation;
    simd_double3 translation;
} LocalTransform;

typedef struct {
    uint32_t bone;
    float weight, x, y, z, nx, ny, nz;
} Influence;
_Static_assert(sizeof(Influence) == 32, "exact local-offset encoding");
static uint32_t OffsetAt(const uint8_t *bytes, NSUInteger index) {
    uint32_t value;
    memcpy(&value,bytes+index*sizeof(value),sizeof(value));
    return value;
}
static Influence InfluenceAt(const uint8_t *bytes, NSUInteger index) {
    Influence value;
    memcpy(&value,bytes+index*sizeof(value),sizeof(value));
    return value;
}

static BOOL Number(id value) {
    return [value isKindOfClass:NSNumber.class] &&
           CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID() &&
           isfinite([value doubleValue]);
}
static BOOL Flag(id value) {
    return [value isKindOfClass:NSNumber.class] &&
           CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID();
}
static BOOL Data(id value) { return [value isKindOfClass:NSData.class]; }
static BOOL Text(id value) { return [value isKindOfClass:NSString.class] && [value length] > 0; }
static BOOL Finite3(simd_double3 v) {
    return isfinite(v.x) && isfinite(v.y) && isfinite(v.z);
}
static simd_double4x4 MatrixAtBytes(const uint8_t *bytes, NSUInteger index) {
    simd_double4x4 result;
    memcpy(&result, bytes + index * sizeof(result), sizeof(result));
    return result;
}
static simd_double4x4 MatrixAt(NSData *data, NSUInteger index) {
    return MatrixAtBytes(data.bytes, index);
}
static BOOL Affine(simd_double4x4 m) {
    for (NSUInteger i = 0; i < 4; ++i) {
        if (!Finite3(m.columns[i].xyz) || !isfinite(m.columns[i].w)) return NO;
        if (fabs(m.columns[i].w - (i == 3 ? 1.0 : 0.0)) > 1e-8) return NO;
    }
    return YES;
}
static BOOL Similarity(simd_double4x4 m, BOOL rigid) {
    if (!Affine(m)) return NO;
    simd_double3 x = m.columns[0].xyz, y = m.columns[1].xyz, z = m.columns[2].xyz;
    double s = simd_length(x);
    if (!isfinite(s) || s < 1e-9 || (rigid && fabs(s - 1) > 1e-5)) return NO;
    x /= s; y /= s; z /= s;
    return fabs(simd_length(y) - 1) < 1e-5 && fabs(simd_length(z) - 1) < 1e-5 &&
           fabs(simd_dot(x, y)) < 1e-5 && fabs(simd_dot(x, z)) < 1e-5 &&
           fabs(simd_dot(y, z)) < 1e-5 && simd_dot(simd_cross(x, y), z) > 1 - 1e-5;
}

@interface SkeletalOffsetRig ()
- (NSData *)localTransforms:(NSData *)world;
- (NSData *)interpolateLocals:(NSData *)a toward:(NSData *)b fraction:(double)fraction;
@end

@implementation SkeletalOffsetRig {
    // The immutable validated hierarchy is shared by every clip and actor.
    // Avoid re-boxing parent indices on every joint of every sampled pose.
    int32_t _parentIndices[512];
    NSUInteger _boneCount;
}
- (instancetype)initWithNames:(NSArray<NSString *> *)names parents:(NSArray<NSNumber *> *)parents
                    bindWorld:(NSData *)bindWorld {
    if (![names isKindOfClass:NSArray.class] || ![parents isKindOfClass:NSArray.class] ||
        !names.count || names.count > 512 || parents.count != names.count ||
        !Data(bindWorld) || bindWorld.length != names.count * sizeof(simd_double4x4)) return nil;
    NSMutableSet *unique = [NSMutableSet set];
    for (NSUInteger i = 0; i < names.count; ++i) {
        if (!Text(names[i]) || [unique containsObject:names[i]] || !Number(parents[i])) return nil;
        double parent = parents[i].doubleValue;
        if (parent != floor(parent) || parent < -1 || parent >= (double)i) return nil;
        [unique addObject:names[i]];
        if (!Similarity(MatrixAt(bindWorld, i), YES)) return nil;
    }
    if ((self = [super init])) {
        _names = names.copy;
        _parents = parents.copy;
        _bindWorld = bindWorld.copy;
        _boneCount = names.count;
        for (NSUInteger i = 0; i < _boneCount; ++i)
            _parentIndices[i] = (int32_t)parents[i].integerValue;
    }
    return self;
}
- (BOOL)validWorldPose:(NSData *)pose {
    if (!Data(pose) || pose.length != _boneCount * sizeof(simd_double4x4)) return NO;
    const uint8_t *bytes = pose.bytes;
    for (NSUInteger i = 0; i < _boneCount; ++i) {
        if (!Similarity(MatrixAtBytes(bytes, i), YES)) return NO;
    }
    return YES;
}
- (NSData *)localTransforms:(NSData *)world {
    NSUInteger count = _boneCount;
    NSMutableData *data = [NSMutableData dataWithLength:count * sizeof(LocalTransform)];
    const uint8_t *source = world.bytes;
    uint8_t *destination = data.mutableBytes;
    for (NSUInteger i = 0; i < count; ++i) {
        simd_double4x4 m = MatrixAtBytes(source, i);
        int32_t parent = _parentIndices[i];
        if (parent >= 0) m = simd_mul(simd_inverse(MatrixAtBytes(source, (NSUInteger)parent)), m);
        LocalTransform local = {simd_normalize(simd_quaternion(m)), m.columns[3].xyz};
        memcpy(destination+i*sizeof(local),&local,sizeof(local));
    }
    return data;
}
- (NSData *)interpolateLocals:(NSData *)a toward:(NSData *)b fraction:(double)t {
    NSUInteger count = _boneCount;
    NSMutableData *data = [NSMutableData dataWithLength:count * sizeof(simd_double4x4)];
    const uint8_t *firstLocals = a.bytes, *secondLocals = b.bytes;
    uint8_t *destination = data.mutableBytes;
    for (NSUInteger i = 0; i < count; ++i) {
        LocalTransform first,second;
        memcpy(&first,firstLocals+i*sizeof(first),sizeof(first));
        memcpy(&second,secondLocals+i*sizeof(second),sizeof(second));
        simd_quatd q = simd_slerp(first.rotation, second.rotation, t);
        simd_double3 p = (1 - t) * first.translation + t * second.translation;
        simd_double4x4 local = simd_matrix4x4(q);
        local.columns[3] = (simd_double4){p.x, p.y, p.z, 1};
        int32_t parent = _parentIndices[i];
        simd_double4x4 world = parent < 0 ? local : simd_mul(MatrixAtBytes(destination,(NSUInteger)parent),local);
        memcpy(destination+i*sizeof(world),&world,sizeof(world));
    }
    return data;
}
- (NSData *)interpolate:(NSData *)a toward:(NSData *)b fraction:(double)t {
    if (![self validWorldPose:a] || ![self validWorldPose:b] || !isfinite(t) || t < 0 || t > 1) return nil;
    if (t == 0) return a;
    if (t == 1) return b;
    return [self interpolateLocals:[self localTransforms:a] toward:[self localTransforms:b] fraction:t];
}
@end

// Authored endpoint poses are not reconstructed from interpolation keys.
// A preparation can intern exactly identical source bytes for one rig; all
// resulting clips own their immutable samples independently of registration.
@interface SkeletalOffsetPreparedFrame : NSObject
@property(nonatomic,readonly) NSData *world,*local;
- (instancetype)initWithWorld:(NSData *)world local:(NSData *)local;
@end
@implementation SkeletalOffsetPreparedFrame
- (instancetype)initWithWorld:(NSData *)world local:(NSData *)local {
    if ((self=[super init])) {_world=world;_local=local;}
    return self;
}
@end
@interface SkeletalOffsetFramePayload : NSObject
@property(nonatomic,readonly) NSArray<NSData *> *world,*local;
- (instancetype)initWithWorld:(NSArray<NSData *> *)world local:(NSArray<NSData *> *)local;
@end
@implementation SkeletalOffsetFramePayload
- (instancetype)initWithWorld:(NSArray<NSData *> *)world local:(NSArray<NSData *> *)local {
    if ((self=[super init])) {_world=world.copy;_local=local.copy;}
    return self;
}
@end
@interface SkeletalOffsetClip ()
- (instancetype)initWithSemantic:(NSString *)semantic rig:(SkeletalOffsetRig *)rig
                          record:(NSDictionary *)record preparation:(SkeletalOffsetClipPreparation *)preparation;
@end
@interface SkeletalOffsetClipPreparation ()
- (SkeletalOffsetFramePayload *)payloadForFrames:(NSArray<NSData *> *)source;
@end
@implementation SkeletalOffsetClipPreparation {
    SkeletalOffsetRig *_rig;
    NSMutableDictionary<NSData *,SkeletalOffsetPreparedFrame *> *_frames;
    NSMutableDictionary<NSArray<NSData *> *,SkeletalOffsetFramePayload *> *_streams;
}
- (instancetype)initWithRig:(SkeletalOffsetRig *)rig {
    if (!rig) return nil;
    if ((self=[super init])) {_rig=rig;_frames=[NSMutableDictionary dictionary];_streams=[NSMutableDictionary dictionary];}
    return self;
}
- (SkeletalOffsetClip *)clipWithSemantic:(NSString *)semantic record:(NSDictionary *)record {
    return [[SkeletalOffsetClip alloc]initWithSemantic:semantic rig:_rig record:record preparation:self];
}
- (SkeletalOffsetFramePayload *)payloadForFrames:(NSArray<NSData *> *)source {
    // NSData equality is exact. Never register arbitrary values or accept a
    // frame from a different hierarchy merely because its dimensions match.
    for (id frame in source) if (!Data(frame)) return nil;
    SkeletalOffsetFramePayload *existing=_streams[source];
    if (existing) return existing;
    NSMutableArray *world=[NSMutableArray arrayWithCapacity:source.count];
    NSMutableArray *local=[NSMutableArray arrayWithCapacity:source.count];
    for (NSData *sample in source) {
        SkeletalOffsetPreparedFrame *frame=_frames[sample];
        if (!frame) {
            NSData *immutable=sample.copy;
            if (![_rig validWorldPose:immutable]) return nil;
            frame=[[SkeletalOffsetPreparedFrame alloc]initWithWorld:immutable local:[_rig localTransforms:immutable]];
            _frames[immutable]=frame;
        }
        [world addObject:frame.world];[local addObject:frame.local];
    }
    SkeletalOffsetFramePayload *payload=[[SkeletalOffsetFramePayload alloc]initWithWorld:world local:local];
    _streams[payload.world]=payload;
    return payload;
}
@end
static SkeletalOffsetFramePayload *PrepareOffsetFrames(SkeletalOffsetRig *rig, NSArray<NSData *> *source) {
    NSMutableArray *world=[NSMutableArray arrayWithCapacity:source.count],*local=[NSMutableArray arrayWithCapacity:source.count];
    for (id frame in source) {
        if (![rig validWorldPose:frame]) return nil;
        NSData *immutable=[frame copy];[world addObject:immutable];[local addObject:[rig localTransforms:immutable]];
    }
    return [[SkeletalOffsetFramePayload alloc]initWithWorld:world local:local];
}
static double UnitPhase(double x) { return x - floor(x); }
@implementation SkeletalOffsetClip {
    NSArray<NSData *> *_frames, *_localFrames;
}
- (instancetype)initWithSemantic:(NSString *)semantic rig:(SkeletalOffsetRig *)rig record:(NSDictionary *)record {
    return [self initWithSemantic:semantic rig:rig record:record preparation:nil];
}
- (instancetype)initWithSemantic:(NSString *)semantic rig:(SkeletalOffsetRig *)rig record:(NSDictionary *)record
                     preparation:(SkeletalOffsetClipPreparation *)preparation {
    if (!Text(semantic) || !rig || ![record isKindOfClass:NSDictionary.class] ||
        !Number(record[@"fps"]) || !Number(record[@"duration"]) || !Flag(record[@"loop"])) return nil;
    NSArray *frames = record[@"frames"];
    if (![frames isKindOfClass:NSArray.class] || !frames.count || frames.count > 4096) return nil;
    double fps = [record[@"fps"] doubleValue], duration = [record[@"duration"] doubleValue];
    BOOL loop = [record[@"loop"] boolValue];
    if (fps < 1 || fps > 240 || duration <= 0 || duration > 180) return nil;
    // A looping sampled clip owns N intervals of duration 1/fps; a finite
    // action spans the first and last of N keys. Allow a one-sample hold.
    double intervals = loop ? frames.count : MAX(1, frames.count - 1);
    if (fabs(duration - intervals / fps) > (0.50001 / fps)) return nil;
    if (loop && frames.count < 2) return nil;
    double blendIn = 0, blendOut = 0;
    if (record[@"groundBlendInEnd"] || record[@"groundBlendOutSeconds"]) {
        if (loop || !Number(record[@"groundBlendInEnd"]) || !Number(record[@"groundBlendOutSeconds"])) return nil;
        blendIn = [record[@"groundBlendInEnd"] doubleValue];
        blendOut = [record[@"groundBlendOutSeconds"] doubleValue];
        if (blendIn < 0 || blendIn >= 1 || blendOut < 0 || blendOut > 1 || (!blendIn && !blendOut)) return nil;
    }
    double distance = 0, stance = 0;
    NSUInteger strides = 1;
    NSArray *contacts = record[@"contactPhases"] ?: @[];
    if (![contacts isKindOfClass:NSArray.class]) return nil;
    if (record[@"distanceMetresPerCycle"] || record[@"stancePhase"] || contacts.count) {
        if (!loop || !Number(record[@"distanceMetresPerCycle"]) || !Number(record[@"stancePhase"])) return nil;
        distance = [record[@"distanceMetresPerCycle"] doubleValue];
        if (record[@"stridesPerClip"]) {
            if (!Number(record[@"stridesPerClip"])) return nil;
            double raw = [record[@"stridesPerClip"] doubleValue];
            if (raw != floor(raw) || raw < 1 || raw > 16) return nil;
            strides = (NSUInteger)raw;
        }
        stance = [record[@"stancePhase"] doubleValue];
        if (distance <= 0 || distance > 20 || stance < 0 || stance >= 1 || !contacts.count) return nil;
        double previous = -1;
        for (id phase in contacts) {
            if (!Number(phase) || [phase doubleValue] < 0 || [phase doubleValue] <= previous || [phase doubleValue] >= 1) return nil;
            previous = [phase doubleValue];
        }
    }
    // Validate every clip's timing, flags and contacts even when an exact
    // pose stream was prepared under another semantic or action set.
    SkeletalOffsetFramePayload *payload=preparation?[preparation payloadForFrames:frames]:PrepareOffsetFrames(rig,frames);
    if (!payload) return nil;
    if ((self = [super init])) {
        _semantic = semantic.copy;
        _rig = rig;
        _duration = duration;
        _framesPerSecond = fps;
        _frameCount = frames.count;
        _looping = loop;
        _groundBlendInEnd = blendIn;
        _groundBlendOutSeconds = blendOut;
        _distanceMetresPerCycle = distance;
        _stancePhase = stance;
        _stridesPerClip = strides;
        _contactPhases = contacts.copy;
        _frames = payload.world;
        _localFrames = payload.local;
    }
    return self;
}
- (NSData *)samplePhase:(double)phase {
    if (!isfinite(phase)) return nil;
    double key = _looping ? UnitPhase(phase) * _frameCount :
                           fmin(1, fmax(0, phase)) * (_frameCount - 1);
    NSUInteger index = (NSUInteger)floor(key);
    if (index >= _frameCount) index = _frameCount - 1;
    double fraction = key - index;
    if (fraction < 1e-12 || (!_looping && index == _frameCount - 1)) return _frames[index];
    NSUInteger next = (index + 1) % _frameCount;
    if (1 - fraction < 1e-12) return _frames[next];
    return [_rig interpolateLocals:_localFrames[index] toward:_localFrames[next] fraction:fraction];
}
@end

static double IdentityPhase(NSString *identity) {
    // Stable across processes and visibility changes, unlike NSObject.hash.
    const uint8_t *bytes = (const uint8_t *)identity.UTF8String;
    uint64_t value = UINT64_C(14695981039346656037);
    for (; bytes && *bytes; ++bytes) { value ^= *bytes; value *= UINT64_C(1099511628211); }
    return (double)(value >> 11) / 9007199254740992.0;
}
static BOOL Ordinary(SkeletalMotionClock clock) {
    return clock == SkeletalMotionClockTime || clock == SkeletalMotionClockDistance;
}
static NSInteger CrossedContacts(NSArray<NSNumber *> *contacts, double a, double b) {
    NSInteger count = 0;
    for (NSNumber *contact in contacts)
        count += (NSInteger)floor(b - contact.doubleValue + 1e-10) -
                 (NSInteger)floor(a - contact.doubleValue + 1e-10);
    return count;
}

const double SkeletalMotionTransitionSeconds = .14;

@implementation SkeletalMotionTimeline {
    double _scale, _identityPhase, _idlePhase, _idleElapsed;
    SkeletalMotionRequest _previous;
    NSString *_previousSemantic;
    BOOL _began, _hadDistance;
}
- (instancetype)initWithIdentity:(NSString *)identity scale:(double)scale {
    if (!Text(identity) || !isfinite(scale) || scale <= 0) return nil;
    if ((self = [super init])) {
        _scale = scale;
        _identityPhase = IdentityPhase(identity);
        _idlePhase = _identityPhase;
        _sourcePhase = _idlePhase;
        _previous = (SkeletalMotionRequest){@"idle",SkeletalMotionClockTime,0,YES,YES,0,0};
    }
    return self;
}
- (double)phaseForTiming:(SkeletalMotionTiming)t {
    return UnitPhase(t.stancePhase + _stridePhase / t.stridesPerClip);
}
- (SkeletalMotionRequest)resolveRequest:(SkeletalMotionRequest)action deltaTime:(double *)dt {
    if (!dt || !isfinite(*dt) || *dt < 0) return action;
    BOOL settling = _began && _previous.clock == SkeletalMotionClockDistance &&
                    _previous.ground && action.ground && _previous.anchor == action.anchor &&
                    action.resting && action.clock == SkeletalMotionClockTime;
    if (!settling) {
        _stationaryRequestSeconds = 0;
        return action;
    }
    // A speed still above numerical zero is actual slow locomotion, not a
    // stationary request. Do not lose that physical distance at a boundary.
    if (action.speed > 1e-5) {
        _stationaryRequestSeconds = 0;
        SkeletalMotionRequest held = _previous;
        held.speed = action.speed;
        return held;
    }
    double remaining = fmax(0, SkeletalMotionTransitionSeconds - _stationaryRequestSeconds);
    _stationaryRequestSeconds += *dt;
    if (*dt < remaining) {
        // The root may be moving slowly (or not at all). The actual distance
        // still owns phase. Retain the previous whole source gait until a
        // stand has physically persisted through one normal fade window.
        SkeletalMotionRequest held = _previous;
        held.speed = action.speed;
        return held;
    }
    // The part of this frame before the settling boundary kept the old pose.
    // Sample/fade idle only for the true elapsed duration after the boundary.
    *dt -= remaining;
    return action;
}
- (BOOL)advance:(SkeletalMotionRequest)action timing:(SkeletalMotionTiming)t
   contactPhases:(NSArray<NSNumber *> *)contacts deltaTime:(double)dt {
    if (!Text(action.semantic) || !isfinite(dt) || dt < 0 || !isfinite(action.progress) || !isfinite(action.speed) ||
        action.speed < 0 || action.progress < 0 || action.progress > 1 ||
        !isfinite(t.duration) || t.duration <= 0 || !t.stridesPerClip) return NO;
    _footContacts = 0;
    _anchorChanged = _began && (action.anchor != _previous.anchor || action.ground != _previous.ground);
    switch (action.clock) {
        case SkeletalMotionClockDistance: {
            if (!t.looping || !isfinite(t.distanceMetresPerStride) || t.distanceMetresPerStride <= 0 ||
                !isfinite(t.stancePhase) || t.stancePhase < 0 || t.stancePhase >= 1 || ![contacts isKindOfClass:NSArray.class]) return NO;
            double previous=-1;
            for(id phase in contacts) {
                if(!Number(phase) || [phase doubleValue]<0 || [phase doubleValue]>=1 ||
                    [phase doubleValue]<=previous) return NO;
                previous=[phase doubleValue];
            }
            // Initially seen moving residents need deterministic variation.
            // Starting after a genuine completed stand uses a measured
            // stance. A resumed stop during its fade retains the last
            // travelled phase instead of mirroring/jumping to one foot.
            if (!_hadDistance) _stridePhase = (!_began || (_previous.clock == SkeletalMotionClockTime && _idleElapsed == 0)) ? _identityPhase : 0;
            else if (_previous.clock != SkeletalMotionClockDistance &&
                     (_previous.clock != SkeletalMotionClockTime || _idleElapsed >= SkeletalMotionTransitionSeconds)) _stridePhase = 0;
            double advance = action.speed * dt / (_scale * t.distanceMetresPerStride);
            if (!isfinite(advance) || advance > INT32_MAX / 4) return NO;
            double before = t.stancePhase + _stridePhase / t.stridesPerClip;
            _stridePhase += advance;
            double after = t.stancePhase + _stridePhase / t.stridesPerClip;
            _footContacts = CrossedContacts(contacts, before, after);
            _sourcePhase = UnitPhase(after);
            _idleElapsed = 0;
            _hadDistance = YES;
            break;
        }
        case SkeletalMotionClockTime:
            if (!t.looping) return NO;
            _idlePhase = UnitPhase(_idlePhase + dt / t.duration);
            _idleElapsed += dt;
            _sourcePhase = _idlePhase;
            break;
        case SkeletalMotionClockNormalized:
        case SkeletalMotionClockHold:
            if (t.looping) return NO;
            _sourcePhase = action.progress;
            _idleElapsed = 0;
            break;
        default: return NO;
    }
    _previousSemantic = action.semantic.copy;
    _previous = action;
    _previous.semantic = _previousSemantic;
    _began = YES;
    return YES;
}
@end

static SkeletalMotionTiming ClipTiming(SkeletalOffsetClip *clip) {
    return (SkeletalMotionTiming){clip.duration,clip.distanceMetresPerCycle/clip.stridesPerClip,
                             clip.stancePhase,clip.stridesPerClip,clip.looping};
}

@implementation SkeletalOffsetPlayback {
    NSDictionary<NSString *, SkeletalOffsetClip *> *_clips;
    SkeletalOffsetClip *_active, *_blendClip;
    SkeletalMotionRequest _previous;
    NSString *_previousSemantic;
    SkeletalMotionTimeline *_timeline;
    double _blendAge, _blendDuration, _normalizedBlendEnd;
    NSData *_blendFrom, *_worldPose;
    BOOL _posePending;
}
- (instancetype)initWithRig:(SkeletalOffsetRig *)rig clips:(NSDictionary<NSString *,SkeletalOffsetClip *> *)clips
                   identity:(NSString *)identity scale:(double)scale {
    if (!rig || !Text(identity) || !isfinite(scale) || scale <= 0 || !clips[@"idle"] ||
        !clips[@"walk"] || !clips[@"run"]) return nil;
    for (NSString *semantic in clips) {
        SkeletalOffsetClip *clip = clips[semantic];
        if (![clip isKindOfClass:SkeletalOffsetClip.class] || clip.rig != rig || ![clip.semantic isEqual:semantic]) return nil;
    }
    if (!clips[@"idle"].looping || clips[@"idle"].distanceMetresPerCycle > 0 ||
        clips[@"walk"].distanceMetresPerCycle <= 0 || clips[@"run"].distanceMetresPerCycle <= 0) return nil;
    if ((self = [super init])) {
        _rig = rig;
        _clips = clips.copy;
        _timeline = [[SkeletalMotionTimeline alloc] initWithIdentity:identity scale:scale];
        _blendFraction = 1;
        _active = clips[@"idle"];
        _semantic = @"idle";
        _previous = (SkeletalMotionRequest){@"idle",SkeletalMotionClockTime,0,YES,YES,0,0};
        _worldPose = [_active samplePhase:_timeline.sourcePhase];
        _sourcePhase = _timeline.sourcePhase;
    }
    return self;
}
- (NSData *)worldPose {
    // A hidden actor still owns the same clock, source phase and transitions.
    // Materialize its exact raw pose only when a transition needs it or a
    // consumer requests it (receipt, visibility return). Never quantize time.
    if (_posePending) {
        _worldPose = [_active samplePhase:_sourcePhase];
        _posePending = NO;
    }
    return _worldPose;
}
- (BOOL)applyRequest:(SkeletalMotionRequest)action deltaTime:(double)dt {
    return [self applyRequest:action deltaTime:dt evaluatePose:YES];
}
- (BOOL)applyRequest:(SkeletalMotionRequest)action deltaTime:(double)dt evaluatePose:(BOOL)evaluate {
    if (!Text(action.semantic) || !isfinite(dt) || dt < 0 || !isfinite(action.progress) || !isfinite(action.speed) ||
        action.speed < 0 || action.progress < 0 || action.progress > 1) return NO;
    action = [_timeline resolveRequest:action deltaTime:&dt];
    NSString *semantic = action.semantic;
    SkeletalOffsetClip *clip = semantic ? _clips[semantic] : nil;
    if (!clip) return NO;
    BOOL distance = action.clock == SkeletalMotionClockDistance;
    if (distance && (!clip.looping || clip.distanceMetresPerCycle <= 0)) return NO;
    if (action.clock == SkeletalMotionClockTime && !clip.looping) return NO;
    if (!Ordinary(action.clock) && clip.looping) return NO;
    if (![_timeline advance:action timing:ClipTiming(clip) contactPhases:clip.contactPhases deltaTime:dt]) return NO;
    _footContacts = _timeline.footContacts;
    if (clip != _active || action.anchor != _previous.anchor || action.ground != _previous.ground) {
        // All blends stay in the same authored ground coordinate frame.
        // Finite clips opt into a bounded transition before their physical
        // event and after completion. Door/seat anchor transforms are exact.
        BOOL sameGround = action.ground && _previous.ground && action.anchor==_previous.anchor;
        BOOL ordinaryFade = sameGround && Ordinary(action.clock) && Ordinary(_previous.clock);
        BOOL actionEntry = sameGround && !Ordinary(action.clock) && clip.groundBlendInEnd > 0;
        BOOL actionExit = sameGround && Ordinary(action.clock) && !Ordinary(_previous.clock) && _active.groundBlendOutSeconds > 0;
        BOOL fade = ordinaryFade || actionEntry || actionExit;
        // Walk/run are sampled at the same stride during an ordinary handoff.
        // On interruption (or a finite event), use the actual displayed pose.
        _blendClip = ordinaryFade && !_transitioning &&
                     action.clock == SkeletalMotionClockDistance &&
                     _previous.clock == SkeletalMotionClockDistance ? _active : nil;
        _blendFrom = fade && !_blendClip ? self.worldPose : nil;
        _posePending = NO;
        _outgoingSemantic = fade ? (_transitioning ? @"evaluated-pose" : _active.semantic) : nil;
        _outgoingPhase = _sourcePhase;
        _blendAge = 0;
        _blendDuration = actionExit ? _active.groundBlendOutSeconds : SkeletalMotionTransitionSeconds;
        _normalizedBlendEnd = actionEntry ? clip.groundBlendInEnd : 0;
        _active = clip;
        _semantic = semantic.copy;
    }
    double phase = _timeline.sourcePhase;
    if (!isfinite(phase)) return NO;
    _sourcePhase = phase;
    if (_blendFrom || _blendClip) {
        NSData *target = [clip samplePhase:phase];
        if (!target) return NO;
        _posePending = NO;
        _blendAge += dt;
        double t = fmin(1, _normalizedBlendEnd > 0 ? phase / _normalizedBlendEnd : _blendAge / _blendDuration);
        _blendFraction = t * t * (3 - 2 * t);
        NSData *from = _blendFrom;
        if (_blendClip) {
            _outgoingPhase = [_timeline phaseForTiming:ClipTiming(_blendClip)];
            from = [_blendClip samplePhase:_outgoingPhase];
        }
        _worldPose = [_rig interpolate:from toward:target fraction:_blendFraction];
        if (_blendFraction == 1) { _blendFrom = nil; _blendClip = nil; _outgoingSemantic = nil; }
    } else {
        _blendFraction = 1;
        _posePending = YES;
        if (evaluate && !self.worldPose) return NO;
        _outgoingSemantic = nil;
    }
    _transitioning = _blendFrom || _blendClip;
    _previousSemantic = action.semantic.copy;
    _previous = action;
    _previous.semantic = _previousSemantic;
    return _posePending || _worldPose != nil;
}
@end

@implementation SkeletalOffsetSkin {
    SkeletalOffsetRig *_rig;
    NSData *_starts, *_records;
    simd_double4x4 _basis;
}
- (instancetype)initWithRig:(SkeletalOffsetRig *)rig starts:(NSData *)starts records:(NSData *)records
                      basis:(NSData *)basis vertexCount:(NSUInteger)vertexCount {
    if (!rig || !vertexCount || vertexCount > 50000 || !Data(starts) || !Data(records) || !Data(basis) ||
        starts.length != (vertexCount + 1) * sizeof(uint32_t) || basis.length != sizeof(simd_double4x4) ||
        !records.length || records.length % sizeof(Influence)) return nil;
    simd_double4x4 transform = MatrixAt(basis, 0);
    if (!Similarity(transform, NO)) return nil;
    NSUInteger total = records.length / sizeof(Influence);
    const uint8_t *offsets = starts.bytes, *weights = records.bytes;
    if (OffsetAt(offsets,0) || OffsetAt(offsets,vertexCount) != total) return nil;
    for (NSUInteger i = 0; i < vertexCount; ++i) {
        uint32_t begin = OffsetAt(offsets,i), end = OffsetAt(offsets,i+1);
        if (end <= begin || end > total || end - begin > rig.names.count) return nil;
        double sum = 0;
        for (NSUInteger j = begin; j < end; ++j) {
            Influence row = InfluenceAt(weights,j);
            if (row.bone >= rig.names.count || !isfinite(row.weight) || row.weight < 0 ||
                !Finite3((simd_double3){row.x,row.y,row.z}) ||
                !Finite3((simd_double3){row.nx,row.ny,row.nz})) return nil;
            sum += row.weight;
        }
        if (fabs(sum - 1) > 2e-6) return nil;
    }
    if ((self = [super init])) {
        _rig = rig;
        _vertexCount = vertexCount;
        _starts = starts.copy;
        _records = records.copy;
        _basis = transform;
    }
    return self;
}
- (BOOL)evaluate:(NSData *)pose positions:(NSData **)positions normals:(NSData **)normals {
    if (!positions || !normals || !Data(pose) || pose.length != _rig.names.count * sizeof(simd_double4x4)) return NO;
    NSUInteger bones = _rig.names.count, count = _vertexCount;
    simd_double4x4 matrices[bones];
    const uint8_t *poseBytes = pose.bytes;
    for (NSUInteger i = 0; i < bones; ++i) {
        simd_double4x4 world = MatrixAtBytes(poseBytes, i);
        if (!Similarity(world,YES)) return NO;
        matrices[i] = simd_mul(_basis, world);
    }
    const uint8_t *offsets = _starts.bytes, *rows = _records.bytes;
    NSMutableData *pd = [NSMutableData dataWithLength:count * 3 * sizeof(float)];
    NSMutableData *nd = [NSMutableData dataWithLength:pd.length];
    float *p = pd.mutableBytes, *n = nd.mutableBytes;
    for (NSUInteger i = 0; i < count; ++i) {
        simd_double3 pos = {0,0,0}, normal = {0,0,0};
        uint32_t begin=OffsetAt(offsets,i), end=OffsetAt(offsets,i+1);
        for (NSUInteger j = begin; j < end; ++j) {
            Influence row = InfluenceAt(rows,j);
            simd_double4x4 matrix = matrices[row.bone];
            pos += simd_mul(matrix, (simd_double4){row.x,row.y,row.z,1}).xyz * row.weight;
            normal += simd_mul(matrix, (simd_double4){row.nx,row.ny,row.nz,0}).xyz * row.weight;
        }
        double length = simd_length(normal);
        if (!Finite3(pos) || !isfinite(length) || length < 1e-12) return NO;
        normal /= length;
        for (NSUInteger k = 0; k < 3; ++k) {
            p[3 * i + k] = (float)pos[k];
            n[3 * i + k] = (float)normal[k];
        }
    }
    *positions = pd;
    *normals = nd;
    return YES;
}
@end
