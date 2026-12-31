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

// MARK: - Skinned shoes

static simd_float3 Vertex(SCNGeometrySource *source, NSUInteger index) {
    float v[3];
    memcpy(v, (const uint8_t *)source.data.bytes + source.dataOffset + source.dataStride*index, sizeof(v));
    return (simd_float3){v[0], v[1], v[2]};
}

static const float Contact = .003f;
typedef struct { float slide, contact, sink, jump, crouch; int steps; } Footing;

static void Walk(HCharacterVisualLibrary *library, NSString *role, int rate, Footing results[CourseLegs]) {
    id<HCharacterVisual> actor = [library characterWithIdentity:role appearance:role clothVariant:0];
    HPerson *person = [[HPerson alloc] initWithID:role position:(simd_float2){35, 70} yaw:0 appearance:@"player"];
    NSMutableData *shoes[2] = {[NSMutableData data], [NSMutableData data]}, *before = nil;
    NSData *lastPose = nil;
    float speed = 0, stand = 0;
    for (int leg = 0; leg < CourseLegs; ++leg) for (int tick = 0; tick < Course[leg].seconds*rate; ++tick) @autoreleasepool {
        float yaw = person.yaw;
        person.turnIntent = HPlayerWalkIntent(Course[leg].stick, 6.5f, 1.f/rate, &yaw, &speed);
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
    // slid 1.8 to 3.4 m here, up to .55 m of it in one stop.
    static const float Total = 1.f, Stop = .12f, Crouch = .16f;
    BOOL passed = YES;
    if (getenv("FOOTWORK_PREVIOUS")) library.groundClipsEnabled = NO;
    for (NSString *role in @[@"patrol-male", @"patrol-female"]) for (int rate = 60; rate >= 30; rate -= 30) {
        Footing r[CourseLegs] = {{0}};
        Walk(library, role, rate, r);
        float slide = 0, stop = 0, sink = 0, crouch = 0, jump = 0;
        int steps = 0;
        for (int i = 0; i < CourseLegs; ++i) {
            slide += r[i].slide;
            sink = fmaxf(sink, r[i].sink);
            crouch = fmaxf(crouch, r[i].crouch);
            jump = fmaxf(jump, r[i].jump);
            steps += r[i].steps;
            if (!strcmp(Course[i].name, "stop")) stop = fmaxf(stop, r[i].slide);
            if (getenv("FOOTWORK_DETAIL"))
                fprintf(stderr, "  %-9s slide %5.1f mm in %.2f s, crouch %3.0f mm, joint %4.1f m/s, steps %d\n", Course[i].name,
                        1000*r[i].slide, r[i].contact, 1000*r[i].crouch, r[i].jump, r[i].steps);
        }
        fprintf(stderr, "%s %d Hz: slid %.0f mm, worst stop %.0f, sink %.1f, crouch %.0f, joint %.1f m/s, %d footfalls\n",
                role.UTF8String, rate, 1000*slide, 1000*stop, 1000*sink, 1000*crouch, jump, steps);
        passed &= slide < Total && stop < Stop && sink < .003f && crouch < Crouch && jump < 16 && steps > 25;
    }
    HCheck(passed);
    puts("PASS: planted starts, stops, turns and reversals with the ground takes.");
}
