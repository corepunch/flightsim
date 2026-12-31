#import "Checks.h"
#import "Shared.h"
#import "../cgame/HCharacterVisual.h"

// MARK: - Stick course

typedef struct { const char *name; float seconds; simd_float2 stick; } Leg;
// Forward is -Z. Every leg starts from the state the previous one left behind.
static const Leg Course[] = {
    {"stand", .5f, {0, 0}}, {"start", 1.6f, {0, -1}}, {"stop", 1.4f, {0, 0}},
    {"turn 90", 1.2f, {.05f, 0}}, {"rest", 1.f, {0, 0}},
    {"turn 180", 1.2f, {-.05f, 0}}, {"rest", 1.f, {0, 0}},
    {"walk", 2.f, {-.22f, 0}}, {"stop", 1.2f, {0, 0}},
    {"run", 1.5f, {-1, 0}}, {"reverse", 1.8f, {1, 0}}, {"corner", 1.4f, {0, 1}}, {"stop", 1.4f, {0, 0}},
    {"tap", .12f, {0, 1}}, {"rest", 1.2f, {0, 0}},
};
enum { CourseLegs = sizeof(Course)/sizeof(*Course) };

// Slow turns on the spot, both ways. A held stick walks off after the turn. A
// flick lets go while the feet are still stepping round.
static const struct { const char *name; float degrees, held; } Turns[] = {
    {"left 60", 60, 1.2f}, {"right 60", -60, 1.2f}, {"left 90", 90, 1.2f}, {"right 90", -90, 1.2f},
    {"left 135", 135, 1.2f}, {"right 135", -135, 1.2f}, {"left 175", 175, 1.2f}, {"right 175", -175, 1.2f},
    {"flick left", 90, .2f}, {"flick right", -90, .2f},
};
enum { TurnCount = sizeof(Turns)/sizeof(*Turns), TurnLegs = 2*TurnCount + 1 };

// MARK: - Skinned shoes

static simd_float3 Vertex(SCNGeometrySource *source, NSUInteger index) {
    float v[3];
    memcpy(v, (const uint8_t *)source.data.bytes + source.dataOffset + source.dataStride*index, sizeof(v));
    return (simd_float3){v[0], v[1], v[2]};
}

static const float Contact = .003f;
typedef struct { float slide, contact, sink, jump, crouch; int steps; } Footing;

static void Walk(HCharacterVisualLibrary *library, NSString *role, int rate, const Leg *course, int legs, Footing *results) {
    id<HCharacterVisual> actor = [library characterWithIdentity:role appearance:role clothVariant:0];
    HPerson *person = [[HPerson alloc] initWithID:role position:(simd_float2){35, 70} yaw:0 appearance:@"player"];
    NSMutableData *shoes[2] = {[NSMutableData data], [NSMutableData data]}, *before = nil;
    NSData *lastPose = nil;
    float speed = 0, stand = 0;
    for (int leg = 0; leg < legs; ++leg) for (int tick = 0; tick < course[leg].seconds*rate; ++tick) @autoreleasepool {
        float yaw = person.yaw;
        person.turnIntent = HPlayerWalkIntent(course[leg].stick, 6.5f, 1.f/rate, &yaw, &speed);
        person.yaw = yaw;
        person.position += HForward(yaw)*speed/rate;
        person.speed = speed;
        HCheck([actor playAction:HCharacterActionForActor(person) identity:role player:YES deltaTime:1.f/rate]);
        Footing *r = &results[leg];
        r->steps += actor.footContacts;
        SCNGeometrySource *source = [actor.node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        const NSUInteger count = source.vectorCount;
        if (!before) for (NSUInteger i = 0; i < count; ++i) {
            simd_float3 v = Vertex(source, i);
            uint32_t index = (uint32_t)i;
            if (v.y < .06f) [shoes[v.x < 0] appendBytes:&index length:sizeof(index)];
        }
        const simd_quatf facing = simd_mul(simd_quaternion(-person.yaw, (simd_float3){0, 1, 0}), actor.node.simdOrientation);
        const simd_float3 root = {person.position.x, actor.node.simdPosition.y, person.position.y};
        NSMutableData *points = [NSMutableData dataWithLength:count*sizeof(simd_float3)];
        simd_float3 *now = points.mutableBytes;
        const simd_float3 *old = before.bytes;
        float low = INFINITY;
        for (int foot = 0; foot < 2; ++foot) {
            const uint32_t *shoe = shoes[foot].bytes;
            const NSUInteger n = shoes[foot].length/sizeof(*shoe);
            // A rolling shoe still holds one point. Grounded vertices share the
            // least motion, so only true skating counts.
            float least = INFINITY;
            for (NSUInteger k = 0; k < n; ++k) {
                const uint32_t i = shoe[k];
                now[i] = root + simd_act(facing, Vertex(source, i));
                low = fminf(low, now[i].y);
                if (old && now[i].y < Contact && old[i].y < Contact) least = fminf(least, simd_distance(now[i].xz, old[i].xz));
            }
            if (isfinite(least)) { r->slide += least; r->contact += 1.f/rate; }
        }
        r->sink = fmaxf(r->sink, -low);
        NSData *pose = actor.animationReceipt[@"worldPose"];
        if (lastPose) {
            const simd_double4x4 *a = lastPose.bytes, *b = pose.bytes;
            r->crouch = fmaxf(r->crouch, stand - b[0].columns[3].y);
            for (NSUInteger j = 0; j < pose.length/sizeof(*a); ++j)
                r->jump = fmaxf(r->jump, simd_distance(a[j].columns[3].xyz, b[j].columns[3].xyz)*rate);
        }
        else stand = ((const simd_double4x4 *)pose.bytes)[0].columns[3].y;
        lastPose = pose;
        before = points;
    }
}

void HCheckFootwork(void) {
    NSError *error = nil;
    HCharacterVisualLibrary *library = [[HCharacterVisualLibrary alloc] initWithError:&error];
    HCheck(library && !error);
    if (!library.groundClipsInstalled) {
        puts("SKIP: footwork needs the private ground takes (see plugins/locomotion/README.md).");
        return;
    }
    // Bounds sit between the generated gait and the planted takes. The old gait
    // slid 1.8 to 3.4 m here, up to .55 m of it in one stop, and .37 to .51 m over the slow turns.
    // Before pivots held their shoes, the takes slid 1.03 to 1.21 m there.
    // Before heels locked as they struck, the walk slid 11 to 95 mm.
    static const float Total = .4f, Stop = .04f, Walking = .02f, Turning = .35f, Turn = .1f, Crouch = .16f;
    BOOL passed = YES;
    if (getenv("FOOTWORK_PREVIOUS")) library.groundClipsEnabled = NO;
    for (NSString *role in @[@"patrol-male", @"patrol-female"]) for (int rate = 60; rate >= 30; rate -= 30) {
        Footing r[CourseLegs] = {{0}};
        Walk(library, role, rate, Course, CourseLegs, r);
        float slide = 0, stop = 0, walk = 0, sink = 0, crouch = 0, jump = 0;
        int steps = 0;
        for (int i = 0; i < CourseLegs; ++i) {
            slide += r[i].slide;
            sink = fmaxf(sink, r[i].sink);
            crouch = fmaxf(crouch, r[i].crouch);
            jump = fmaxf(jump, r[i].jump);
            steps += r[i].steps;
            if (!strcmp(Course[i].name, "stop")) stop = fmaxf(stop, r[i].slide);
            if (!strcmp(Course[i].name, "walk")) walk = r[i].slide;
            if (getenv("FOOTWORK_DETAIL"))
                fprintf(stderr, "  %-9s slide %5.1f mm in %.2f s, crouch %3.0f mm, joint %4.1f m/s, steps %d\n", Course[i].name,
                        1000*r[i].slide, r[i].contact, 1000*r[i].crouch, r[i].jump, r[i].steps);
        }
        fprintf(stderr, "%s %d Hz: slid %.0f mm, worst stop %.0f, walk %.0f, sink %.1f, crouch %.0f, joint %.1f m/s, %d footfalls\n",
                role.UTF8String, rate, 1000*slide, 1000*stop, 1000*walk, 1000*sink, 1000*crouch, jump, steps);
        Leg turns[TurnLegs] = {{"stand", .5f, {0, 0}}};
        Footing t[TurnLegs] = {{0}};
        float yaw = 0, turned = 0, worst = 0;
        for (int i = 0; i < TurnCount; ++i) {
            yaw += Turns[i].degrees*(float)M_PI/180;
            turns[2*i+1] = (Leg){Turns[i].name, Turns[i].held, .05f*HForward(yaw)};
            turns[2*i+2] = (Leg){"rest", 1, {0, 0}};
        }
        Walk(library, role, rate, turns, TurnLegs, t);
        for (int i = 1; i < TurnLegs; i += 2) {
            const float one = t[i].slide + t[i+1].slide;
            turned += one;
            worst = fmaxf(worst, one);
            sink = fmaxf(sink, fmaxf(t[i].sink, t[i+1].sink));
            crouch = fmaxf(crouch, fmaxf(t[i].crouch, t[i+1].crouch));
            jump = fmaxf(jump, fmaxf(t[i].jump, t[i+1].jump));
            if (getenv("FOOTWORK_DETAIL"))
                fprintf(stderr, "  %-11s slide %5.1f + %5.1f mm, crouch %3.0f mm, joint %4.1f m/s, steps %d\n", turns[i].name,
                        1000*t[i].slide, 1000*t[i+1].slide, 1000*t[i].crouch, fmaxf(t[i].jump, t[i+1].jump), t[i].steps + t[i+1].steps);
        }
        fprintf(stderr, "  %d turns on the spot: slid %.0f mm, worst %.0f, crouch %.0f, joint %.1f m/s\n",
                TurnCount, 1000*turned, 1000*worst, 1000*crouch, jump);
        passed &= slide < Total && stop < Stop && walk < Walking && turned < Turning && worst < Turn && sink < .003f && crouch < Crouch && jump < 16 && steps > 25;
    }
    HCheck(passed);
    puts("PASS: planted starts, stops, turns and reversals with the ground takes.");
}
