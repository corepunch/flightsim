#import "SkeletalLocalCharacterPack.h"
#import <CommonCrypto/CommonDigest.h>

// MARK: - Shared takes

@interface SkeletalGroundClips ()
- (const LocomotionGroundSet *)set;
@end

@implementation SkeletalGroundClips {
    NSData *_data;
    LocomotionClipBank _bank;
    LocomotionGroundSet _set;
}
- (instancetype)initWithURL:(NSURL *)url SHA256:(NSString *)checksum {
    if (!(self = [super init])) return nil;
    _data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL];
    if (!_data.length) return nil;
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(_data.bytes, (CC_LONG)_data.length, hash);
    NSMutableString *digest = [NSMutableString stringWithCapacity:2*sizeof(hash)];
    for (size_t i = 0; i < sizeof(hash); ++i) [digest appendFormat:@"%02x", hash[i]];
    if (![digest isEqual:checksum]) return nil;
    if (!LocomotionClipBankRead(&_bank, _data.bytes, _data.length) || !LocomotionGroundBind(&_set, &_bank)) return nil;
    return self;
}
- (const LocomotionGroundSet *)set { return &_set; }
@end

// MARK: - Actor motion

static simd_double4x4 Matrix(NSData *data, NSUInteger index) {
    simd_double4x4 matrix;
    memcpy(&matrix, (const uint8_t *)data.bytes + index*sizeof(matrix), sizeof(matrix));
    return matrix;
}

static simd_float3 Origin(NSData *data, NSUInteger index) {
    return __builtin_convertvector(Matrix(data, index).columns[3].xyz, simd_float3);
}

@implementation SkeletalGroundClipMotion {
    SkeletalGroundClips *_clips;
    SkeletalOffsetRig *_rig;
    NSData *_pose;
    LocomotionGround _ground;
    LocomotionPlantState _plant;
    LocomotionPlantLeg _legs[2];
    simd_quatf _change[LocomotionClipJoints], _carried[LocomotionClipJoints];
    simd_float3 _hips;
    float _floorY, _legLength;
    NSInteger _footContacts;
    int8_t _parent[LocomotionClipJoints], _channel[LocomotionClipJoints], _chain[2][4];
    BOOL _trunk[LocomotionClipJoints], _calibrated;
}
- (instancetype)initWithClips:(SkeletalGroundClips *)clips {
    if ((self = [super init])) _clips = clips;
    return self;
}
- (BOOL)coversRun { return YES; }

- (BOOL)bindRig:(SkeletalOffsetRig *)rig basis:(simd_double4x4)basis support:(SkeletalBindSupport)support {
    // The takes are changes from a shared bind pose in scene metres.
    const NSUInteger count = rig.names.count;
    if (!_clips || !simd_equal(basis, matrix_identity_double4x4) || !count || count > LocomotionClipJoints) return NO;
    const LocomotionClip *clip = &_clips.set->bank->clips[0];
    _rig = rig;
    _floorY = support.floorY;
    for (NSUInteger i = 0; i < count; ++i) {
        const NSInteger parent = rig.parents[i].integerValue;
        if (parent < -1 || parent >= (NSInteger)i || (parent < 0) != !i) return NO;
        _parent[i] = (int8_t)parent;
        _channel[i] = (int8_t)LocomotionClipChannel(clip, rig.names[i].UTF8String);
    }
    if (![rig.names[0] isEqual:@"Hips"] || _channel[0] < 0) return NO;
    for (int i = 0; i < 2; ++i) {
        int parent = 0, k = 0;
        for (NSString *part in @[@"UpLeg", @"Leg", @"Foot", @"ToeBase"]) {
            const NSUInteger joint = [rig.names indexOfObject:[i ? @"Right" : @"Left" stringByAppendingString:part]];
            if (joint == NSNotFound || _parent[joint] != parent || _channel[joint] < 0) return NO;
            _chain[i][k++] = (int8_t)(parent = (int)joint);
        }
    }
    // Everything above the pelvis leans. The legs keep their footing.
    for (NSUInteger i = 1; i < count; ++i)
        _trunk[i] = i != _chain[0][0] && i != _chain[1][0] && (!_parent[i] || _trunk[_parent[i]]);
    return YES;
}

- (BOOL)bindSkin:(NSData *)positions support:(void (^)(NSUInteger, SkeletalSupportVisit))support {
    const float *vertices = positions.bytes;
    const NSUInteger count = positions.length/(3*sizeof(float));
    simd_float3 joints[2][5];
    for (int i = 0; i < 2; ++i) {
        joints[i][0] = Origin(_rig.bindWorld, 0);
        for (int k = 0; k < 4; ++k) joints[i][k+1] = Origin(_rig.bindWorld, _chain[i][k]);
    }
    _legLength = 0;
    for (int i = 0; i < 2; ++i) {
        const simd_float3 *p = joints[i], ankle = p[3], other = joints[1-i][3];
        NSMutableData *sole = [NSMutableData data];
        support(_chain[i][3], ^(uint16_t vertex, float weight) {
            if (vertex >= count) return;
            const float *v = vertices + 3*vertex;
            const simd_float3 point = {v[0], v[1], v[2]};
            if (point.y >= ankle.y || simd_distance_squared(point, ankle) > simd_distance_squared(point, other)) return;
            const simd_float4 sample = simd_make_float4(point - ankle, weight);
            [sole appendBytes:&sample length:sizeof(sample)];
        });
        if (!LocomotionPlantCalibrate(&_legs[i], p[1]-p[0], p[2]-p[1], p[3]-p[2], p[4]-p[3],
                                      sole.bytes, (uint32_t)(sole.length/sizeof(simd_float4)))) return NO;
        _legLength += .5f*(_legs[i].upperLength + _legs[i].lowerLength);
    }
    _calibrated = YES;
    // The pack may present an initial pose before the first physical sample.
    return [self advanceSeconds:0 restarting:YES];
}

- (BOOL)advanceSeconds:(double)seconds restarting:(BOOL)restart {
    if (!_calibrated || !isfinite(simd_reduce_add(_position)) || !isfinite(_yaw + _speed + _turn)) return NO;
    if (restart) {
        _ground = (LocomotionGround){0};
        _plant = (LocomotionPlantState){0};
    }
    _footContacts = 0;
    if (seconds <= 0 && _plant.initialized) return YES;
    const LocomotionGroundSet *set = _clips.set;
    const float dt = (float)seconds;
    LocomotionGroundInput input = {.speed = _speed/_legLength, .yaw = _yaw, .turn = _turn, .dt = dt};
    LocomotionGroundAdvance(&_ground, set, &input);
    LocomotionGroundPose ground;
    simd_quatf rotations[LocomotionClipJoints];
    if (!LocomotionGroundSample(&_ground, set, &ground, rotations, LocomotionClipJoints)) return NO;
    const NSUInteger count = _rig.names.count;
    const BOOL carries = _plant.initialized;
    const float follow = 1 - expf(-20*dt);
    for (NSUInteger i = 0; i < count; ++i) {
        _change[i] = _channel[i] < 0 ? _change[_parent[i]] : rotations[_channel[i]];
        if (!_trunk[i] || _channel[i] < 0) continue;
        _change[i] = simd_mul(ground.lean, _change[i]);
        // Arms carry through a sudden stop. The legs already follow contacts.
        if (carries) _change[i] = simd_slerp(_carried[i], _change[i], follow);
        _carried[i] = _change[i];
    }
    // The pelvis takes half of the lean, so the waist does not crease.
    const simd_quatf level = simd_quaternion(0.f, 0.f, 0.f, 1.f);
    _change[0] = simd_mul(simd_slerp(level, ground.lean, .5f), _change[0]);
    // A pivoting body trails the resolved yaw until its feet have stepped round.
    const simd_quatf lag = simd_quaternion(_ground.lag, (simd_float3){0, 1, 0});
    for (NSUInteger i = 0; i < count; ++i) _change[i] = simd_mul(lag, _change[i]);
    const simd_float3 pelvis = Origin(_rig.bindWorld, 0);
    _hips = simd_act(lag, pelvis + _legLength*ground.hips) - pelvis;

    const simd_quatf facing = simd_quaternion(_yaw, (simd_float3){0, 1, 0}), local = simd_inverse(facing);
    LocomotionPlantInput contact = {.limits = ground.limits, .step = LocomotionPlantStepDefaults, .dt = dt, .pivot = ground.pivot,
        .floorY = _position.y, .grounded = true, .query = _supportQuery, .context = _supportContext};
    memcpy(contact.curves, ground.markers, sizeof(contact.curves));
    LocomotionPlantPose pose = {
        .hips = _position + simd_act(facing, pelvis + _hips - (simd_float3){0, _floorY, 0}),
        .pelvis = simd_mul(facing, _change[0]),
    };
    for (int i = 0; i < 2; ++i) {
        const int8_t *k = _chain[i];
        pose.legs[i] = (LocomotionPlantRotation){
            simd_mul(facing, _change[k[0]]), simd_mul(facing, _change[k[1]]),
            simd_mul(facing, _change[k[2]]), simd_mul(facing, _change[k[3]])};
    }
    const unsigned planted = self.plantedMask;
    if (!LocomotionPlantApply(&_plant, _legs, &contact, &pose)) return NO;
    _hips.y += _plant.hipsDelta - _floorY;
    for (int i = 0; i < 2; ++i) {
        const int8_t *k = _chain[i];
        const LocomotionPlantRotation *leg = &pose.legs[i];
        _change[k[0]] = simd_mul(local, leg->upper);
        _change[k[1]] = simd_mul(local, leg->lower);
        _change[k[2]] = simd_mul(local, leg->foot);
        _change[k[3]] = simd_mul(local, leg->toe);
    }
    if (dt > 0) _footContacts = __builtin_popcount(self.plantedMask & ~planted);
    _pose = nil;
    return YES;
}

- (unsigned)plantedMask {
    unsigned mask = 0;
    for (int i = 0; i < 2; ++i) {
        const LocomotionPlantLock *locks = _plant.feet[i].locks;
        if (locks[LocomotionPlantAnkle].active || locks[LocomotionPlantToe].active) mask |= 1u << i;
    }
    return mask;
}
- (NSInteger)footContacts { return _footContacts; }
- (double)phase { return _ground.phase; }

- (NSData *)worldPose {
    if (_pose || !_calibrated) return _pose;
    NSData *bind = _rig.bindWorld;
    NSMutableData *pose = [NSMutableData dataWithLength:bind.length];
    simd_double4x4 *out = pose.mutableBytes;
    for (NSUInteger i = 0; i < _rig.names.count; ++i) {
        const int parent = _parent[i];
        // Joints without a take follow the solved parent.
        if (_channel[i] < 0) _change[i] = _change[parent];
        const simd_double4x4 rest = Matrix(bind, i);
        const simd_quatd change = simd_normalize(simd_quaternion(__builtin_convertvector(_change[i].vector, simd_double4)));
        simd_double3 point = rest.columns[3].xyz;
        if (parent < 0) point += __builtin_convertvector(_hips, simd_double3);
        else {
            const simd_quatd carry = simd_normalize(simd_quaternion(__builtin_convertvector(_change[parent].vector, simd_double4)));
            point = out[parent].columns[3].xyz + simd_act(carry, point - Matrix(bind, parent).columns[3].xyz);
        }
        out[i] = simd_mul(simd_matrix4x4(change), rest);
        out[i].columns[3] = simd_make_double4(point, 1);
    }
    return _pose = pose;
}
@end
