#import "BreachDebris.h"
#import "BreachCollision.h"
#import <SpriteKit/SpriteKit.h>

typedef enum { Plate, Brace, Wing, Servo, Shell, FragmentShapeCount } FragmentShape;

typedef struct {
    simd_float3 position, normal;
    simd_float4 color;
} FragmentVertex;

typedef struct { simd_float3 armor, steel, accent; } FragmentPalette;

static simd_float3 RGB(uint32_t color) {
    return (simd_float3){color >> 16 & 255, color >> 8 & 255, color & 255} / 255.f;
}

static void Face(NSMutableData *vertices, const simd_float3 *p, int count, simd_float3 color) {
    const simd_float3 normal = simd_normalize(simd_cross(p[1] - p[0], p[count-1] - p[0]));
    const simd_float4 shade = simd_make_float4(color, 1);
    for (int i = 1; i < count - 1; i++) {
        const FragmentVertex tri[] = {{p[0], normal, shade}, {p[i], normal, shade}, {p[i+1], normal, shade}};
        [vertices appendBytes:tri length:sizeof tri];
    }
}

// Profiles wind counterclockwise in X/Z. Their upper faces reverse that winding.
static void Prism(NSMutableData *v, const simd_float2 *profile, int count, float base, float top,
                  simd_float3 armor, simd_float3 steel) {
    simd_float3 upper[8], lower[8], reversed[8];
    for (int i = 0; i < count; i++) {
        const simd_float2 p = profile[i];
        lower[i] = (simd_float3){p.x, base, p.y};
        upper[i] = (simd_float3){p.x, top, p.y};
        reversed[count-1-i] = upper[i];
    }
    Face(v, reversed, count, armor);
    Face(v, lower, count, steel);
    for (int i = 0; i < count; i++) {
        const int next = (i+1) % count;
        const simd_float3 side[] = {lower[i], upper[i], upper[next], lower[next]};
        Face(v, side, 4, steel);
    }
}

static void Rib(NSMutableData *v, simd_float3 center, simd_float3 size, simd_float3 color) {
    const simd_float3 h = size * .5f;
    const simd_float2 profile[] = {
        {center.x-h.x,center.z-h.z}, {center.x+h.x,center.z-h.z},
        {center.x+h.x,center.z+h.z}, {center.x-h.x,center.z+h.z},
    };
    Prism(v, profile, 4, center.y-h.y, center.y+h.y, color, color * .74f);
}

static void BuildPlate(NSMutableData *v, FragmentPalette c) {
    const simd_float2 profile[] = {{-.42f,-.27f},{.21f,-.43f},{.52f,-.13f},{.37f,.29f},{-.13f,.43f},{-.48f,.17f}};
    Prism(v, profile, 6, -.09f, .065f, c.armor, c.steel);
    Rib(v, (simd_float3){-.19f,.092f,0}, (simd_float3){.13f,.05f,.52f}, c.accent);
    Rib(v, (simd_float3){.16f,-.11f,-.02f}, (simd_float3){.30f,.06f,.34f}, c.steel);
}

static void BuildBrace(NSMutableData *v, FragmentPalette c) {
    const simd_float2 profile[] = {{-.15f,-.51f},{.16f,-.51f},{.21f,-.26f},{.12f,.29f},{.02f,.62f},{-.18f,.18f}};
    Prism(v, profile, 6, -.10f, .12f, c.armor, c.steel);
    Rib(v, (simd_float3){.014f,.147f,-.13f}, (simd_float3){.085f,.06f,.63f}, c.accent);
    Rib(v, (simd_float3){0,-.116f,-.39f}, (simd_float3){.24f,.08f,.18f}, c.steel);
}

static void BuildWing(NSMutableData *v, FragmentPalette c) {
    const simd_float2 profile[] = {{-.51f,-.12f},{-.27f,-.35f},{.45f,-.25f},{.57f,.01f},{.19f,.36f},{-.30f,.15f}};
    Prism(v, profile, 6, -.042f, .045f, c.armor, c.steel);
    Rib(v, (simd_float3){.025f,.061f,-.115f}, (simd_float3){.73f,.045f,.055f}, c.accent);
    Rib(v, (simd_float3){-.02f,-.057f,.02f}, (simd_float3){.7f,.055f,.095f}, c.steel);
}

static simd_float2 RingPoint(float angle, float radius) {
    return (simd_float2){cosf(angle), sinf(angle)} * radius;
}

static void BuildServo(NSMutableData *v, FragmentPalette c) {
    // Alternate long and short sectors around an open bore for a broken gear.
    const int sectors = 16;
    for (int i = 0; i < sectors; i++) {
        const float a = i * (2 * M_PI / sectors), b = (i+1) * (2 * M_PI / sectors);
        const float outer = i % 2 == 0 ? .50f : .385f;
        const simd_float2 profile[] = {RingPoint(a,.18f),RingPoint(a,outer),RingPoint(b,outer),RingPoint(b,.18f)};
        Prism(v, profile, 4, -.115f, .115f, i % 4 == 0 ? c.accent : c.steel, c.armor);
    }
}

static void BuildShell(NSMutableData *v, FragmentPalette c) {
    const simd_float2 profile[] = {{-.50f,-.18f},{-.28f,-.40f},{.27f,-.40f},{.52f,-.12f},
                                   {.39f,.21f},{.18f,.38f},{-.29f,.31f}};
    simd_float2 crown[7];
    for (int i = 0; i < 7; i++) crown[i] = profile[i] * .69f;
    Prism(v, profile, 7, -.094f, .054f, c.armor, c.steel);
    Prism(v, crown, 7, .049f, .168f, c.armor * 1.24f, c.armor * .73f);
    Rib(v, (simd_float3){0,.173f,-.035f}, (simd_float3){.54f,.035f,.09f}, c.accent);
}

typedef struct {
    SCNGeometry *geometry;
    NSData *vertices;
} FragmentModel;

static FragmentModel MakeFragment(FragmentShape shape, FragmentPalette colors, SCNMaterial *material) {
    NSMutableData *vertices = [NSMutableData data];
    switch (shape) {
        case Plate: BuildPlate(vertices, colors); break;
        case Brace: BuildBrace(vertices, colors); break;
        case Wing: BuildWing(vertices, colors); break;
        case Servo: BuildServo(vertices, colors); break;
        case Shell: BuildShell(vertices, colors); break;
        case FragmentShapeCount: return (FragmentModel){0};
    }
    const NSInteger count = vertices.length / sizeof(FragmentVertex);
    NSMutableData *indices = [NSMutableData dataWithLength:count * sizeof(uint16_t)];
    uint16_t *index = indices.mutableBytes;
    for (NSInteger i = 0; i < count; i++) index[i] = (uint16_t)i;
    SCNGeometrySource *(^source)(SCNGeometrySourceSemantic, NSUInteger, NSInteger) =
        ^(SCNGeometrySourceSemantic semantic, NSUInteger offset, NSInteger components) {
            return [SCNGeometrySource geometrySourceWithData:vertices semantic:semantic vectorCount:count
                floatComponents:YES componentsPerVector:components bytesPerComponent:sizeof(float)
                dataOffset:offset dataStride:sizeof(FragmentVertex)];
        };
    SCNGeometryElement *element = [SCNGeometryElement geometryElementWithData:indices
        primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:count/3 bytesPerIndex:sizeof(uint16_t)];
    SCNGeometry *geometry = [SCNGeometry geometryWithSources:@[
        source(SCNGeometrySourceSemanticVertex, offsetof(FragmentVertex, position), 3),
        source(SCNGeometrySourceSemanticNormal, offsetof(FragmentVertex, normal), 3),
        source(SCNGeometrySourceSemanticColor, offsetof(FragmentVertex, color), 4),
    ] elements:@[element]];
    geometry.firstMaterial = material;
    return (FragmentModel){geometry, vertices};
}

static float FragmentDepth(NSData *vertices, simd_quatf orientation, simd_float3 normal) {
    const simd_float3 down = simd_act(simd_inverse(orientation), -normal);
    const FragmentVertex *points = vertices.bytes;
    const NSUInteger count = vertices.length / sizeof(FragmentVertex);
    float depth = 0;
    for (NSUInteger i = 0; i < count; i++) depth = fmaxf(depth, simd_dot(down, points[i].position));
    return depth;
}

typedef struct {
    const FragmentShape *shapes;
    size_t count;
    float maxScale, height, outwardSpeed, lift, life;
    uint32_t armor, trim;
} DebrisSpec;

static const FragmentShape SkitterParts[] = {Wing, Wing, Plate, Servo, Brace};
static const FragmentShape SentryParts[] = {Wing, Wing, Plate, Plate, Brace, Servo, Servo, Brace};
static const FragmentShape RollerParts[] = {Shell, Shell, Shell, Plate, Servo, Servo, Brace};
static const FragmentShape TitanParts[] = {Brace, Brace, Brace, Brace, Plate, Plate, Plate,
                                          Plate, Servo, Servo, Shell, Shell, Brace, Plate};
static const DebrisSpec DebrisSpecs[BreachEnemyTypeCount] = {
    [BreachScout]      = {SkitterParts, sizeof SkitterParts / sizeof *SkitterParts, .31f, .94f, 5.0f, 2.8f, 2.7f, 0x171817, 0x333021},
    [BreachSentry]     = {SentryParts,  sizeof SentryParts / sizeof *SentryParts,   .42f, 1.23f, 5.9f, 3.3f, 3.1f, 0x181717, 0x3c2b21},
    [BreachRollerKind] = {RollerParts,  sizeof RollerParts / sizeof *RollerParts,   .45f, .74f, 6.0f, 2.35f, 3.3f, 0x19181d, 0x312a32},
    [BreachTitanKind]  = {TitanParts,   sizeof TitanParts / sizeof *TitanParts,    .65f, 1.18f, 7.2f, 3.7f, 4.0f, 0x1b1918, 0x412c21},
};

typedef struct {
    simd_quatf from, to;
    simd_float3 contact, normal;
    float age, initialClearance;
} FragmentLanding;

typedef struct {
    simd_float3 position, velocity, axis;
    FragmentLanding landing;
    float spin, scale, radius;
    float age, life;
    int floorHits;
    BOOL onFloor;
} FragmentMotion;

typedef struct {
    SCNNode *node;
    NSData *vertices;
    FragmentMotion motion;
} DebrisFragment;

enum { DebrisCapacity = 80 };
static const simd_float3 Up = {0, 1, 0};
static const float FadeTime = .55f;
static const float LandingTime = .20f;

static float RandomIn(float low, float high) {
    return low + (high - low) * (arc4random_uniform(65536) * (1.f / 65536.f));
}

@implementation BreachDebris {
    BreachCollision *_collision;
    FragmentModel _models[BreachEnemyTypeCount][FragmentShapeCount];
    DebrisFragment _pool[DebrisCapacity];
    NSUInteger _next;
}

- (instancetype)initWithParent:(SCNNode *)parent collision:(BreachCollision *)collision {
    if ((self = [super init])) {
        _collision = collision;
        SCNMaterial *material = [SCNMaterial material];
        material.lightingModelName = SCNLightingModelBlinn;
        material.diffuse.contents = SKColor.whiteColor;
        material.specular.contents = [SKColor colorWithWhite:.06 alpha:1];
        material.shininess = 15;
        for (int kind = 0; kind < BreachEnemyTypeCount; kind++) {
            const DebrisSpec spec = DebrisSpecs[kind];
            const FragmentPalette colors = { RGB(spec.armor), RGB(0x302b28), RGB(spec.trim) };
            for (size_t i = 0; i < spec.count; i++) {
                FragmentShape shape = spec.shapes[i];
                FragmentModel *model = &_models[kind][shape];
                if (model->geometry) continue;
                *model = MakeFragment(shape, colors, material);
            }
        }
        SCNNode *root = [SCNNode node];
        root.name = @"Robot debris";
        [parent addChildNode:root];
        for (int i = 0; i < DebrisCapacity; i++) {
            SCNNode *node = [SCNNode node];
            node.hidden = YES;
            node.castsShadow = NO;
            [root addChildNode:node];
            _pool[i].node = node;
        }
    }
    return self;
}

- (void)reset {
    for (int i = 0; i < DebrisCapacity; i++) {
        _pool[i].motion = (FragmentMotion){0};
        _pool[i].node.hidden = YES;
    }
    _next = 0;
}

- (void)burstAt:(simd_float3)point enemy:(BreachEnemyKind)kind {
    const DebrisSpec spec = DebrisSpecs[kind];
    const float phase = RandomIn(0, 2 * M_PI);
    const size_t firstSize = arc4random_uniform((uint32_t)spec.count);
    // Kill events share an effect height. Each robot sheds debris from its chassis.
    point.y = spec.height;
    for (size_t i = 0; i < spec.count; i++) {
        DebrisFragment *piece = &_pool[_next++ % DebrisCapacity];
        const FragmentModel model = _models[kind][spec.shapes[i]];
        const float heading = phase + (i + RandomIn(-.25f,.25f)) * (2 * M_PI / spec.count);
        const simd_float3 radial = {sinf(heading), 0, cosf(heading)};
        const simd_float3 axis = simd_normalize(simd_cross(radial, Up) + Up * RandomIn(-.9f,.9f));
        // Keep the smallest quarter at chip size and let just one piece reach full size.
        const float rank = (float)((i + firstSize) % spec.count) / (float)(spec.count - 1);
        const float sizeRank = fmaxf(0.f, (rank - .25f) / .75f);
        const float scale = spec.maxScale * (.30f + .70f * sizeRank * sizeRank);
        piece->motion = (FragmentMotion){
            .position = point + radial * (spec.maxScale * .28f) + Up * RandomIn(-.12f, .19f),
            .velocity = radial * (spec.outwardSpeed * RandomIn(.59f, 1.15f)) + Up * (spec.lift * RandomIn(.59f, 1.18f)),
            .axis = axis, .spin = RandomIn(6.5f, 12.5f),
            .scale = scale, .radius = .176f * scale,
            .life = spec.life + RandomIn(0,.64f),
        };
        SCNNode *node = piece->node;
        piece->vertices = model.vertices;
        node.geometry = model.geometry;
        node.simdPosition = piece->motion.position;
        node.simdOrientation = simd_mul(simd_quaternion(heading, Up), simd_quaternion(RandomIn(.2f, 2.85f), axis));
        node.simdScale = (simd_float3){scale, scale, scale};
        node.opacity = 1;
        node.hidden = NO;
    }
}

- (void)beginLanding:(DebrisFragment *)piece normal:(simd_float3)normal {
    FragmentMotion *m = &piece->motion;
    const simd_quatf orientation = piece->node.simdOrientation;
    const simd_float3 localUp = simd_act(orientation, Up);
    // Either broad face can land. Align the nearer face and keep the current heading.
    const simd_float3 face = simd_dot(localUp, normal) < 0 ? -localUp : localUp;
    const float sweepDepth = m->radius * simd_reduce_add(simd_abs(normal));
    m->landing = (FragmentLanding){
        .from = orientation,
        .to = simd_mul(simd_quaternion(face, normal), orientation),
        .normal = normal,
        .contact = m->position - normal * sweepDepth,
        .initialClearance = sweepDepth - m->scale * FragmentDepth(piece->vertices, orientation, normal),
    };
    m->onFloor = YES;
}

- (void)settleFragment:(DebrisFragment *)piece dt:(float)dt {
    FragmentMotion *m = &piece->motion;
    FragmentLanding *landing = &m->landing;
    if (landing->age >= LandingTime) return;
    landing->age = fminf(LandingTime, landing->age + dt);
    const float progress = landing->age / LandingTime;
    const float blend = progress * progress * (3.f - 2.f * progress);
    const simd_quatf orientation = simd_slerp(landing->from, landing->to, blend);
    // Follow the lowest point of the turning mesh while easing out the sweep offset.
    const float depth = m->scale * FragmentDepth(piece->vertices, orientation, landing->normal);
    const float clearance = landing->initialClearance * (1.f - blend);
    piece->node.simdOrientation = orientation;
    piece->node.simdPosition = landing->contact + landing->normal * (depth + clearance);
}

- (void)moveFragment:(DebrisFragment *)piece dt:(float)dt {
    FragmentMotion *m = &piece->motion;
    SCNNode *node = piece->node;
    const simd_float3 gravity = -14 * Up;
    const simd_float3 end = m->position + (m->velocity + gravity * (.5f * dt)) * dt;
    const BSPCollisionTrace hit = [_collision traceDebrisFrom:m->position to:end radius:m->radius];
    m->velocity += gravity * dt;
    if (hit.startSolid) {
        node.hidden = YES;
        return;
    }
    if (hit.hit) {
        const simd_float3 normal = hit.normal;
        m->position = simd_mix(m->position, end, hit.fraction) + normal * .006f;
        const float impact = fminf(0, simd_dot(m->velocity, normal));
        const BOOL floor = normal.y > .65f;
        if (floor && (++m->floorHits >= 3 || -impact < 1.45f)) {
            [self beginLanding:piece normal:normal];
        } else {
            const simd_float3 tangent = m->velocity - normal * impact;
            m->velocity = tangent * (floor ? .57f : .79f) - normal * (impact * .37f);
            m->spin *= .65f;
        }
    } else {
        m->position = end;
    }
    if (!m->onFloor) node.simdOrientation = simd_mul(simd_quaternion(m->spin * dt, m->axis), node.simdOrientation);
    node.simdPosition = m->position;
}

- (void)advance:(float)dt {
    for (int i = 0; i < DebrisCapacity; i++) {
        DebrisFragment *piece = &_pool[i];
        FragmentMotion *m = &piece->motion;
        if (piece->node.hidden) continue;
        m->age += dt;
        const float remaining = m->life - m->age;
        piece->node.hidden = remaining <= 0;
        if (piece->node.hidden) continue;
        if (m->onFloor) [self settleFragment:piece dt:dt];
        else [self moveFragment:piece dt:dt];
        if (remaining < FadeTime) piece->node.opacity = remaining / FadeTime;
    }
}
@end
