#import "Route.h"

// The posed joints use metres. Each tube is a closed shadow caster, with
// overlaps at the shoulders, hips and ankles to cover the moving seams.
enum {
    RCSides = 6, RCBodyRings = 7, RCArmRings = 5, RCLegRings = 4, RCShoeRings = 3,
    RCWalkerRings = RCBodyRings + 2 * (RCArmRings + RCLegRings + RCShoeRings),
    RCWalkerVertices = RCWalkerRings * RCSides,
    RCWalkerFaces = RCWalkerVertices * 2 - 7 * 4
};

typedef struct {
    NSUInteger arm, elbow, wrist, finger, thigh, knee, ankle, toe, toeEnd;
} RCWalkerSide;

typedef struct {
    simd_float3 center;
    float width, depth;
} RCWalkerRing;

static simd_float3 RCWalkerLerp(simd_float3 a, simd_float3 b, float t) {
    return a + (b - a) * t;
}

static void RCWalkerTubeFaces(RCFace *faces, unsigned *face, uint16_t base, unsigned count, unsigned sides) {
    for (unsigned ring = 1; ring < count; ++ring) {
        uint16_t low = base + (ring - 1) * sides;
        uint16_t high = low + sides;
        for (unsigned i = 0; i < sides; ++i) {
            unsigned next = (i + 1) % sides;
            faces[(*face)++] = (RCFace){low + i, low + next, high + i};
            faces[(*face)++] = (RCFace){low + next, high + next, high + i};
        }
    }
    uint16_t end = base + (count - 1) * sides;
    for (unsigned i = 1; i + 1 < sides; ++i) {
        faces[(*face)++] = (RCFace){base, base + i + 1, base + i};
        faces[(*face)++] = (RCFace){end, end + i, end + i + 1};
    }
}

static void RCWalkerTube(simd_float3 *points, const RCWalkerRing *rings, unsigned count, unsigned sides,
                         simd_float3 lateral, simd_float3 fixedAxis) {
    static const simd_float2 hex[RCSides] = {
        {1, 0}, {.62f, 1}, {-.62f, 1}, {-1, 0}, {-.62f, -1}, {.62f, -1}
    };
    // A flat underside keeps both corners of the simplified shoe on the sole.
    static const simd_float2 triangle[3] = {{1.08f,-.89f},{0,1.15f},{-1.08f,-.89f}};
    const simd_float2 *profile = sides == 3 ? triangle : hex;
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
        for (unsigned k = 0; k < sides; ++k)
            points[i * sides + k] = rings[i].center + side * profile[k].x + depth * profile[k].y;
    }
}

@implementation RCWalkerProxy {
    NSUInteger _hips, _spine, _chest, _neck, _head, _crown;
    RCWalkerSide _sides[2];
    unsigned _corners, _body, _arm, _leg, _shoe, _vertices;
}

- (instancetype)initWithJointNames:(NSArray<NSString *> *)names simple:(BOOL)simple {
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
        _sides[i] = (RCWalkerSide){indices[0], indices[1], indices[2], indices[3], indices[4],
                                  indices[5], indices[6], indices[7], indices[8]};
    }
    // Two end caps per tube. The low LOD keeps each bend and a separate foot.
    _corners = simple ? 3 : RCSides;
    _body = simple ? 5 : RCBodyRings;
    _arm = simple ? 3 : RCArmRings;
    _leg = simple ? 3 : RCLegRings;
    _shoe = simple ? 2 : RCShoeRings;
    RCFace faces[RCWalkerFaces];
    unsigned face = 0;
    RCWalkerTubeFaces(faces, &face, 0, _body, _corners);
    _vertices = _body * _corners;
    for (unsigned i = 0; i < 2; ++i) {
        RCWalkerTubeFaces(faces, &face, _vertices, _arm, _corners);
        _vertices += _arm * _corners;
        RCWalkerTubeFaces(faces, &face, _vertices, _leg, _corners);
        _vertices += _leg * _corners;
        RCWalkerTubeFaces(faces, &face, _vertices, _shoe, _corners);
        _vertices += _shoe * _corners;
    }
    simd_float3 points[RCWalkerVertices] = {0};
    _mesh = [RCShadowMesh points:points count:_vertices faces:faces count:face closed:YES];
    return self;
}

- (void)pose:(const simd_float3 *)joints {
    static const simd_float3 across = {1, 0, 0}, forward = {0, 0, 1}, up = {0, 1, 0};
    simd_float3 points[RCWalkerVertices];
    simd_float3 shoulders = .5f * (joints[_sides[0].arm] + joints[_sides[1].arm]);
    RCWalkerRing body[RCBodyRings] = {
        {joints[_hips] - .07f * up, .132f, .103f},
        {joints[_spine], .152f, .104f},
        {joints[_chest], .184f, .115f},
        {shoulders + .018f * up, .175f, .096f},
        {RCWalkerLerp(joints[_neck], joints[_head], .54f), .062f, .062f},
        {RCWalkerLerp(joints[_head], joints[_crown], .47f), .082f, .100f},
        {RCWalkerLerp(joints[_head], joints[_crown], .91f), .056f, .069f}
    };
    BOOL simple = _corners == 3;
    if (simple) {
        body[1] = body[3];
        body[2] = body[4];
        body[3] = body[5];
        body[4] = body[6];
    }
    RCWalkerTube(points, body, _body, _corners, across, (simd_float3){0});
    simd_float3 *out = points + _body * _corners;
    for (unsigned i = 0; i < 2; ++i) {
        RCWalkerSide side = _sides[i];
        simd_float3 arm = joints[side.arm], elbow = joints[side.elbow], wrist = joints[side.wrist];
        RCWalkerRing sleeve[RCArmRings] = {
            {RCWalkerLerp(arm, shoulders, .16f), .078f, .071f},
            {elbow, .045f, .048f},
            {RCWalkerLerp(elbow, wrist, .30f), .046f, .047f},
            {wrist, .029f, .027f},
            {joints[side.finger], .026f, .020f}
        };
        if (simple) sleeve[2] = sleeve[4];
        RCWalkerTube(out, sleeve, _arm, _corners, forward, (simd_float3){0});
        out += _arm * _corners;

        simd_float3 thigh = joints[side.thigh], knee = joints[side.knee], ankle = joints[side.ankle];
        RCWalkerRing pant[RCLegRings] = {
            {thigh + .033f * simd_normalize(thigh - knee), .090f, .101f},
            {knee, .063f, .067f},
            {RCWalkerLerp(knee, ankle, .32f), .065f, .074f},
            {ankle - .025f * simd_normalize(knee - ankle), .052f, .053f}
        };
        if (simple) pant[2] = pant[3];
        RCWalkerTube(out, pant, _leg, _corners, across, (simd_float3){0});
        out += _leg * _corners;

        simd_float3 toe = joints[side.toe], tip = joints[side.toeEnd];
        simd_float3 shoeAxis = simd_normalize(tip - toe);
        simd_float3 shoeUp = simd_normalize(simd_cross(shoeAxis, across));
        simd_float3 heel = toe + (simd_dot(ankle - toe, shoeAxis) - .042f) * shoeAxis;
        RCWalkerRing shoe[RCShoeRings] = {
            {heel + .024f * shoeUp, .043f, .057f},
            {toe + .006f * shoeUp, .057f, .039f},
            {RCWalkerLerp(toe, tip, .80f) - .008f * shoeUp, .040f, .025f}
        };
        if (simple) shoe[1] = shoe[2];
        RCWalkerTube(out, shoe, _shoe, _corners, across, shoeAxis);
        for (unsigned k = 0; k < _shoe * _corners; ++k) out[k].y = fmaxf(0, out[k].y);
        out += _shoe * _corners;
    }
    [_mesh updatePositions:points count:_vertices];
}

@end
