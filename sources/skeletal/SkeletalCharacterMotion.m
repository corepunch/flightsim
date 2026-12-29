#import "SkeletalCharacterMotion.h"
#import "SkeletalCompactInfluence.h"
#import <math.h>

typedef struct {
    simd_quatd rotation;
    simd_double3 translation;
} LocalTransform;

typedef FSSkinInfluence32 Influence;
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

// CPK1 is the cooked rigid local transform stream. It keeps uniformly
// sampled clip timing separate from quantized per-joint tracks. No authored
// world matrix array or precomputed full local frame table is retained.
enum { CompactRotation16=1,CompactRotationConstant=2,CompactTranslationX=4,CompactRotationRange8=32 };
typedef struct {
    uint32_t omitted,rotation,range,translation[3];
    float base[3],extent[3];
    uint8_t flags;
} CompactOffsetTrack;
static uint16_t CompactU16(const uint8_t *p){return (uint16_t)p[0]|(uint16_t)p[1]<<8;}
static float CompactFloat(const uint8_t *p){uint32_t bits=(uint32_t)p[0]|(uint32_t)p[1]<<8|(uint32_t)p[2]<<16|(uint32_t)p[3]<<24;float v;memcpy(&v,&bits,sizeof(v));return v;}
static BOOL CompactTake(NSUInteger *at,NSUInteger bytes,NSUInteger limit){if(*at>limit||bytes>limit-*at)return NO;*at+=bytes;return YES;}
static int CompactSigned8(uint8_t v){return v>=128?(int)v-256:(int)v;}
static int CompactSigned16(uint16_t v){return v>=32768?(int)v-65536:(int)v;}
static unsigned CompactOmitted(const uint8_t *bytes,const CompactOffsetTrack *t,NSUInteger frame){return (bytes[t->omitted+frame/4]>>((frame%4)*2))&3;}
static BOOL CompactQuaternion(const uint8_t *bytes,const CompactOffsetTrack *t,NSUInteger frame,simd_quatd *out){
    simd_double4 vector={0,0,0,0};
    if(t->flags&CompactRotationConstant){for(unsigned c=0;c<4;c++)vector[c]=CompactFloat(bytes+t->rotation+c*4);double length=simd_length(vector);if(!isfinite(length)||fabs(length-1)>1e-4)return NO;}
    else {
        unsigned omitted=CompactOmitted(bytes,t,frame);double values[3];BOOL wide=(t->flags&CompactRotation16)!=0;
        if(t->flags&CompactRotationRange8){
            uint8_t mask=bytes[t->range];if(!(mask&(1<<omitted)))return NO;NSUInteger range=t->range+1;
            for(unsigned g=0;g<omitted;g++)if(mask&(1<<g))range+=24;
            for(unsigned c=0;c<3;c++){int q=CompactSigned8(bytes[t->rotation+frame*3+c]);if(q==-128)return NO;
                double base=CompactFloat(bytes+range+c*4),extent=CompactFloat(bytes+range+12+c*4);values[c]=base+extent*(q+127)/254.;}
        }else{
            const double range=0.707106781186547524400844362104849,scale=range/(wide?32767.:127.);
            for(unsigned c=0;c<3;c++){const uint8_t *key=bytes+t->rotation+(frame*3+c)*(wide?2:1);int q=wide?CompactSigned16(CompactU16(key)):CompactSigned8(*key);
                if(q==(wide?-32768:-128))return NO;values[c]=q*scale;}
        }
        double sum=0;unsigned value=0;for(unsigned c=0;c<4;c++)if(c!=omitted){double x=values[value++];if(!isfinite(x))return NO;vector[c]=x;sum+=x*x;}
        if(sum>=1.)return NO;vector[omitted]=sqrt(fmax(0.,1.-sum));
    }
    out->vector=simd_normalize(vector);return YES;
}
@interface SkeletalCompactOffsetFrames : NSObject
@property(nonatomic,readonly) NSUInteger frameCount;
- (instancetype)initWithData:(NSData *)data rig:(SkeletalOffsetRig *)rig;
- (NSData *)localFrame:(NSUInteger)frame;
@end
@implementation SkeletalCompactOffsetFrames {
    NSData *_data,*_tracks;
    NSUInteger _bones;
    // The two recently sampled interpolation keys are the only decoded
    // frame ownership. Never expand a whole authored clip into runtime RAM.
    NSUInteger _firstIndex,_secondIndex;
    NSData *_firstFrame,*_secondFrame;
}
- (instancetype)initWithData:(NSData *)data rig:(SkeletalOffsetRig *)rig {
    if(!Data(data)||data.length<8||data.length>UINT32_MAX||!rig)return nil;
    NSData *immutable=data.copy;const uint8_t *bytes=immutable.bytes;NSUInteger limit=immutable.length;
    if(memcmp(bytes,"CPK1",4))return nil;
    NSUInteger bones=CompactU16(bytes+4),frames=CompactU16(bytes+6);
    if(!bones||bones!=rig.names.count||bones>512||!frames||frames>4096)return nil;
    NSMutableData *tracks=[NSMutableData dataWithLength:bones*sizeof(CompactOffsetTrack)];CompactOffsetTrack *out=tracks.mutableBytes;NSUInteger at=8;
    for(NSUInteger bone=0;bone<bones;bone++){
        CompactOffsetTrack t={0};if(!CompactTake(&at,1,limit))return nil;t.flags=bytes[at-1];
        if((t.flags&~63)||((t.flags&CompactRotationRange8)&&(t.flags&(CompactRotation16|CompactRotationConstant))))return nil;
        for(unsigned c=0;c<3;c++){if(!CompactTake(&at,4,limit))return nil;t.base[c]=CompactFloat(bytes+at-4);if(!isfinite(t.base[c]))return nil;}
        for(unsigned c=0;c<3;c++)if(t.flags&(CompactTranslationX<<c)){if(!CompactTake(&at,4,limit))return nil;t.extent[c]=CompactFloat(bytes+at-4);if(!isfinite(t.extent[c])||t.extent[c]<=0)return nil;}
        if(t.flags&CompactRotationConstant){t.rotation=(uint32_t)at;if(!CompactTake(&at,16,limit))return nil;simd_quatd q;if(!CompactQuaternion(bytes,&t,0,&q))return nil;}
        else{
            if(t.flags&CompactRotationRange8){t.range=(uint32_t)at;if(!CompactTake(&at,1,limit))return nil;uint8_t mask=bytes[at-1];if(!mask||(mask&~15))return nil;
                for(unsigned g=0;g<4;g++)if(mask&(1<<g)){float base[3],extent[3];
                    for(unsigned c=0;c<3;c++){if(!CompactTake(&at,4,limit))return nil;base[c]=CompactFloat(bytes+at-4);if(!isfinite(base[c])||fabs(base[c])>.707107)return nil;}
                    for(unsigned c=0;c<3;c++){if(!CompactTake(&at,4,limit))return nil;extent[c]=CompactFloat(bytes+at-4);if(!isfinite(extent[c])||extent[c]<0||(double)base[c]+extent[c]>.707107)return nil;}
                }
            }
            t.omitted=(uint32_t)at;if(!CompactTake(&at,(frames+3)/4,limit))return nil;
            if((frames%4)&&((bytes[at-1]>>(2*(frames%4)))!=0))return nil;
            t.rotation=(uint32_t)at;if(!CompactTake(&at,frames*3*((t.flags&CompactRotation16)?2:1),limit))return nil;
            // Validate every coded rotation, including unused motion in the
            // private roster. The index and signed sample range are checked
            // before any frame can be selected; parsing never builds matrices.
            for(NSUInteger f=0;f<frames;f++){simd_quatd q;if(!CompactQuaternion(bytes,&t,f,&q))return nil;}
        }
        for(unsigned c=0;c<3;c++)if(t.flags&(CompactTranslationX<<c)){t.translation[c]=(uint32_t)at;if(!CompactTake(&at,frames*2,limit))return nil;}
        out[bone]=t;
    }
    if(at!=limit)return nil;
    if((self=[super init])){_data=immutable;_tracks=tracks;_bones=bones;_frameCount=frames;}
    return self;
}
- (NSData *)localFrame:(NSUInteger)frame {
    if(frame>=_frameCount)return nil;
    @synchronized(self){if(_firstFrame&&_firstIndex==frame)return _firstFrame;if(_secondFrame&&_secondIndex==frame)return _secondFrame;}
    NSMutableData *decoded=[NSMutableData dataWithLength:_bones*sizeof(LocalTransform)];uint8_t *out=decoded.mutableBytes;
    const uint8_t *bytes=_data.bytes;const CompactOffsetTrack *tracks=_tracks.bytes;
    for(NSUInteger bone=0;bone<_bones;bone++){
        const CompactOffsetTrack *t=tracks+bone;LocalTransform key={0};if(!CompactQuaternion(bytes,t,frame,&key.rotation))return nil;
        for(unsigned c=0;c<3;c++){double x=t->base[c];if(t->flags&(CompactTranslationX<<c))x+=(double)t->extent[c]*CompactU16(bytes+t->translation[c]+frame*2)/65535.;key.translation[c]=x;}
        memcpy(out+bone*sizeof(key),&key,sizeof(key));
    }
    @synchronized(self){if(_firstFrame&&_firstIndex==frame)return _firstFrame;if(_secondFrame&&_secondIndex==frame)return _secondFrame;
        _secondIndex=_firstIndex;_secondFrame=_firstFrame;_firstIndex=frame;_firstFrame=decoded;return _firstFrame;}
}
@end
@interface SkeletalOffsetClip ()
- (instancetype)initWithSemantic:(NSString *)semantic rig:(SkeletalOffsetRig *)rig record:(NSDictionary *)record
                       compact:(SkeletalCompactOffsetFrames *)compact;
@end
@implementation SkeletalCompactClipPreparation {
    SkeletalOffsetRig *_rig;
    NSMutableDictionary<NSData *,SkeletalCompactOffsetFrames *> *_frames;
}
- (instancetype)initWithRig:(SkeletalOffsetRig *)rig {if(!rig)return nil;if((self=[super init])){_rig=rig;_frames=[NSMutableDictionary dictionary];}return self;}
- (SkeletalOffsetClip *)clipWithSemantic:(NSString *)semantic record:(NSDictionary *)record {
    if(![record isKindOfClass:NSDictionary.class])return nil;
    NSData *bytes=record[@"compactPoseBytes"];if(!Data(bytes)||record[@"frames"])return nil;
    SkeletalCompactOffsetFrames *frames=_frames[bytes];
    if(!frames){frames=[[SkeletalCompactOffsetFrames alloc]initWithData:bytes rig:_rig];if(!frames)return nil;_frames[bytes]=frames;}
    return [[SkeletalOffsetClip alloc]initWithSemantic:semantic rig:_rig record:record compact:frames];
}
@end

static double UnitPhase(double x) { return x - floor(x); }
@implementation SkeletalOffsetClip {
    NSArray<NSData *> *_frames, *_localFrames;
    SkeletalCompactOffsetFrames *_compactFrames;
}
- (instancetype)initWithSemantic:(NSString *)semantic rig:(SkeletalOffsetRig *)rig record:(NSDictionary *)record {
    return [self initWithSemantic:semantic rig:rig record:record compact:nil];
}
- (instancetype)initWithSemantic:(NSString *)semantic rig:(SkeletalOffsetRig *)rig record:(NSDictionary *)record
                       compact:(SkeletalCompactOffsetFrames *)compact {
    if (!Text(semantic) || !rig || ![record isKindOfClass:NSDictionary.class] ||
        !Number(record[@"fps"]) || !Number(record[@"duration"]) || !Flag(record[@"loop"])) return nil;
    NSArray *frames=record[@"frames"];id compactBytes=record[@"compactPoseBytes"];
    if(compactBytes){if(frames||!Data(compactBytes))return nil;if(!compact)compact=[[SkeletalCompactOffsetFrames alloc]initWithData:compactBytes rig:rig];if(!compact)return nil;}
    else if(compact||![frames isKindOfClass:NSArray.class]||!frames.count||frames.count>4096)return nil;
    NSUInteger frameCount=compact?compact.frameCount:frames.count;
    double fps = [record[@"fps"] doubleValue], duration = [record[@"duration"] doubleValue];
    BOOL loop = [record[@"loop"] boolValue];
    NSNumber *vertical = record[@"verticalRootMotion"];
    if (vertical && (!Flag(vertical) || (vertical.boolValue && loop))) return nil;
    if (fps < 1 || fps > 240 || duration <= 0 || duration > 180) return nil;
    // A periodic sequence normally wraps from its last sample to its first.
    // An authored end key instead closes the final interval at the clip duration.
    NSNumber *endKey = record[@"includesLoopEnd"];
    if (endKey && (!Flag(endKey) || (endKey.boolValue && !loop))) return nil;
    NSUInteger intervals = loop && !endKey.boolValue ? frameCount : MAX(1, frameCount - 1);
    if (fabs(duration - intervals / fps) > (0.50001 / fps)) return nil;
    if (loop && frameCount < 2) return nil;
    NSNumber *contact = record[@"continuousGroundContact"];
    if (contact && (!Flag(contact) || (contact.boolValue && !loop))) return nil;
    double blendIn = 0, blendOut = 0;
    if (record[@"groundBlendInEnd"] || record[@"groundBlendOutSeconds"]) {
        if (loop || !Number(record[@"groundBlendInEnd"]) || !Number(record[@"groundBlendOutSeconds"])) return nil;
        blendIn = [record[@"groundBlendInEnd"] doubleValue];
        blendOut = [record[@"groundBlendOutSeconds"] doubleValue];
        if (blendIn < 0 || blendIn >= 1 || blendOut < 0 || blendOut > 1 || (!blendIn && !blendOut)) return nil;
    }
    NSMutableArray *locals=nil;
    if(!compact){locals=[NSMutableArray arrayWithCapacity:frames.count];for(id frame in frames){if(![rig validWorldPose:frame])return nil;[locals addObject:[rig localTransforms:frame]];}}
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
    if ((self = [super init])) {
        _semantic = semantic.copy;
        _rig = rig;
        _duration = duration;
        _framesPerSecond = fps;
        _frameCount = frameCount;
        _sampleIntervals = intervals;
        _looping = loop;
        _verticalRootMotion = vertical.boolValue;
        _continuousGroundContact = contact.boolValue;
        _groundBlendInEnd = blendIn;
        _groundBlendOutSeconds = blendOut;
        _distanceMetresPerCycle = distance;
        _stancePhase = stance;
        _stridesPerClip = strides;
        _contactPhases = contacts.copy;
        _frames = frames.copy;
        _localFrames = locals.copy;
        _compactFrames=compact;
    }
    return self;
}
- (NSData *)samplePhase:(double)phase {
    if (!isfinite(phase)) return nil;
    double key = _looping ? UnitPhase(phase) * _sampleIntervals :
                           fmin(1, fmax(0, phase)) * (_frameCount - 1);
    NSUInteger index = (NSUInteger)floor(key);
    if (index >= _frameCount) index = _frameCount - 1;
    double fraction = key - index;
    if(_compactFrames){
        // Unlike the legacy exact source format, CPK1 is a validated cooked
        // numeric approximation even at endpoints; the original authored
        // matrices remain in the private source pack, not a second RAM array.
        NSUInteger next=(!_looping&&index==_frameCount-1)?index:(index+1)%_frameCount;
        NSData *a=[_compactFrames localFrame:index],*b=[_compactFrames localFrame:next];
        if(!a||!b)return nil;return [_rig interpolateLocals:a toward:b fraction:fraction];
    }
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
    // Numeric ID suffixes leave adjacent residents clustered in the high
    // bits of FNV-1a. Mix all bits before mapping to the unit interval.
    // SplitMix64 finalizer, independent of the clip and display clock.
    value = (value ^ (value >> 30)) * UINT64_C(0xbf58476d1ce4e5b9);
    value = (value ^ (value >> 27)) * UINT64_C(0x94d049bb133111eb);
    value ^= value >> 31;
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
    double _blendAge, _blendDuration, _normalizedBlendEnd, _fromContact;
    NSData *_blendFrom, *_worldPose;
    BOOL _posePending;
}
- (double)verticalMotionDuration:(NSString *)semantic {
    SkeletalOffsetClip *clip = _clips[semantic];
    return clip.verticalRootMotion ? clip.duration : 0;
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
        _groundContactWeight = _active.continuousGroundContact;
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
        _fromContact = _groundContactWeight;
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
    _groundContactWeight = _fromContact + _blendFraction * (clip.continuousGroundContact - _fromContact);
    _transitioning = _blendFrom || _blendClip;
    _previousSemantic = action.semantic.copy;
    _previous = action;
    _previous.semantic = _previousSemantic;
    return _posePending || _worldPose != nil;
}
@end

@implementation SkeletalOffsetSkin {
    SkeletalOffsetRig *_rig;
    NSData *_starts, *_records, *_ranges;
    simd_double4x4 _basis;
}
- (instancetype)initWithRig:(SkeletalOffsetRig *)rig starts:(NSData *)starts records:(NSData *)records
                      basis:(NSData *)basis vertexCount:(NSUInteger)vertexCount {
    return [self initWithRig:rig starts:starts records:records basis:basis vertexCount:vertexCount compact:NO];
}
- (instancetype)initCompactWithRig:(SkeletalOffsetRig *)rig starts:(NSData *)starts records:(NSData *)records
                             basis:(NSData *)basis vertexCount:(NSUInteger)vertexCount {
    return [self initWithRig:rig starts:starts records:records basis:basis vertexCount:vertexCount compact:YES];
}
- (instancetype)initWithRig:(SkeletalOffsetRig *)rig starts:(NSData *)starts records:(NSData *)records
                      basis:(NSData *)basis vertexCount:(NSUInteger)vertexCount compact:(BOOL)compact {
    if (!rig || !vertexCount || vertexCount > 50000 || !Data(starts) || !Data(records) || !Data(basis) ||
        starts.length != (vertexCount + 1) * sizeof(uint32_t) || basis.length != sizeof(simd_double4x4) ||
        !records.length || records.length % sizeof(Influence)) return nil;
    simd_double4x4 transform = MatrixAt(basis, 0);
    if (!Similarity(transform, NO)) return nil;
    NSUInteger total = records.length / sizeof(Influence);
    const uint8_t *offsets = starts.bytes, *weights = records.bytes;
    if (OffsetAt(offsets,0) || OffsetAt(offsets,vertexCount) != total) return nil;
    // A profile may have many joint names but very few influenced vertices.
    // If the fixed decode table eats the savings, keep the exact source.
    compact = compact && total * (sizeof(Influence) - sizeof(FSSkinInfluence16))
                        > rig.names.count * sizeof(FSSkinBoneRange);
    NSMutableData *rangeData=compact?[NSMutableData dataWithLength:rig.names.count*sizeof(FSSkinBoneRange)]:nil;
    FSSkinBoneRange *ranges=rangeData.mutableBytes;
    if (ranges) for (NSUInteger b=0;b<rig.names.count;++b) ranges[b]=FSSkinEmptyRange();
    for (NSUInteger i = 0; i < vertexCount; ++i) {
        uint32_t begin = OffsetAt(offsets,i), end = OffsetAt(offsets,i+1);
        if (end <= begin || end > total || end - begin > rig.names.count) return nil;
        double sum = 0;
        for (NSUInteger j = begin; j < end; ++j) {
            Influence row = InfluenceAt(weights,j);
            if (row.bone >= rig.names.count || !isfinite(row.weight) || row.weight < 0 ||
                !Finite3((simd_double3){row.x,row.y,row.z}) ||
                !Finite3((simd_double3){row.nx,row.ny,row.nz})) return nil;
            if (ranges) {
                float p[3]={row.x,row.y,row.z},n[3]={row.nx,row.ny,row.nz};
                FSSkinInclude(&ranges[row.bone],p,n);
            }
            sum += row.weight;
        }
        if (fabs(sum - 1) > 2e-6) return nil;
    }
    NSMutableData *encoded=nil;
    if (compact) {
        encoded=[NSMutableData dataWithLength:total*sizeof(FSSkinInfluence16)];
        FSSkinInfluence16 *out=encoded.mutableBytes;
        const double sceneScale=simd_length(transform.columns[0].xyz);
        for (NSUInteger j=0;j<total;++j) {
            Influence row=InfluenceAt(weights,j);
            float p[3]={row.x,row.y,row.z},n[3]={row.nx,row.ny,row.nz};
            FSSkinBoneRange b=ranges[row.bone];
            FSSkinInfluence16 q=FSSkinEncode(b,(uint16_t)row.bone,row.weight,p,n);
            // Preserve inputs not suited to this human-scale layout: wide local
            // offsets, tiny normals beside large ones, or extreme local scales.
            // Weight and joint are lossless; do not normalize individual normals.
            double pe=0,ne=0,n2=0,pm=0;
            for (unsigned c=0;c<3;c++) {
                const double span=(double)b.maximum[c]-b.minimum[c];
                const double dp=(double)b.minimum[c]+span*q.position[c]/65535.-p[c];
                const double dn=(double)b.normalRange*q.normal[c]/127.-n[c];
                pe+=dp*dp; ne+=dn*dn; n2+=(double)n[c]*n[c];
                pm=fmax(pm,fabs((double)p[c])*sceneScale);
            }
            if (sqrt(pe)*sceneScale>0.000025 || ne>0.000225*n2 || pm>128. ||
                !isfinite((float)(b.normalRange*sceneScale)) ||
                (b.normalRange && b.normalRange*sceneScale<FLT_MIN)) {
                compact=NO;
                break;
            }
            out[j]=q;
        }
        if (compact) {
            // Unreferenced joints have no values; keep palette math finite.
            for (NSUInteger b=0;b<rig.names.count;++b)
                if(ranges[b].maximum[0]<ranges[b].minimum[0])ranges[b]=(FSSkinBoneRange){0};
        } else {
            // Exactly one owned immutable influence representation survives.
            encoded=nil; rangeData=nil;
        }
    }
    if ((self = [super init])) {
        _rig = rig;
        _vertexCount = vertexCount;
        _starts = starts.copy;
        _records = encoded ?: records.copy;
        _ranges = rangeData;
        _basis = transform;
    }
    return self;
}
- (NSUInteger)retainedInfluenceBytes { return _starts.length+_records.length+_ranges.length; }
- (BOOL)evaluate:(NSData *)pose positions:(NSData **)positions normals:(NSData **)normals {
    if (!positions || !normals || !Data(pose) || pose.length != _rig.names.count * sizeof(simd_double4x4)) return NO;
    NSUInteger bones = _rig.names.count, count = _vertexCount;
    const uint8_t *poseBytes=pose.bytes;
    const FSSkinBoneRange *ranges=_ranges.bytes;
    if(ranges){
        // The cooked local offset/normal decode is folded into this pose once
        // per bone. Keep one float SIMD palette on the stack, never a second
        // expanded influence backing. The source/reference uses double below.
        typedef struct {simd_float4 p[4],n[3];} PackedBonePose;
        PackedBonePose palette[bones];
        for(NSUInteger i=0;i<bones;++i){
            simd_double4x4 world=MatrixAtBytes(poseBytes,i);
            if(!Similarity(world,YES))return NO;
            simd_double4x4 m=simd_mul(_basis,world);const FSSkinBoneRange b=ranges[i];
            palette[i].p[3]=__builtin_convertvector(simd_mul(m,(simd_double4){b.minimum[0],b.minimum[1],b.minimum[2],1}),simd_float4);
            for(unsigned c=0;c<3;c++){
                palette[i].p[c]=__builtin_convertvector(m.columns[c]*(((double)b.maximum[c]-b.minimum[c])/65535.),simd_float4);
                palette[i].n[c]=__builtin_convertvector(m.columns[c]*((double)b.normalRange/127.),simd_float4);
            }
        }
        const uint8_t *offsets=_starts.bytes;const FSSkinInfluence16 *src=_records.bytes;
        NSMutableData *pd=[NSMutableData dataWithLength:count*3*sizeof(float)],*nd=[NSMutableData dataWithLength:pd.length];
        float *p=pd.mutableBytes,*n=nd.mutableBytes;
        for(NSUInteger i=0;i<count;++i){
            simd_float4 point={0,0,0,0},normal={0,0,0,0};uint32_t begin=OffsetAt(offsets,i),end=OffsetAt(offsets,i+1);
            for(NSUInteger j=begin;j<end;++j){
                const FSSkinInfluence16 *rec=src+j;const PackedBonePose *k=palette+rec->bone;
                // Two bounded integer vector loads cover bone/XYZ and NX/NY/NZ/pad;
                // converting four lanes together maps to vector widening on Apple ARM.
                simd_ushort4 uq;simd_char4 nq;memcpy(&uq,&rec->bone,sizeof(uq));memcpy(&nq,rec->normal,sizeof(nq));
                simd_float4 posQ=__builtin_convertvector(uq,simd_float4),normQ=__builtin_convertvector(nq,simd_float4);
                point+=(k->p[0]*posQ.y+k->p[1]*posQ.z+k->p[2]*posQ.w+k->p[3])*rec->weight;
                normal+=(k->n[0]*normQ.x+k->n[1]*normQ.y+k->n[2]*normQ.z)*rec->weight;
            }
            float len=simd_length(normal.xyz);
            if(!isfinite(point.x)||!isfinite(point.y)||!isfinite(point.z)||!isfinite(len)||len<1e-12f)return NO;
            simd_float3 unit=normal.xyz/len;
            p[i*3]=point.x;p[i*3+1]=point.y;p[i*3+2]=point.z;
            n[i*3]=unit.x;n[i*3+1]=unit.y;n[i*3+2]=unit.z;
        }
        *positions=pd;*normals=nd;return YES;
    }
    simd_double4x4 matrices[bones];
    for(NSUInteger i=0;i<bones;++i){
        simd_double4x4 world=MatrixAtBytes(poseBytes,i);
        if(!Similarity(world,YES))return NO;
        matrices[i]=simd_mul(_basis,world);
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
