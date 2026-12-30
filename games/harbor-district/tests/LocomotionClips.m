#import "Checks.h"
#import "Shared.h"
#import "../cgame/HCharacterVisual.h"
#import "SkeletalLocalCharacterPack.h"
#import "../../../plugins/locomotion/review/LocomotionReview.h"
#import "../../../tools/review/NativeSceneMovie.h"

// MARK: - Offline motion stream

// LCP1/LCP2 are little-endian pipes from tools/animation/ant/preview.py. Each
// 60 Hz frame holds planar travel, hip displacement and XYZW snorm16
// changes from a common T pose. LCP2 also supplies three clip contact
// limits and four height/speed pairs per tick, shared by both actors.
enum { MaxJoints = 96, MaxClips = 16, Hz = 60 };
typedef struct { float x, z, hip[3]; } Root;
_Static_assert(sizeof(Root) == 20 && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__, "Unsupported frame layout");

static NSString *ReadLabel(void) {
    int length = fgetc(stdin);
    char bytes[128];
    if (length < 1 || length >= sizeof(bytes) || fread(bytes,1,length,stdin) != length ||
        memchr(bytes,0,length)) return nil;
    return [[NSString alloc] initWithBytes:bytes length:length encoding:NSASCIIStringEncoding];
}

typedef struct { int16_t height; uint16_t speed; } PackedMarker;
_Static_assert(sizeof(PackedMarker)==4 && sizeof(LocomotionPlantLimits)==12, "Invalid marker layout");

@interface HReviewClip : NSObject
@property(nonatomic,readonly) NSString *name;
@property(nonatomic,readonly) NSUInteger ticks, duration;
@property(nonatomic,readonly) NSData *frames;
@property(nonatomic,readonly) NSUInteger stride;
@property(nonatomic,readonly) LocomotionPlantLimits limits;
- (instancetype)initWithCurves:(BOOL)curves;
- (BOOL)mapRig:(NSArray<NSString *> *)names to:(int8_t *)mapping;
- (BOOL)sameChannelsAs:(HReviewClip *)other;
@end

@implementation HReviewClip {
    NSDictionary<NSString *, NSNumber *> *_slots;
}
- (instancetype)initWithCurves:(BOOL)curves {
    if (!(self=[super init])) return nil;
    _name = ReadLabel();
    uint16_t ticks;
    if (!_name || fread(&ticks,sizeof(ticks),1,stdin)!=1 || ticks<1 || ticks>Hz*60) return nil;
    int repeats=fgetc(stdin), count=fgetc(stdin), channels=fgetc(stdin);
    if (repeats<1 || repeats>8 || count<1 || count>MaxJoints || channels<1 || channels>count) return nil;
    _ticks=ticks;
    _duration=ticks*repeats;
    NSMutableDictionary *slots=[NSMutableDictionary dictionaryWithCapacity:count];
    for (int i=0; i<count; ++i) {
        NSString *name=ReadLabel();
        int slot=fgetc(stdin);
        if (!name || slots[name] || slot<0 || slot>=channels) return nil;
        slots[name]=@(slot);
    }
    if (!slots[@"Hips"]) return nil;
    _slots=slots;
    _stride=sizeof(Root) + channels*4*sizeof(int16_t);
    if (curves) {
        if (fread(&_limits,sizeof(_limits),1,stdin)!=1 ||
            !(_limits.ankleHeight>0 && _limits.toeHeight>0 && _limits.speed>0) ||
            !isfinite(_limits.ankleHeight+_limits.toeHeight+_limits.speed)) return nil;
        _stride+=4*sizeof(PackedMarker);
    }
    NSMutableData *data=[NSMutableData dataWithLength:(ticks+1)*_stride];
    if (fread(data.mutableBytes,1,data.length,stdin)!=data.length) return nil;
    for (int i=0; i<=ticks; ++i) {
        const uint8_t *frame=(const uint8_t *)data.bytes+i*_stride;
        for (int j=0; j<5; ++j) {
            float value;
            memcpy(&value,frame+j*sizeof(value),sizeof(value));
            if (!isfinite(value) || fabsf(value)>100) return nil;
        }
        const int16_t *q=(const int16_t *)(frame+sizeof(Root));
        for (int j=0; j<channels; ++j,q+=4) {
            double length=0;
            for (int k=0; k<4; ++k) length+=(double)q[k]*q[k];
            if (fabs(length/(32767.*32767.)-1)>.0001) return nil;
        }
    }
    _frames=data;
    return self;
}
- (BOOL)mapRig:(NSArray<NSString *> *)names to:(int8_t *)mapping {
    memset(mapping,-1,MaxJoints);
    for (NSString *key in _slots) {
        NSUInteger index=[names indexOfObject:key];
        if (index==NSNotFound || index>=MaxJoints) return NO;
        mapping[index]=_slots[key].charValue;
    }
    return YES;
}
- (BOOL)sameChannelsAs:(HReviewClip *)other {
    return other && [_slots isEqualToDictionary:other->_slots];
}
@end

// MARK: - Target bind and pose

static simd_double4x4 Matrix(NSData *data, NSUInteger index) {
    simd_double4x4 matrix;
    memcpy(&matrix,(const uint8_t *)data.bytes+index*sizeof(matrix),sizeof(matrix));
    return matrix;
}

static simd_float3 Travel(HReviewClip *clip, NSUInteger frame) {
    Root current, end;
    const uint8_t *bytes=clip.frames.bytes;
    memcpy(&current,bytes+(frame%clip.ticks)*clip.stride,sizeof(current));
    memcpy(&end,bytes+clip.ticks*clip.stride,sizeof(end));
    NSUInteger cycle=frame/clip.ticks;
    return (simd_float3){current.x+cycle*end.x,0,current.z+cycle*end.z};
}

// The steered player asks for the endpoint sample. A repeated review take
// uses the same frame number for the start of the next cycle.
static NSUInteger FrameIndex(NSUInteger frame, NSUInteger ticks, BOOL exact) {
    return exact ? frame : frame%ticks;
}

static simd_quatd RotationAt(const int16_t *rotations, int index) {
    const int16_t *q=rotations+4*index;
    return simd_normalize(simd_quaternion((simd_double4){q[0],q[1],q[2],q[3]}));
}

static simd_quatf Narrow(simd_quatd q) {
    return simd_quaternion(__builtin_convertvector(q.vector,simd_float4));
}

static simd_quatd Wide(simd_quatf q) {
    return simd_normalize(simd_quaternion(__builtin_convertvector(q.vector,simd_double4)));
}

typedef struct { const char *course; float scale; } HClipTerrain;
static bool ClipSupport(void *context, simd_float3 point, float yaw, uint64_t id,
                        LocomotionSupport *support) {
    HClipTerrain *terrain=context;
    if (!LocomotionReviewSupport((void *)terrain->course,point*terrain->scale,yaw,id,support)) return false;
    support->point/=terrain->scale;
    return true;
}

@interface HClipMotion : NSObject <SkeletalLocalGroundMotion>
@property(nonatomic,readonly) double legLength;
@property(nonatomic,readonly) NSData *worldPose;
@property(nonatomic,readonly) SkeletalOffsetRig *rig;
@property(nonatomic,readonly) simd_float4 weights;
- (BOOL)calibrate:(SkeletalLocalCharacter *)actor;
- (BOOL)sample:(HReviewClip *)clip frame:(NSUInteger)frame planting:(BOOL)planting;
- (BOOL)sample:(HReviewClip *)clip frame:(NSUInteger)frame blend:(HReviewClip *)blend blendFrame:(NSUInteger)blendFrame weight:(float)weight planting:(BOOL)planting exact:(BOOL)exact;
- (void)setInteractivePosition:(simd_float3)position yaw:(float)yaw scale:(float)scale course:(const char *)course;
@end

@implementation HClipMotion {
    HReviewClip *_mapped;
    int8_t _parent[MaxJoints], _channel[MaxJoints];
    NSUInteger _frame;
    BOOL _planting;
    int8_t _chain[2][4];
    LocomotionPlantLeg _legs[2];
    LocomotionPlantState _state;
    double _phase;
    BOOL _interactive;
    simd_float3 _position;
    float _yaw, _actorScale;
    HClipTerrain _terrain;
    simd_quatd _raw[MaxJoints], _from[MaxJoints];
    simd_float3 _rawHip, _fromHip;
    LocomotionPlantMarker _rawMarkers[2][2], _fromMarkers[2][2];
    float _rawYaw;
    int _fade;
    BOOL _hasRaw;
}
- (void)setInteractivePosition:(simd_float3)position yaw:(float)yaw scale:(float)scale course:(const char *)course {
    _interactive=YES;
    _position=position;
    _yaw=yaw;
    _actorScale=scale;
    _terrain=(HClipTerrain){course,scale};
}
- (BOOL)bindRig:(SkeletalOffsetRig *)rig basis:(simd_double4x4)basis support:(SkeletalBindSupport)support {
    if (!simd_equal(basis,matrix_identity_double4x4) || rig.names.count>MaxJoints ||
        ![rig.names.firstObject isEqual:@"Hips"]) return NO;
    _rig=rig;
    _worldPose=rig.bindWorld;
    for (NSUInteger i=0; i<rig.names.count; ++i) {
        NSInteger parent=rig.parents[i].integerValue;
        if (parent < -1 || parent >= (NSInteger)i || (i && parent<0)) return NO;
        _parent[i]=(int8_t)parent;
    }
    for (NSString *side in @[@"Left",@"Right"]) {
        for (NSString *part in @[@"Leg",@"Foot"]) {
            NSUInteger joint=[rig.names indexOfObject:[side stringByAppendingString:part]];
            if (joint==NSNotFound) return NO;
            _legLength+=.5*simd_distance(Matrix(_worldPose,joint).columns[3].xyz,
                                         Matrix(_worldPose,_parent[joint]).columns[3].xyz);
        }
    }
    return _legLength>0;
}
- (NSInteger)footContacts { return 0; }
- (double)phase { return _phase; }
- (BOOL)advanceSeconds:(double)seconds restarting:(BOOL)restart { return _worldPose!=nil; }
- (BOOL)calibrate:(SkeletalLocalCharacter *)actor {
    // At bind time this geometry is the undeformed shoe. Keep only the
    // support envelope and the weight of the moving toe on each side.
    SCNGeometrySource *src=[actor.node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    if (!src.vectorCount || !src.floatComponents || src.bytesPerComponent!=sizeof(float) ||
        src.componentsPerVector!=3) return NO;
    const uint8_t *bytes=(const uint8_t *)src.data.bytes+src.dataOffset;
    simd_float3 bind[2][5];
    for (int i=0; i<2; ++i) {
        NSString *side=i?@"Right":@"Left";
        int8_t *indices=_chain[i];
        simd_float3 *p=bind[i];
        p[0]=__builtin_convertvector(Matrix(_rig.bindWorld,0).columns[3].xyz,simd_float3);
        int j=0;
        for (NSString *part in @[@"UpLeg",@"Leg",@"Foot",@"ToeBase"]) {
            NSUInteger joint=[_rig.names indexOfObject:[side stringByAppendingString:part]];
            if (joint==NSNotFound || _parent[joint]!=(j?indices[j-1]:0)) return NO;
            indices[j++]=(int8_t)joint;
            p[j]=__builtin_convertvector(Matrix(_rig.bindWorld,joint).columns[3].xyz,simd_float3);
        }
    }
    for (int i=0; i<2; ++i) {
        const simd_float3 *p=bind[i];
        simd_float3 ankle=p[3], other=bind[1-i][3];
        NSMutableData *points=[NSMutableData data];
        [actor enumerateSupportForJoint:_chain[i][3] usingBlock:^(uint16_t vertex, float weight) {
            float v[3];
            HCheck(vertex<src.vectorCount);
            memcpy(v,bytes+src.dataStride*vertex,sizeof(v));
            simd_float3 point={v[0],v[1],v[2]};
            if (point.y>=ankle.y || simd_distance_squared(point,ankle)>simd_distance_squared(point,other)) return;
            simd_float4 sample=simd_make_float4(point-ankle,weight);
            [points appendBytes:&sample length:sizeof(sample)];
        }];
        if (!LocomotionPlantCalibrate(&_legs[i],p[1]-p[0],p[2]-p[1],p[3]-p[2],p[4]-p[3],
                                       points.bytes,(uint32_t)(points.length/sizeof(simd_float4)))) return NO;
    }
    return YES;
}
- (simd_float4)weights {
    return (simd_float4){_state.feet[0].locks[0].weight,_state.feet[0].locks[1].weight,
                         _state.feet[1].locks[0].weight,_state.feet[1].locks[1].weight};
}
- (BOOL)sample:(HReviewClip *)clip frame:(NSUInteger)frame planting:(BOOL)planting {
    return [self sample:clip frame:frame blend:nil blendFrame:0 weight:0 planting:planting exact:NO];
}
- (BOOL)sample:(HReviewClip *)clip frame:(NSUInteger)frame blend:(HReviewClip *)blend blendFrame:(NSUInteger)blendFrame weight:(float)weight planting:(BOOL)planting exact:(BOOL)exact {
    if (exact && frame>clip.ticks) return NO;
    BOOL mixing=exact && blend && weight>0.001f && blend.stride==clip.stride &&
        blendFrame<=blend.ticks && [clip sameChannelsAs:blend];
    BOOL same=_mapped==clip && _planting==planting;
    if (!_interactive && same && frame==_frame) return YES;
    if (_interactive && !same && _hasRaw && !mixing) {
        // Keep the outgoing world pose when the actor's heading changes at
        // a pivot boundary. A directional blend already spans the two poses.
        simd_quatd rotation=simd_quaternion((double)(_rawYaw-_yaw),(simd_double3){0,1,0});
        for (NSUInteger j=0; j<_rig.names.count; ++j) _from[j]=simd_mul(rotation,_raw[j]);
        _fromHip=__builtin_convertvector(simd_act(rotation,__builtin_convertvector(_rawHip,simd_double3)),simd_float3);
        memcpy(_fromMarkers,_rawMarkers,sizeof(_fromMarkers));
        _fade=9;
    }
    if (mixing) _fade=0;
    if (_mapped!=clip) {
        if (![clip mapRig:_rig.names to:_channel]) return NO;
        if (clip.limits.speed>0) {
            for (int i=0; i<2; ++i) for (int k=0; k<4; ++k)
                if (_channel[_chain[i][k]]<0) return NO;
        }
        _mapped=clip;
    }
    // A backwards seek or a mode change replays only the contact solve.
    // Forward skips still consume every source tick, including loop travel.
    BOOL continuous=same && frame>_frame;
    NSUInteger first=_interactive ? frame : (planting ? (continuous ? _frame+1 : 0) : frame);
    if (!_interactive && !continuous) _state=(LocomotionPlantState){0};
    _frame=frame;
    _planting=planting;
    _phase=(double)FrameIndex(frame,clip.ticks,exact)/clip.ticks;
    NSData *bind=_rig.bindWorld;
    simd_quatd change[MaxJoints];
    Root root, blendRoot={0};
    PackedMarker blendMarkers[2][2]={{0}};
    const int16_t *blendRotations=NULL;
    if (mixing) {
        const uint8_t *blendBytes=(const uint8_t *)blend.frames.bytes+blendFrame*blend.stride;
        memcpy(&blendRoot,blendBytes,sizeof(blendRoot));
        blendRotations=(const int16_t *)(blendBytes+sizeof(blendRoot));
        if (planting) memcpy(blendMarkers,blendBytes+blend.stride-sizeof(blendMarkers),sizeof(blendMarkers));
    }
    for (NSUInteger f=first; f<=frame; ++f) {
        const uint8_t *bytes=(const uint8_t *)clip.frames.bytes+FrameIndex(f,clip.ticks,exact)*clip.stride;
        memcpy(&root,bytes,sizeof(root));
        const int16_t *rotations=(const int16_t *)(bytes+sizeof(root));
        if (f==frame)
            for (NSUInteger j=0; j<_rig.names.count; ++j)
                if (_channel[j]>=0) {
                    change[j]=RotationAt(rotations,_channel[j]);
                    if (mixing) change[j]=simd_slerp(change[j],RotationAt(blendRotations,_channel[j]),(double)weight);
                    else if (_interactive && _fade) change[j]=simd_slerp(_from[j],change[j],(9.-_fade)/8.);
                    if (_interactive) _raw[j]=change[j];
                }
        if (!planting) break;
        LocomotionPlantInput input={.limits=clip.limits,.grounded=true,.dt=1.f/Hz};
        simd_quatf facing=simd_quaternion(_interactive ? _yaw : 0.f,(simd_float3){0,1,0});
        if (_interactive) { input.query=ClipSupport; input.context=&_terrain; }
        PackedMarker markers[2][2];
        memcpy(markers,bytes+clip.stride-sizeof(markers),sizeof(markers));
        simd_float3 hip={root.hip[0],root.hip[1],root.hip[2]};
        if (f==frame && mixing) hip=simd_mix(hip,(simd_float3){blendRoot.hip[0],blendRoot.hip[1],blendRoot.hip[2]},weight);
        else if (_interactive && _fade) hip=simd_mix(_fromHip,hip,(9.f-_fade)/8.f);
        if (_interactive) _rawHip=hip;
        LocomotionPlantPose sample={
            .hips=__builtin_convertvector(Matrix(bind,0).columns[3].xyz,simd_float3)+
                  (float)_legLength*((_interactive ? (simd_float3){0} : Travel(clip,f))+hip),
            .pelvis=simd_mul(facing,Narrow(f==frame ? change[0] : RotationAt(rotations,_channel[0]))),
        };
        if (_interactive) sample.hips=_position/_actorScale+simd_act(facing,sample.hips);
        for (int i=0; i<2; ++i) {
            for (int k=0; k<2; ++k) {
                PackedMarker m=markers[i][k];
                LocomotionPlantMarker marker={m.height/8192.f,m.speed/1024.f};
                if (f==frame && mixing) {
                    PackedMarker side=blendMarkers[i][k];
                    marker.height=simd_mix(marker.height,side.height/8192.f,weight);
                    marker.speed=simd_mix(marker.speed,side.speed/1024.f,weight);
                } else if (_interactive && _fade) {
                    float t=(9.f-_fade)/8.f;
                    marker.height=simd_mix(_fromMarkers[i][k].height,marker.height,t);
                    marker.speed=simd_mix(_fromMarkers[i][k].speed,marker.speed,t);
                }
                input.curves[i][k]=marker;
                if (_interactive) _rawMarkers[i][k]=marker;
            }
            int8_t *idx=_chain[i];
            simd_quatd q[4];
            for (int k=0; k<4; ++k) q[k]=f==frame ? change[idx[k]] : RotationAt(rotations,_channel[idx[k]]);
            sample.legs[i]=(LocomotionPlantRotation){
                simd_mul(facing,Narrow(q[0])),simd_mul(facing,Narrow(q[1])),
                simd_mul(facing,Narrow(q[2])),simd_mul(facing,Narrow(q[3]))};
        }
        if (!LocomotionPlantApply(&_state,_legs,&input,&sample)) return NO;
        if (f==frame) for (int i=0; i<2; ++i) {
            int8_t *idx=_chain[i];
            LocomotionPlantRotation q=sample.legs[i];
            if (_interactive) {
                simd_quatf inv=simd_inverse(facing);
                q.upper=simd_mul(inv,q.upper); q.lower=simd_mul(inv,q.lower);
                q.foot=simd_mul(inv,q.foot); q.toe=simd_mul(inv,q.toe);
            }
            change[idx[0]]=Wide(q.upper);
            change[idx[1]]=Wide(q.lower);
            change[idx[2]]=Wide(q.foot);
            change[idx[3]]=Wide(q.toe);
        }
    }
    if (_interactive) {
        _hasRaw=YES; _rawYaw=_yaw; if (_fade) --_fade;
        root.hip[0]=_rawHip.x; root.hip[1]=_rawHip.y; root.hip[2]=_rawHip.z;
    }
    NSMutableData *pose=[NSMutableData dataWithLength:bind.length];
    for (NSUInteger i=0; i<_rig.names.count; ++i) {
        int p=_parent[i];
        if (_channel[i]<0) change[i]=change[p];
        simd_double4x4 initial=Matrix(bind,i);
        simd_double4x4 world=simd_mul(simd_matrix4x4(change[i]),initial);
        simd_double3 point=initial.columns[3].xyz;
        if (p>=0) {
            simd_double3 offset=point-Matrix(bind,p).columns[3].xyz;
            point=Matrix(pose,p).columns[3].xyz+simd_act(change[p],offset);
        } else {
            point+=_legLength*(simd_double3){root.hip[0],root.hip[1],root.hip[2]};
            if (planting) point.y+=_state.hipsDelta;
        }
        world.columns[3]=simd_make_double4(point,1);
        memcpy((uint8_t *)pose.mutableBytes+i*sizeof(world),&world,sizeof(world));
    }
    _worldPose=pose;
    return YES;
}
@end

// MARK: - Shared floor and independent skin checks

// Classify in the bind pose, before either foot crosses the centre line.
// The check follows actual skin vertices so an ankle at the right height
// cannot hide a toe passing through the floor.
static NSData *SoleRegions(SkeletalLocalCharacter *actor) {
    simd_float3 p[MaxJoints];
    HCheck([actor copyPosedJointPositions:p capacity:MaxJoints]);
    simd_float3 ankle[2], toe[2];
    for (int i=0; i<2; ++i) {
        NSString *side=i?@"Right":@"Left";
        NSUInteger a=[actor.posedJointNames indexOfObject:[side stringByAppendingString:@"Foot"]];
        NSUInteger t=[actor.posedJointNames indexOfObject:[side stringByAppendingString:@"ToeBase"]];
        HCheck(a!=NSNotFound && t!=NSNotFound);
        ankle[i]=p[a];
        toe[i]=p[t];
    }
    SCNGeometrySource *src=[actor.node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    HCheck(src.vectorCount && src.floatComponents && src.bytesPerComponent==sizeof(float));
    const uint8_t *base=(const uint8_t *)src.data.bytes+src.dataOffset;
    NSMutableData *regions=[NSMutableData dataWithLength:src.vectorCount];
    uint8_t *region=regions.mutableBytes;
    for (NSUInteger j=0; j<src.vectorCount; ++j) {
        float v[3];
        memcpy(v,base+j*src.dataStride,sizeof(v));
        simd_float3 point=(simd_float3){v[0],v[1],v[2]}*actor.node.simdScale;
        int side=simd_distance_squared(point,ankle[0])>simd_distance_squared(point,ankle[1]);
        if (point.y<=ankle[side].y)
            region[j]=1+side*2+(point.z>.5f*(ankle[side].z+toe[side].z));
    }
    return regions;
}

@interface HClipScene : NSObject
@property(nonatomic,readonly) LocomotionReviewStage *stage;
@property(nonatomic,readonly) NSArray<HReviewClip *> *clips;
@property(nonatomic,readonly) NSUInteger duration;
@property(nonatomic) float yaw, pitch, distance;
@property(nonatomic) NSUInteger solo;
@property(nonatomic) BOOL sourceHeight, planting;
- (instancetype)initWithAngle:(float)angle;
- (void)resetAngle:(float)angle;
- (void)prepareChecks;
- (void)show:(NSUInteger)index frame:(NSUInteger)frame check:(BOOL)check;
- (void)showInteractive:(NSUInteger)index frame:(NSUInteger)frame position:(simd_float3)position yaw:(float)yaw course:(const char *)course;
- (void)showSteered:(NSUInteger)index frame:(NSUInteger)frame neighbor:(NSUInteger)neighbor neighborFrame:(NSUInteger)neighborFrame weight:(float)weight position:(simd_float3)position yaw:(float)yaw course:(const char *)course;
- (void)resetInteractive;
- (float)walkSpeed;
- (float)rootScale;
- (BOOL)checkInteractive;
@end

@implementation HClipScene {
    SkeletalLocalPack *_pack;
    SkeletalLocalCharacter *_actor[2];
    HClipMotion *_motion[2];
    NSData *_regions[2];
    NSUInteger _contactIndex[2][4];
    simd_float2 _contactXZ[2][4];
    simd_float3 _right;
    float _scale[2];
}
- (instancetype)initWithAngle:(float)angle {
    if (!(self=[super init])) return nil;
    char tag[4];
    if (fread(tag,1,4,stdin)!=4 || (memcmp(tag,"LCP1",4) && memcmp(tag,"LCP2",4))) return nil;
    _planting=tag[3]=='2';
    int count=fgetc(stdin);
    if (count<1 || count>MaxClips) return nil;
    NSMutableArray *clips=[NSMutableArray arrayWithCapacity:count];
    for (int i=0; i<count; ++i) {
        HReviewClip *clip=[[HReviewClip alloc] initWithCurves:_planting];
        if (!clip) return nil;
        [clips addObject:clip];
        _duration+=clip.duration;
    }
    if (fgetc(stdin)!=EOF || ferror(stdin)) return nil;
    _clips=clips;
    [self resetAngle:angle];
    _stage=[LocomotionReviewStage new];
    _pack=[[SkeletalLocalPack alloc] initWithURL:HCharacterPackURL() manifestSHA256:HCharacterRoster.shared.manifestSHA256];
    for (int i=0; i<2; ++i) {
        _motion[i]=[HClipMotion new];
        _actor[i]=[_pack characterForAppearance:i?@"patrol-female":@"patrol-male"
            variant:0 identity:@"player" presented:YES groundMotion:_motion[i]];
        if (!_actor[i].node || (_planting && ![_motion[i] calibrate:_actor[i]])) return nil;
        _scale[i]=_motion[i].legLength*_actor[i].node.simdScale.x;
        [_stage.root addChildNode:_actor[i].node];
    }
    return self;
}
- (void)prepareChecks {
    for (int i=0; i<2; ++i) _regions[i]=SoleRegions(_actor[i]);
}
- (void)resetInteractive {
    for (int i=0; i<2; ++i) _motion[i] = nil;
    for (int i=0; i<2; ++i) {
        [_actor[i].node removeFromParentNode];
        _motion[i]=[HClipMotion new];
        _actor[i]=[_pack characterForAppearance:i?@"patrol-female":@"patrol-male"
            variant:0 identity:@"player" presented:YES groundMotion:_motion[i]];
        HCheck(_actor[i].node && [_motion[i] calibrate:_actor[i]]);
        _scale[i]=_motion[i].legLength*_actor[i].node.simdScale.x;
        [_stage.root addChildNode:_actor[i].node];
    }
}
- (float)walkSpeed {
    HReviewClip *clip=_clips[0];
    simd_float3 travel=Travel(clip,clip.ticks);
    return simd_length(travel.xz)*_scale[0]*Hz/clip.ticks;
}
- (float)rootScale { return _scale[_solo==2 ? 1 : 0]; }
- (BOOL)checkInteractive {
    [self prepareChecks];
    const char *courses[]={"stairs","ramp"};
    BOOL passed=YES;
    for (int c=0; c<2; ++c) for (int a=0; a<2; ++a) for (int direction=0; direction<2; ++direction) {
        _solo=a+1;
        [self resetInteractive];
        float low=INFINITY, high=0, gapMax=0, slipMax=0;
        int worst=0, worstRegion=0;
        NSUInteger lastIndex[4]={0};
        simd_float3 lastPoint[4]={{0}};
        simd_float4 lastWeights={0};
        const float speed=[self walkSpeed];
        const int frames=(int)ceilf(8.f*Hz/speed)+1;
        for (int f=0; f<frames; ++f) {
            float distance=fminf(8.f,f*speed/Hz);
            float x=direction ? 4-distance : -4+distance;
            float yaw=direction ? -M_PI_2 : M_PI_2;
            simd_float2 xz={x,0};
            simd_float3 pos={x,LocomotionReviewRootHeight(courses[c],xz),0};
            [self showInteractive:0 frame:f position:pos yaw:yaw course:courses[c]];
            HCheck([_motion[a].rig validWorldPose:_motion[a].worldPose]);
            SCNGeometrySource *src=[_actor[a].node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
            const uint8_t *base=(const uint8_t *)src.data.bytes+src.dataOffset;
            const uint8_t *region=_regions[a].bytes;
            simd_quatf heading=simd_quaternion(yaw,(simd_float3){0,1,0});
            float gaps[4]={INFINITY,INFINITY,INFINITY,INFINITY};
            NSUInteger lowest[4]={0};
            simd_float4 weights=_motion[a].weights;
            for (NSUInteger j=0; j<src.vectorCount; ++j) {
                if (!region[j]) continue;
                float v[3]; memcpy(v,base+j*src.dataStride,sizeof(v));
                simd_float3 p=pos+simd_act(heading,(simd_float3){v[0],v[1],v[2]}*_actor[a].node.simdScale.x);
                LocomotionSupport support;
                HCheck(LocomotionReviewSupport((void *)courses[c],p,yaw,0,&support));
                if (p.y-support.point.y<low) { low=p.y-support.point.y; worst=f; worstRegion=region[j]; }
                int k=region[j]-1;
                if (p.y-support.point.y<gaps[k]) { gaps[k]=p.y-support.point.y; lowest[k]=j; }
                high=fmaxf(high,p.y-support.point.y);
            }
            for (int k=0; k<4; ++k) {
                if (weights[k]>.9f) gapMax=fmaxf(gapMax,gaps[k]);
                float v[3];
                if (f && weights[k]>.9f && lastWeights[k]>.9f) {
                    memcpy(v,base+lastIndex[k]*src.dataStride,sizeof(v));
                    simd_float3 p=pos+simd_act(heading,(simd_float3){v[0],v[1],v[2]}*_actor[a].node.simdScale.x);
                    slipMax=fmaxf(slipMax,simd_distance(p.xz,lastPoint[k].xz));
                }
                memcpy(v,base+lowest[k]*src.dataStride,sizeof(v));
                lastIndex[k]=lowest[k];
                lastPoint[k]=pos+simd_act(heading,(simd_float3){v[0],v[1],v[2]}*_actor[a].node.simdScale.x);
            }
            lastWeights=weights;
        }
        printf("%s %s %s lowest %.3f mm frame %d region %d max-locked-gap %.3f mm max-locked-slip %.3f mm highest %.3f mm\n",
               courses[c],a?"female":"male",direction?"down":"up",low*1000,worst,worstRegion,
               gapMax*1000,slipMax*1000,high*1000);
        if (low<-.005f) passed=NO;
    }
    return passed;
}
- (void)showInteractive:(NSUInteger)index frame:(NSUInteger)frame position:(simd_float3)position yaw:(float)yaw course:(const char *)course {
    [self showSteered:index frame:frame neighbor:index neighborFrame:0 weight:0 position:position yaw:yaw course:course];
}
- (void)showSteered:(NSUInteger)index frame:(NSUInteger)frame neighbor:(NSUInteger)neighbor neighborFrame:(NSUInteger)neighborFrame weight:(float)weight position:(simd_float3)position yaw:(float)yaw course:(const char *)course {
    _stage.root.simdPosition=position;
    _stage.root.simdOrientation=simd_quaternion(yaw,(simd_float3){0,1,0});
    HReviewClip *blend=weight>0.001f ? _clips[neighbor] : nil;
    for (int i=0; i<2; ++i) {
        SkeletalLocalCharacter *actor=_actor[i];
        actor.node.hidden=_solo!=i+1;
        if (actor.node.hidden) continue;
        [ _motion[i] setInteractivePosition:position yaw:yaw scale:actor.node.simdScale.x course:course];
        // Frames past the endpoint are repeated review cycles. The endpoint
        // itself is the one-shot's final posed sample.
        BOOL exact=frame<=_clips[index].ticks;
        HCheck([_motion[i] sample:_clips[index] frame:frame blend:blend blendFrame:neighborFrame weight:weight planting:YES exact:exact]);
        SkeletalMotionRequest request={.semantic=@"idle",.clock=SkeletalMotionClockTime,.ground=YES,.resting=YES};
        HCheck([actor applyRequest:request deltaTime:1./Hz]);
        actor.node.simdPosition=(simd_float3){0};
    }
    [_stage followYaw:_yaw pitch:_pitch distance:_distance];
}
- (void)resetAngle:(float)angle {
    _yaw=angle;
    _pitch=.12;
    _distance=4.7;
    _right=(simd_float3){cosf(angle),0,-sinf(angle)};
}
- (void)show:(NSUInteger)index frame:(NSUInteger)frame check:(BOOL)check {
    HReviewClip *clip=_clips[index];
    simd_float3 path=Travel(clip,frame);
    float center=_solo ? _scale[_solo-1] : .5f*(_scale[0]+_scale[1]);
    _stage.root.simdPosition=path*center;
    for (int i=0; i<2; ++i) {
        SkeletalLocalCharacter *actor=_actor[i];
        HClipMotion *motion=_motion[i];
        actor.node.hidden=_solo && _solo!=i+1;
        if (actor.node.hidden) continue;
        HCheck([motion sample:clip frame:frame planting:_planting]);
        SkeletalMotionRequest request={.semantic=@"idle",.clock=SkeletalMotionClockTime,.ground=YES,.resting=YES};
        HCheck([actor applyRequest:request deltaTime:1./Hz]);
        NSDictionary *receipt=actor.animationReceipt;
        float support=[receipt[@"supportY"] floatValue]*actor.node.simdScale.x;
        simd_float3 pos=path*(_scale[i]-center);
        if (!_solo) pos+=_right*(i?.86f:-.86f);
        // Raw and IK share the same root path. The whole-actor vertical
        // alignment is only available for the legacy preview.
        pos.y=(_planting || _sourceHeight) ? 0 : -support;
        actor.node.simdPosition=pos;
        if (check) {
            HCheck([motion.rig validWorldPose:motion.worldPose] && receipt[@"worldPose"]==motion.worldPose);
            HCheck(![receipt[@"transitioning"] boolValue] && !actor.node.hidden);
            SCNGeometrySource *src=[actor.node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
            HCheck(src.vectorCount && src.floatComponents && src.bytesPerComponent==sizeof(float));
            HCheck(src.vectorCount==_regions[i].length);
            const uint8_t *region=_regions[i].bytes;
            float height[4]={INFINITY,INFINITY,INFINITY,INFINITY}, forward[4]={0};
            NSUInteger lowest[4]={0};
            float low=INFINITY;
            const uint8_t *vertices=(const uint8_t *)src.data.bytes+src.dataOffset;
            for (NSUInteger j=0; j<src.vectorCount; ++j) {
                float v[3];
                memcpy(v,vertices+src.dataStride*j,sizeof(v));
                HCheck(isfinite(v[0]) && isfinite(v[1]) && isfinite(v[2]));
                low=fminf(low,v[1]);
                int patch=region[j]-1;
                if (patch>=0 && v[1]<height[patch]) {
                    height[patch]=v[1];
                    forward[patch]=v[2];
                    lowest[patch]=j;
                }
            }
            HCheck(fabsf(low*actor.node.simdScale.x-support)<.0001f);
            simd_float3 points[MaxJoints];
            HCheck([actor copyPosedJointPositions:points capacity:MaxJoints]);
            printf("%lu,%lu,%d,%.6f",index,frame,i,support);
            for (NSString *joint in @[@"Hips",@"Head",@"LeftHand",@"RightHand",@"LeftFoot",@"RightFoot",
                                     @"LeftToeBase",@"RightToeBase"]) {
                NSUInteger j=[motion.rig.names indexOfObject:joint];
                HCheck(j!=NSNotFound);
                simd_float3 p=points[j]+path*_scale[i];
                printf(",%.6f,%.6f,%.6f",p.x,p.y+pos.y,p.z);
            }
            for (int j=0; j<4; ++j) {
                HCheck(isfinite(height[j]));
                printf(",%.6f,%.6f",height[j]*actor.node.simdScale.y+pos.y,forward[j]*actor.node.simdScale.z+path.z*_scale[i]);
            }
            // Follow the same skinned point through each interval. Subtracting
            // successive minima would count a heel-to-toe roll as shoe slip.
            for (int j=0; j<4; ++j) {
                simd_float2 travel=path.xz*_scale[i], scale=actor.node.simdScale.xz;
                float v[3], distance=0;
                if (frame) {
                    memcpy(v,vertices+src.dataStride*_contactIndex[i][j],sizeof(v));
                    simd_float2 next=travel+scale*(simd_float2){v[0],v[2]};
                    distance=simd_distance(next,_contactXZ[i][j]);
                }
                _contactIndex[i][j]=lowest[j];
                memcpy(v,vertices+src.dataStride*lowest[j],sizeof(v));
                _contactXZ[i][j]=travel+scale*(simd_float2){v[0],v[2]};
                printf(",%.6f",distance);
            }
            // The orthogonal coordinate and camera centre let a review
            // project the same measured points into any recorded view.
            for (int j=0; j<4; ++j) printf(",%.6f",_contactXZ[i][j].x);
            printf(",%.6f,%.6f",path.x*center,path.z*center);
            for (NSString *joint in @[@"LeftLeg",@"RightLeg"]) {
                NSUInteger j=[motion.rig.names indexOfObject:joint];
                HCheck(j!=NSNotFound);
                simd_float3 p=points[j]+path*_scale[i];
                printf(",%.6f,%.6f,%.6f",p.x,p.y+pos.y,p.z);
            }
            if (_planting) {
                simd_float4 w=motion.weights;
                printf(",%.5f,%.5f,%.5f,%.5f",w.x,w.y,w.z,w.w);
            }
            printf("\n");
            if (_planting && frame+1==clip.duration) {
                // Compare continuous playback to a backward seek, a skipped
                // interval and an off/on toggle, including any loop travel.
                NSData *end=motion.worldPose;
                simd_float4 weights=motion.weights;
                HCheck([motion sample:clip frame:0 planting:YES]);
                HCheck([motion sample:clip frame:frame planting:YES]);
                HCheck([end isEqualToData:motion.worldPose] && simd_equal(weights,motion.weights));
                HCheck([motion sample:clip frame:frame planting:NO]);
                HCheck(simd_equal(motion.weights,(simd_float4){0}));
                HCheck([motion sample:clip frame:frame planting:YES]);
                HCheck([end isEqualToData:motion.worldPose] && simd_equal(weights,motion.weights));
            }
        }
    }
    [_stage followYaw:_yaw pitch:_pitch distance:_distance];
    // Narrow the field for a pair of full-body subjects. Leave room for a
    // leading shoe and outstretched fist on the near side of the floor.
    _stage.camera.camera.fieldOfView=31;
    _stage.camera.simdPosition-= (simd_float3){0,.08f,0};
}
@end

// MARK: - Recording

static int Evaluate(HClipScene *scene, NSURL *out) {
    CGSize size={1440,900};
    SCNRenderer *renderer=nil;
    NativeSceneMovie *movie=nil;
    if (out) {
        renderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];
        renderer.scene=scene.stage.scene;
        renderer.pointOfView=scene.stage.camera;
        movie=[[NativeSceneMovie alloc] initWithURL:out size:size framesPerSecond:Hz];
        if (!movie || !renderer.device) return 1;
    } else {
        [scene prepareChecks];
        printf("clip,frame,actor,support,hx,hy,hz,headx,heady,headz,lwx,lwy,lwz,rwx,rwy,rwz,"
             "lax,lay,laz,rax,ray,raz,ltx,lty,ltz,rtx,rty,rtz,"
             "lHeelY,lHeelZ,lToeY,lToeZ,rHeelY,rHeelZ,rToeY,rToeZ,"
             "lHeelStep,lToeStep,rHeelStep,rToeStep,lHeelX,lToeX,rHeelX,rToeX,"
             "focusX,focusZ,lkx,lky,lkz,rkx,rky,rkz%s\n",
             scene.planting?",lAnkleWeight,lToeWeight,rAnkleWeight,rToeWeight":"");
    }
    NSUInteger total=0;
    for (NSUInteger i=0; i<scene.clips.count; ++i) {
        HReviewClip *clip=scene.clips[i];
        fprintf(stderr,"%lu  %s  %lu frames\n",i+1,clip.name.UTF8String,clip.duration);
        for (NSUInteger frame=0; frame<clip.duration; ++frame) @autoreleasepool {
            [scene show:i frame:frame check:!movie];
            if (movie) {
                NSImage *image=[renderer snapshotAtTime:(double)total/Hz withSize:size
                    antialiasingMode:SCNAntialiasingModeMultisampling2X];
                if (!image || ![movie appendImage:image]) return 1;
            }
            ++total;
        }
    }
    if (movie && (movie.frameCount!=total || ![movie finish])) return 1;
    return total!=scene.duration;
}

// MARK: - Interactive inspection

@interface HClipView : SCNView
- (void)start:(HClipScene *)scene;
@end

@implementation HClipView {
    HClipScene *_review;
    NSUInteger _index;
    double _frame, _last, _speed;
    BOOL _paused, _loop;
    float _initialAngle;
}
- (BOOL)acceptsFirstResponder { return YES; }
- (void)start:(HClipScene *)scene {
    _review=scene;
    _initialAngle=scene.yaw;
    _speed=1;
    self.scene=scene.stage.scene;
    self.pointOfView=scene.stage.camera;
    self.preferredFramesPerSecond=Hz;
    self.allowsCameraControl=NO;
    [self refresh];
    [NSTimer scheduledTimerWithTimeInterval:1./Hz target:self selector:@selector(advance:) userInfo:nil repeats:YES];
}
- (void)refresh {
    [_review show:_index frame:(NSUInteger)_frame check:NO];
    HReviewClip *clip=_review.clips[_index];
    self.window.title=[NSString stringWithFormat:@"%lu  %@  ·  %@  ·  %@%@  ·  %@   |   Space pause  ← → step  L loop  S speed  Tab officer  V view",
        _index+1,clip.name,
        _paused ? [NSString stringWithFormat:@"Frame %lu",(NSUInteger)_frame+1] : (_speed==1 ? @"1×" : @"¼×"),
        @[@"Both",@"Male",@"Female"][_review.solo],_loop?@"  ·  Loop":@"",clip.limits.speed>0 ?
        (_review.planting?@"I  IK on":@"I  IK off") : (_review.sourceHeight?@"G Source Y":@"G Floor")];
    [self setNeedsDisplay:YES];
}
- (void)advance:(NSTimer *)timer {
    double now=CACurrentMediaTime(), elapsed=_last ? now-_last : 0;
    _last=now;
    if (_paused || !(self.window.occlusionState & NSWindowOcclusionStateVisible)) return;
    NSUInteger previous=(NSUInteger)_frame;
    _frame+=fmin(elapsed,.1)*Hz*_speed;
    if (_frame>=_review.clips[_index].duration) {
        _frame-=_review.clips[_index].duration;
        if (!_loop) _index=(_index+1)%_review.clips.count;
        _frame=fmod(_frame,_review.clips[_index].duration);
        [self refresh];
    } else if (previous!=(NSUInteger)_frame) {
        [_review show:_index frame:(NSUInteger)_frame check:NO];
        [self setNeedsDisplay:YES];
    }
}
- (void)keyDown:(NSEvent *)event {
    NSInteger number=event.charactersIgnoringModifiers.integerValue;
    if (number>=1 && number<=_review.clips.count) {
        _index=number-1;
        _frame=0;
    } else switch (event.keyCode) {
        case 49: _paused=!_paused; break;
        case 37: _loop=!_loop; break;
        case 1: _speed=_speed==1?.25:1; break;
        case 48: _review.solo=(_review.solo+1)%3; break;
        case 123: case 124: {
            _paused=YES;
            NSUInteger duration=_review.clips[_index].duration;
            _frame=((NSUInteger)_frame+duration+(event.keyCode==123?-1:1))%duration;
            break;
        }
        case 34: // I
            if (_review.clips[_index].limits.speed>0) _review.planting=!_review.planting;
            break;
        case 5: if (!_review.clips[_index].limits.speed) _review.sourceHeight=!_review.sourceHeight; break;
        case 9: {
            float angle=fmodf(_review.yaw+2*M_PI,2*M_PI);
            float next=0;
            if (angle<.67f) next=.68f;
            else if (angle<M_PI_2-.01f) next=M_PI_2;
            else if (angle<M_PI-.01f) next=M_PI;
            [_review resetAngle:next];
            break;
        }
        case 15: [_review resetAngle:_initialAngle]; _frame=0; break;
        case 53: [self.window performClose:nil]; return;
        default: return;
    }
    [self refresh];
}
- (void)mouseDragged:(NSEvent *)event {
    _review.yaw=remainderf(_review.yaw-event.deltaX*.008,2*M_PI);
    _review.pitch=fmin(1.48,fmax(.01,_review.pitch+event.deltaY*.008));
    [self refresh];
}
- (void)scrollWheel:(NSEvent *)event {
    _review.distance=fmin(10,fmax(1.2,_review.distance-event.scrollingDeltaY*.035));
    [self refresh];
}
@end

// MARK: - Interactive NBA patrol

// Index order matches NBA_PLAY in tools/animation/ant/preview.py. Directions
// are travel angles after the entry heading is removed, not the clip names.
enum { GroundCount = 13, GroundIdle = 8 };
static const char *GroundNames[GroundCount] = {
    "mg_defupright0walkfast",
    "mg_defupright315walkfast",
    "mg_defupright270walkfast",
    "mg_defupright225walkfast",
    "mg_defupright180walkfast",
    "mg_defuprightm135walkfast",
    "mg_defuprightm90walkfast",
    "mg_defuprightm45walkfast",
    "mg_defuprightidle",
    "mg_defuprightpivot90l",
    "mg_defuprightpivot90r",
    "mg_defuprightpivot180l",
    "mg_defuprightpivot180r",
};
static const LocomotionSteerClip GroundMoves[GroundCount] = {
    {0, 0, 1, 0},
    {(float)M_PI / 4, 0, 1, 0},
    {(float)M_PI / 2, 0, 1, 0},
    {3 * (float)M_PI / 4, 0, 1, 0},
    {(float)M_PI, 0, 1, 0},
    {-3 * (float)M_PI / 4, 0, 1, 0},
    {-(float)M_PI / 2, 0, 1, 0},
    {-(float)M_PI / 4, 0, 1, 0},
    {0, 0, 1, 1},
    {0, (float)M_PI / 2, 0, 0},
    {0, -(float)M_PI / 2, 0, 0},
    {0, (float)M_PI, 0, 0},
    {0, -(float)M_PI, 0, 0},
};

static NSUInteger SteeredFrame(const LocomotionSteer *steer, HReviewClip *clip) {
    float scaled=steer->phase*(float)clip.ticks;
    if (steer->held) {
        long frame=lroundf(scaled);
        if (frame<0) frame=0;
        if (frame>(long)clip.ticks) frame=(long)clip.ticks;
        return (NSUInteger)frame;
    }
    return clip.ticks ? (NSUInteger)floorf(scaled)%clip.ticks : 0;
}

static simd_float3 TravelStep(HReviewClip *clip, NSUInteger frame, BOOL held) {
    if (held && frame==clip.ticks) return (simd_float3){0};
    return Travel(clip,frame+1)-Travel(clip,frame);
}

static BOOL InteractiveGround(HClipScene *scene) {
    if (!scene.planting || scene.clips.count!=GroundCount) return NO;
    for (NSUInteger i=0; i<GroundCount; ++i)
        if (![scene.clips[i].name isEqualToString:@(GroundNames[i])]) return NO;
    return YES;
}

static const char *PlayCourses[] = {"patrol","stairs","ramp","platforms"};
@interface HClipRunView : SCNView
- (void)start:(HClipScene *)scene;
@end
@implementation HClipRunView {
    HClipScene *_review;
    BOOL _held[128], _female;
    int _course;
    simd_float2 _position;
    LocomotionSteer _steer;
    double _last, _accumulator;
}
- (BOOL)acceptsFirstResponder { return YES; }
- (void)start:(HClipScene *)scene {
    _review=scene;
    _review.solo=1;
    _review.yaw=-M_PI_2;
    _review.pitch=.21;
    _review.distance=3.8;
    self.scene=scene.stage.scene;
    self.pointOfView=scene.stage.camera;
    self.allowsCameraControl=NO;
    self.preferredFramesPerSecond=Hz;
    [self resetCourse];
    [NSTimer scheduledTimerWithTimeInterval:1./Hz target:self selector:@selector(advance:) userInfo:nil repeats:YES];
}
- (void)resetCourse {
    [_review.stage prepareCourse:PlayCourses[_course]];
    [_review resetInteractive];
    _position=(simd_float2){-4,0};
    _steer=(LocomotionSteer){.heading=M_PI_2,.clip=GroundIdle,.neighbor=GroundIdle};
    _last=0;
    _accumulator=0;
    self.window.title=[NSString stringWithFormat:@"NBA Live 08  ·  %s  ·  %@  |  WASD steer  ·  Drag orbit  ·  Scroll zoom  ·  1–4 course  ·  Tab officer  ·  R reset",
                       PlayCourses[_course],_female?@"Female":@"Male"];
    [self tick];
}
- (void)tick {
    float right=(_held[2]||_held[124])-(_held[0]||_held[123]);
    float forward=(_held[13]||_held[126])-(_held[1]||_held[125]);
    // Camera yaw is the orbit. Stick X/Z is the world direction of travel.
    simd_float2 stick={right*cosf(_review.yaw)-forward*sinf(_review.yaw),
                       -right*sinf(_review.yaw)-forward*cosf(_review.yaw)};
    HReviewClip *current=_review.clips[_steer.clip];
    LocomotionSteerAdvance(&_steer,GroundMoves,GroundCount,GroundIdle,stick.x,stick.y,1.f/Hz,(float)current.ticks/Hz);
    HReviewClip *clip=_review.clips[_steer.clip];
    HReviewClip *neighbor=_review.clips[_steer.neighbor];
    NSUInteger frame=SteeredFrame(&_steer,clip);
    NSUInteger neighborFrame=SteeredFrame(&_steer,neighbor);
    simd_float3 delta=TravelStep(clip,frame,_steer.held);
    if (_steer.weight>0.001f)
        delta=simd_mix(delta,TravelStep(neighbor,neighborFrame,_steer.held),_steer.weight);
    delta*=_steer.speed;
    simd_float3 world=simd_act(simd_quaternion(_steer.heading,(simd_float3){0,1,0}),delta)*[_review rootScale];
    _position=simd_clamp(_position+world.xz,(simd_float2){-24.6,-24.6},(simd_float2){24.6,24.6});
    simd_float3 pos={_position.x,LocomotionReviewRootHeight(PlayCourses[_course],_position),_position.y};
    [_review showSteered:_steer.clip frame:frame neighbor:_steer.neighbor neighborFrame:neighborFrame weight:_steer.weight position:pos yaw:_steer.heading course:PlayCourses[_course]];
}
- (void)advance:(NSTimer *)timer {
    (void)timer;
    double now=CACurrentMediaTime(), elapsed=_last?fmin(.05,now-_last):0;
    _last=now;
    if (!self.window.isKeyWindow) memset(_held,0,sizeof(_held));
    if (!(self.window.occlusionState & NSWindowOcclusionStateVisible)) return;
    _accumulator+=elapsed;
    while (_accumulator>=1./Hz) { [self tick]; _accumulator-=1./Hz; }
    [self setNeedsDisplay:YES];
}
- (void)keyDown:(NSEvent *)event {
    if (event.isARepeat) return;
    unsigned key=event.keyCode;
    if (key<128) _held[key]=YES;
    switch (key) {
        case 18: case 19: case 20: case 21: _course=key-18; [self resetCourse]; break;
        case 48: _female=!_female; _review.solo=_female?2:1; [self resetCourse]; break;
        case 15: [self resetCourse]; break;
        case 53: [self.window performClose:nil]; break;
    }
}
- (void)keyUp:(NSEvent *)event { if (event.keyCode<128) _held[event.keyCode]=NO; }
- (void)mouseDragged:(NSEvent *)event {
    _review.yaw=remainderf(_review.yaw-event.deltaX*.008,2*M_PI);
    _review.pitch=fmin(1.48,fmax(.01,_review.pitch+event.deltaY*.008));
}
- (void)scrollWheel:(NSEvent *)event {
    _review.distance=fmin(10,fmax(1.2,_review.distance-event.scrollingDeltaY*.035));
}
@end

@interface HClipApplication : NSObject <NSApplicationDelegate>
@end
@implementation HClipApplication
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app { return YES; }
@end

int main(int argc, const char **argv) { @autoreleasepool {
    BOOL sourceHeight=argc>2 && !strcmp(argv[argc-1],"--source-height");
    if (sourceHeight) --argc;
    BOOL interactive=argc==3 && !strcmp(argv[2],"--play");
    BOOL interactiveCheck=argc==3 && !strcmp(argv[2],"--play-check");
    BOOL check=argc==3 && !strcmp(argv[2],"--check");
    BOOL record=argc==4 && !strcmp(argv[2],"--movie");
    if (argc!=2 && !check && !record && !interactive && !interactiveCheck) return 2;
    FSSetGame(@"HarborDistrict");
    if (!check) [NSApplication sharedApplication];
    float angle=!strcmp(argv[1],"side")?M_PI_2:!strcmp(argv[1],"rear")?M_PI:!strcmp(argv[1],"front")?0:.68;
    HClipScene *scene=[[HClipScene alloc] initWithAngle:angle];
    if (!scene) { fprintf(stderr,"Cannot read the motion stream or bind the patrol rigs\n"); return 1; }
    if ((interactive || interactiveCheck) && !InteractiveGround(scene)) {
        fprintf(stderr,"Interactive NBA ground stream does not match the directional set\n");
        return 2;
    }
    if (interactiveCheck) return [scene checkInteractive] ? 0 : 1;
    scene.sourceHeight=sourceHeight || scene.planting;
    if (check || record) return Evaluate(scene,record?[NSURL fileURLWithPath:@(argv[3])]:nil);
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    HClipApplication *delegate=[HClipApplication new];
    NSApp.delegate=delegate;
    NSRect rect=NSMakeRect(0,0,1120,700);
    NSWindow *window=[[NSWindow alloc] initWithContentRect:rect styleMask:NSWindowStyleMaskTitled |
        NSWindowStyleMaskClosable | NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed=NO;
    SCNView *view=interactive ? [[HClipRunView alloc] initWithFrame:rect options:nil] :
                               [[HClipView alloc] initWithFrame:rect options:nil];
    window.contentView=view;
    if (interactive) [(HClipRunView *)view start:scene]; else [(HClipView *)view start:scene];
    [window center];
    [window makeKeyAndOrderFront:nil];
    [window makeFirstResponder:view];
    [NSApp activateIgnoringOtherApps:YES];
    [NSApp run];
    return 0;
} }
