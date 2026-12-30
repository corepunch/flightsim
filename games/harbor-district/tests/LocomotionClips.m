#import "Checks.h"
#import "Shared.h"
#import "../cgame/HCharacterVisual.h"
#import "SkeletalLocalCharacterPack.h"
#import "../../../plugins/locomotion/review/LocomotionReview.h"
#import "../../../tools/review/NativeSceneMovie.h"

// MARK: - Offline motion stream

// LCP1 is a little-endian pipe from tools/animation/ant/preview.py. Each
// 60 Hz frame holds planar travel, hip displacement and XYZW snorm16
// changes from a common T pose. Both actors share these immutable samples.
enum { MaxJoints = 96, MaxClips = 9, Hz = 60 };
typedef struct { float x, z, hip[3]; } Root;
_Static_assert(sizeof(Root) == 20 && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__, "Unsupported frame layout");

static NSString *ReadLabel(void) {
    int length = fgetc(stdin);
    char bytes[128];
    if (length < 1 || length >= sizeof(bytes) || fread(bytes,1,length,stdin) != length ||
        memchr(bytes,0,length)) return nil;
    return [[NSString alloc] initWithBytes:bytes length:length encoding:NSASCIIStringEncoding];
}

@interface HReviewClip : NSObject
@property(nonatomic,readonly) NSString *name;
@property(nonatomic,readonly) NSUInteger ticks, duration;
@property(nonatomic,readonly) NSData *frames;
@property(nonatomic,readonly) NSUInteger stride;
- (BOOL)mapRig:(NSArray<NSString *> *)names to:(int8_t *)mapping;
@end

@implementation HReviewClip {
    NSDictionary<NSString *, NSNumber *> *_slots;
}
- (instancetype)init {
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
@end

// MARK: - Target bind and pose

static simd_double4x4 Matrix(NSData *data, NSUInteger index) {
    simd_double4x4 matrix;
    memcpy(&matrix,(const uint8_t *)data.bytes+index*sizeof(matrix),sizeof(matrix));
    return matrix;
}

@interface HClipMotion : NSObject <SkeletalLocalGroundMotion>
@property(nonatomic,readonly) double legLength;
@property(nonatomic,readonly) NSData *worldPose;
@property(nonatomic,readonly) SkeletalOffsetRig *rig;
- (BOOL)sample:(HReviewClip *)clip tick:(NSUInteger)tick;
@end

@implementation HClipMotion {
    HReviewClip *_mapped;
    int8_t _parent[MaxJoints], _channel[MaxJoints];
    NSUInteger _tick;
    double _phase;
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
- (BOOL)sample:(HReviewClip *)clip tick:(NSUInteger)tick {
    if (clip==_mapped && tick==_tick) return YES;
    if (clip!=_mapped) {
        if (![clip mapRig:_rig.names to:_channel]) return NO;
        _mapped=clip;
    }
    _tick=tick;
    _phase=(double)tick/clip.ticks;
    const uint8_t *frame=(const uint8_t *)clip.frames.bytes+tick*clip.stride;
    Root root;
    memcpy(&root,frame,sizeof(root));
    const int16_t *rotations=(const int16_t *)(frame+sizeof(root));
    NSData *bind=_rig.bindWorld;
    NSMutableData *pose=[NSMutableData dataWithLength:bind.length];
    simd_quatd change[MaxJoints];
    for (NSUInteger i=0; i<_rig.names.count; ++i) {
        int p=_parent[i];
        if (_channel[i]>=0) {
            const int16_t *q=rotations+4*_channel[i];
            change[i]=simd_normalize(simd_quaternion((simd_double4){q[0],q[1],q[2],q[3]}));
        } else {
            // Terminal joints and untracked tips follow their actual parent.
            change[i]=change[p];
        }
        simd_double4x4 initial=Matrix(bind,i);
        simd_double4x4 world=simd_mul(simd_matrix4x4(change[i]),initial);
        simd_double3 point=initial.columns[3].xyz;
        if (p>=0) {
            simd_double3 offset=point-Matrix(bind,p).columns[3].xyz;
            point=Matrix(pose,p).columns[3].xyz+simd_act(change[p],offset);
        } else {
            point+=_legLength*(simd_double3){root.hip[0],root.hip[1],root.hip[2]};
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
@property(nonatomic) BOOL sourceHeight;
- (instancetype)initWithAngle:(float)angle;
- (void)resetAngle:(float)angle;
- (void)prepareChecks;
- (void)show:(NSUInteger)index frame:(NSUInteger)frame check:(BOOL)check;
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
    if (fread(tag,1,4,stdin)!=4 || memcmp(tag,"LCP1",4)) return nil;
    int count=fgetc(stdin);
    if (count<1 || count>MaxClips) return nil;
    NSMutableArray *clips=[NSMutableArray arrayWithCapacity:count];
    for (int i=0; i<count; ++i) {
        HReviewClip *clip=[HReviewClip new];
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
        if (!_actor[i].node) return nil;
        _scale[i]=_motion[i].legLength*_actor[i].node.simdScale.x;
        [_stage.root addChildNode:_actor[i].node];
    }
    return self;
}
- (void)prepareChecks {
    for (int i=0; i<2; ++i) _regions[i]=SoleRegions(_actor[i]);
}
- (void)resetAngle:(float)angle {
    _yaw=angle;
    _pitch=.12;
    _distance=4.7;
    _right=(simd_float3){cosf(angle),0,-sinf(angle)};
}
- (void)show:(NSUInteger)index frame:(NSUInteger)frame check:(BOOL)check {
    HReviewClip *clip=_clips[index];
    NSUInteger tick=frame%clip.ticks, cycle=frame/clip.ticks;
    Root root, end;
    const uint8_t *bytes=clip.frames.bytes;
    memcpy(&root,bytes+tick*clip.stride,sizeof(root));
    memcpy(&end,bytes+clip.ticks*clip.stride,sizeof(end));
    simd_float3 path={root.x+cycle*end.x,0,root.z+cycle*end.z};
    float center=_solo ? _scale[_solo-1] : .5f*(_scale[0]+_scale[1]);
    _stage.root.simdPosition=path*center;
    for (int i=0; i<2; ++i) {
        SkeletalLocalCharacter *actor=_actor[i];
        HClipMotion *motion=_motion[i];
        actor.node.hidden=_solo && _solo!=i+1;
        if (actor.node.hidden) continue;
        HCheck([motion sample:clip tick:tick]);
        SkeletalMotionRequest request={.semantic=@"idle",.clock=SkeletalMotionClockTime,.ground=YES,.resting=YES};
        HCheck([actor applyRequest:request deltaTime:1./Hz]);
        NSDictionary *receipt=actor.animationReceipt;
        float support=[receipt[@"supportY"] floatValue]*actor.node.simdScale.x;
        simd_float3 pos=path*(_scale[i]-center);
        if (!_solo) pos+=_right*(i?.86f:-.86f);
        // Inspect the native vertical curve or translate the whole skinned
        // figure to the measured sole. Neither choice changes joint angles.
        pos.y=_sourceHeight ? 0 : -support;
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
            printf("\n");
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
        puts("clip,frame,actor,support,hx,hy,hz,headx,heady,headz,lwx,lwy,lwz,rwx,rwy,rwz,"
             "lax,lay,laz,rax,ray,raz,ltx,lty,ltz,rtx,rty,rtz,"
             "lHeelY,lHeelZ,lToeY,lToeZ,rHeelY,rHeelZ,rToeY,rToeZ,"
             "lHeelStep,lToeStep,rHeelStep,rToeStep");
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
    self.window.title=[NSString stringWithFormat:@"%lu  %@  ·  %@  ·  %@%@  ·  G %@   |   Space pause  ← → step  L loop  S speed  Tab officer  V view",
        _index+1,clip.name,
        _paused ? [NSString stringWithFormat:@"Frame %lu",(NSUInteger)_frame+1] : (_speed==1 ? @"1×" : @"¼×"),
        @[@"Both",@"Male",@"Female"][_review.solo],_loop?@"  ·  Loop":@"",_review.sourceHeight?@"Source Y":@"Floor"];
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
        case 5: _review.sourceHeight=!_review.sourceHeight; break;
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

@interface HClipApplication : NSObject <NSApplicationDelegate>
@end
@implementation HClipApplication
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app { return YES; }
@end

int main(int argc, const char **argv) { @autoreleasepool {
    BOOL sourceHeight=argc>2 && !strcmp(argv[argc-1],"--source-height");
    if (sourceHeight) --argc;
    BOOL check=argc==3 && !strcmp(argv[2],"--check");
    BOOL record=argc==4 && !strcmp(argv[2],"--movie");
    if (argc!=2 && !check && !record) return 2;
    FSSetGame(@"HarborDistrict");
    if (!check) [NSApplication sharedApplication];
    float angle=!strcmp(argv[1],"side")?M_PI_2:!strcmp(argv[1],"rear")?M_PI:!strcmp(argv[1],"front")?0:.68;
    HClipScene *scene=[[HClipScene alloc] initWithAngle:angle];
    if (!scene) { fprintf(stderr,"Cannot read the motion stream or bind the patrol rigs\n"); return 1; }
    scene.sourceHeight=sourceHeight;
    if (check || record) return Evaluate(scene,record?[NSURL fileURLWithPath:@(argv[3])]:nil);
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    HClipApplication *delegate=[HClipApplication new];
    NSApp.delegate=delegate;
    NSRect rect=NSMakeRect(0,0,1120,700);
    NSWindow *window=[[NSWindow alloc] initWithContentRect:rect styleMask:NSWindowStyleMaskTitled |
        NSWindowStyleMaskClosable | NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed=NO;
    HClipView *view=[[HClipView alloc] initWithFrame:rect options:nil];
    window.contentView=view;
    [view start:scene];
    [window center];
    [window makeKeyAndOrderFront:nil];
    [window makeFirstResponder:view];
    [NSApp activateIgnoringOtherApps:YES];
    [NSApp run];
    return 0;
} }
