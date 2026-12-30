#import "CityMetal.h"

// The posed joints use metres. Each tube is a closed shadow caster, with
// overlaps at the shoulders, hips and ankles to cover the moving seams.
enum {
    LCSides = 6, LCBodyRings = 7, LCArmRings = 5, LCLegRings = 4, LCShoeRings = 3,
    LCWalkerRings = LCBodyRings + 2 * (LCArmRings + LCLegRings + LCShoeRings),
    LCWalkerVertices = LCWalkerRings * LCSides,
    LCWalkerFaces = 2 * LCSides * (LCBodyRings - 1 + 2 * (LCArmRings - 1 + LCLegRings - 1 + LCShoeRings - 1)) + 14 * (LCSides - 2)
};

typedef struct {
    NSUInteger arm, elbow, wrist, finger, thigh, knee, ankle, toe, toeEnd;
} LCWalkerSide;

typedef struct {
    simd_float3 center;
    float width, depth;
} LCWalkerRing;

static simd_float3 LCWalkerLerp(simd_float3 a, simd_float3 b, float t) {
    return a + (b - a) * t;
}

static void LCWalkerTubeFaces(RCFace *faces, unsigned *face, uint16_t base, unsigned count) {
    for (unsigned ring = 1; ring < count; ++ring) {
        uint16_t low = base + (ring - 1) * LCSides;
        uint16_t high = low + LCSides;
        for (unsigned i = 0; i < LCSides; ++i) {
            unsigned next = (i + 1) % LCSides;
            faces[(*face)++] = (RCFace){low + i, low + next, high + i};
            faces[(*face)++] = (RCFace){low + next, high + next, high + i};
        }
    }
    uint16_t end = base + (count - 1) * LCSides;
    for (unsigned i = 1; i + 1 < LCSides; ++i) {
        faces[(*face)++] = (RCFace){base, base + i + 1, base + i};
        faces[(*face)++] = (RCFace){end, end + i, end + i + 1};
    }
}

static void LCWalkerTube(simd_float3 *points, const LCWalkerRing *rings, unsigned count,
                         simd_float3 lateral, simd_float3 fixedAxis) {
    static const simd_float2 profile[LCSides] = {
        {1, 0}, {.62f, 1}, {-.62f, 1}, {-1, 0}, {-.62f, -1}, {.62f, -1}
    };
    for (unsigned i = 0; i < count; ++i) {
        simd_float3 before = rings[i ? i - 1 : i].center;
        simd_float3 after = rings[i + 1 < count ? i + 1 : i].center;
        simd_float3 axis = simd_length_squared(fixedAxis) > 0 ? fixedAxis : simd_normalize(after - before);
        simd_float3 side = lateral - axis * simd_dot(lateral, axis);
        if (simd_length_squared(side) < .02f) {
            simd_float3 up = {0, 1, 0};
            side = up - axis * simd_dot(up, axis);
        }
        side = simd_normalize(side) * rings[i].width;
        simd_float3 depth = simd_normalize(simd_cross(axis, side)) * rings[i].depth;
        for (unsigned k = 0; k < LCSides; ++k)
            points[i * LCSides + k] = rings[i].center + side * profile[k].x + depth * profile[k].y;
    }
}

@implementation LCWalkerProxy {
    NSUInteger _hips, _spine, _chest, _neck, _head, _crown;
    LCWalkerSide _sides[2];
}

- (instancetype)initWithJointNames:(NSArray<NSString *> *)names {
    if (!(self = [super init])) return nil;
    _hips = [names indexOfObject:@"Hips"];
    _spine = [names indexOfObject:@"Spine"];
    _chest = [names indexOfObject:@"Spine2"];
    _neck = [names indexOfObject:@"Neck"];
    _head = [names indexOfObject:@"Head"];
    _crown = [names indexOfObject:@"HeadTop_End"];
    if (_hips == NSNotFound || _spine == NSNotFound || _chest == NSNotFound ||
        _neck == NSNotFound || _head == NSNotFound || _crown == NSNotFound) return nil;

    for (unsigned i = 0; i < 2; ++i) {
        NSString *side = i ? @"Right" : @"Left";
        NSArray<NSString *> *parts = @[@"Arm", @"ForeArm", @"Hand", @"HandMiddle4",
                                     @"UpLeg", @"Leg", @"Foot", @"ToeBase", @"Toe_End"];
        NSUInteger indices[9];
        for (unsigned j = 0; j < 9; ++j) {
            indices[j] = [names indexOfObject:[side stringByAppendingString:parts[j]]];
            if (indices[j] == NSNotFound) return nil;
        }
        _sides[i] = (LCWalkerSide){indices[0], indices[1], indices[2], indices[3], indices[4],
                                  indices[5], indices[6], indices[7], indices[8]};
    }
    RCFace faces[LCWalkerFaces];
    unsigned face = 0;
    LCWalkerTubeFaces(faces, &face, 0, LCBodyRings);
    unsigned base = LCBodyRings * LCSides;
    for (unsigned i = 0; i < 2; ++i) {
        LCWalkerTubeFaces(faces, &face, base, LCArmRings);
        base += LCArmRings * LCSides;
        LCWalkerTubeFaces(faces, &face, base, LCLegRings);
        base += LCLegRings * LCSides;
        LCWalkerTubeFaces(faces, &face, base, LCShoeRings);
        base += LCShoeRings * LCSides;
    }
    NSAssert(base == LCWalkerVertices && face == LCWalkerFaces, @"Invalid articulated shadow layout");
    simd_float3 points[LCWalkerVertices] = {0};
    _mesh = [RCShadowMesh points:points count:LCWalkerVertices faces:faces count:face closed:YES];
    return _mesh ? self : nil;
}

- (void)pose:(const simd_float3 *)joints {
    static const simd_float3 across = {1, 0, 0}, forward = {0, 0, 1}, up = {0, 1, 0};
    simd_float3 points[LCWalkerVertices];
    simd_float3 shoulders = .5f * (joints[_sides[0].arm] + joints[_sides[1].arm]);
    LCWalkerRing body[LCBodyRings] = {
        {joints[_hips] - .07f * up, .132f, .103f},
        {joints[_spine], .152f, .104f},
        {joints[_chest], .184f, .115f},
        {shoulders + .018f * up, .175f, .096f},
        {LCWalkerLerp(joints[_neck], joints[_head], .54f), .062f, .062f},
        {LCWalkerLerp(joints[_head], joints[_crown], .47f), .082f, .100f},
        {LCWalkerLerp(joints[_head], joints[_crown], .91f), .056f, .069f}
    };
    LCWalkerTube(points, body, LCBodyRings, across, (simd_float3){0});
    simd_float3 *out = points + LCBodyRings * LCSides;
    for (unsigned i = 0; i < 2; ++i) {
        LCWalkerSide side = _sides[i];
        simd_float3 arm = joints[side.arm], elbow = joints[side.elbow], wrist = joints[side.wrist];
        LCWalkerRing sleeve[LCArmRings] = {
            {LCWalkerLerp(arm, shoulders, .16f), .078f, .071f},
            {elbow, .045f, .048f},
            {LCWalkerLerp(elbow, wrist, .30f), .046f, .047f},
            {wrist, .029f, .027f},
            {joints[side.finger], .026f, .020f}
        };
        LCWalkerTube(out, sleeve, LCArmRings, forward, (simd_float3){0});
        out += LCArmRings * LCSides;

        simd_float3 thigh = joints[side.thigh], knee = joints[side.knee], ankle = joints[side.ankle];
        LCWalkerRing pant[LCLegRings] = {
            {thigh + .033f * simd_normalize(thigh - knee), .090f, .101f},
            {knee, .063f, .067f},
            {LCWalkerLerp(knee, ankle, .32f), .065f, .074f},
            {ankle - .025f * simd_normalize(knee - ankle), .052f, .053f}
        };
        LCWalkerTube(out, pant, LCLegRings, across, (simd_float3){0});
        out += LCLegRings * LCSides;

        simd_float3 toe = joints[side.toe], tip = joints[side.toeEnd];
        simd_float3 shoeAxis = simd_normalize(tip - toe);
        simd_float3 shoeUp = simd_normalize(simd_cross(shoeAxis, across));
        simd_float3 heel = toe + (simd_dot(ankle - toe, shoeAxis) - .042f) * shoeAxis;
        LCWalkerRing shoe[LCShoeRings] = {
            {heel + .024f * shoeUp, .043f, .057f},
            {toe + .006f * shoeUp, .057f, .039f},
            {LCWalkerLerp(toe, tip, .80f) - .008f * shoeUp, .040f, .025f}
        };
        LCWalkerTube(out, shoe, LCShoeRings, across, shoeAxis);
        for (unsigned k = 0; k < LCShoeRings * LCSides; ++k) out[k].y = fmaxf(0, out[k].y);
        out += LCShoeRings * LCSides;
    }
    [_mesh updatePositions:points count:LCWalkerVertices];
}

@end
