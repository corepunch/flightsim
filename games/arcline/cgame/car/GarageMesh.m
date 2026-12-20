#import "../Racing.h"
#import "../../../../plugins/mesh/Mesh.h"
#import <math.h>

#define P(x, y, z) ((simd_float3){x, y, z})
#define B(x, y, z) CarMeshBoxPoint(P(x, y, z))
#define BOX(p) CarMeshBoxPoint(p)
#define UNBOX(p) CarMeshUnboxPoint(p)
typedef struct {
    float z, width, bottom, top;
} Station;
typedef struct {
    simd_float3 position;
    float radius;
} Nozzle;
typedef struct {
    float x, y, z, pad;
} PointBox;
typedef struct {
    PointBox centre, size;
} TwoPointBox;
typedef struct {
    PointBox position;
    float radius, pad1, pad2, pad3;
} NozzleBox;
static NSValue *BoxLight(simd_float3 c, simd_float3 s) {
    TwoPointBox b = {{c.x, c.y, c.z, 0}, {s.x, s.y, s.z, 0}};
    return [NSValue valueWithBytes:&b objCType:@encode(TwoPointBox)];
}
static NSValue *BoxNozzle(simd_float3 p, float r) {
    NozzleBox b = {{p.x, p.y, p.z, 0}, r, 0, 0, 0};
    return [NSValue valueWithBytes:&b objCType:@encode(NozzleBox)];
}
static SCNNode *Node(NSString *name, CarMeshShell *shell, GaragePaint paint, BOOL detailed,
                     const CarLivery *livery, simd_float3 light) {
    simd_float3 color = GaragePaintRGB(paint), trim = color * .092f + P(.11, .13, .16);
    SCNNode *node = [shell nodeMaterials:[CarMesh materialsPaint:color
                                                          accent:trim
                                                           light:light
                                                        detailed:detailed
                                                          livery:livery]];
    node.name = name;
    return node;
}
// Closes the open end of a skin the way moulded bodywork ends: the section draws in through a
// quarter turn, in three bands the shell shades as one curve, instead of stopping at a flat cut.
// The rings run from the closed end toward `next`.
static NSArray<NSArray<NSValue *> *> *RoundedEnd(NSArray<NSValue *> *end, NSArray<NSValue *> *next) {
    simd_float3 low = UNBOX(end[0]), high = low, centre = P(0, 0, 0), inner = P(0, 0, 0);
    for (NSUInteger i = 0; i < end.count; i++) {
        simd_float3 p = UNBOX(end[i]);
        low = simd_min(low, p);
        high = simd_max(high, p);
        centre += p / (float)end.count;
        inner += UNBOX(next[i]) / (float)end.count;
    }
    simd_float3 half = (high - low) / 2;
    float length = simd_distance(centre, inner),
          radius = fminf(fminf(0.07f, fminf(half.x, half.y) * 0.7f), length * 0.45f);
    NSMutableArray *rings = [NSMutableArray array];
    if (radius < 0.004f) return @[ end ];
    for (int i = 3; i >= 0; i--) {
        float angle = i * (float)M_PI / 6, back = radius * (1 - sinf(angle)) / length,
              inset = radius * (1 - cosf(angle));
        simd_float3 middle = centre + (inner - centre) * back,
                    scale = P(1 - inset / half.x, 1 - inset / half.y, 1);
        NSMutableArray *ring = [NSMutableArray arrayWithCapacity:end.count];
        for (NSUInteger j = 0; j < end.count; j++) {
            simd_float3 a = UNBOX(end[j]), p = a + (UNBOX(next[j]) - a) * back;
            [ring addObject:BOX(middle + (p - middle) * scale)];
        }
        [rings addObject:ring];
    }
    return rings;
}
static NSArray<NSArray<NSValue *> *> *Panel(CarMeshShell *shell, CarMeshSlot slot, float x, float roof,
                                            const Station *stations, NSUInteger count) {
    NSMutableArray *rings = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) {
        Station s = stations[i];
        [rings addObject:[CarMesh sectionX:x
                                         z:s.z
                                 halfWidth:s.width
                                       top:s.top
                                    bottom:s.bottom
                                     chine:0.43f
                                      roof:roof]];
    }
    NSMutableArray *skin = [NSMutableArray arrayWithObject:rings[0]];
    for (NSUInteger i = 1; i + 1 < count; i++) {
        NSArray *corner = rings[i], *prev = rings[i - 1], *next = rings[i + 1];
        NSMutableArray *before = [NSMutableArray array], *after = [NSMutableArray array],
                       *mid = [NSMutableArray array];
        for (NSUInteger j = 0; j < corner.count; j++) {
            simd_float3 c = UNBOX(corner[j]), a = c + (UNBOX(prev[j]) - c) * 0.24f,
                        b = c + (UNBOX(next[j]) - c) * 0.24f;
            [before addObject:BOX(a)];
            [after addObject:BOX(b)];
            [mid addObject:BOX((a + 2 * c + b) * 0.25f)];
        }
        [skin addObjectsFromArray:@[ before, mid, after ]];
    }
    [skin addObject:rings.lastObject];
    NSUInteger last = skin.count - 1;
    NSMutableArray *closed = [NSMutableArray arrayWithArray:RoundedEnd(skin[0], skin[1])];
    [closed addObjectsFromArray:[skin subarrayWithRange:NSMakeRange(1, last - 1)]];
    [closed addObjectsFromArray:RoundedEnd(skin[last], skin[last - 1]).reverseObjectEnumerator.allObjects];
    [shell loft:slot rings:closed endCap:nil];
    return skin;
}
#define PANEL(shell, slot, x, roof, ...)                                                                     \
    Panel(shell, slot, x, roof, (Station[]){__VA_ARGS__}, sizeof((Station[]){__VA_ARGS__}) / sizeof(Station))
#define S(z, w, b, t) {z, w, b, t}
static simd_float3 Graphics(GaragePaint paint) {
    simd_float3 c = GaragePaintRGB(paint);
    return simd_dot(c, P(0.299, 0.587, 0.114)) > 0.45f ? c * 0.16f + P(0.02, 0.03, 0.05)
                                                       : P(0.93, 0.95, 0.98);
}
static NSInteger LiveryStyle(CarPart frame) {
    return frame == CarPartVector ? 1 : frame == CarPartAtlas ? 2 : 0;
}
static simd_float3 AddonMount(CarPart part) {
    switch (part) {
    case CarPartPlow:
        return P(0, 0.51, -0.53);
    case CarPartFork:
        return P(0, 0.43, -0.68);
    case CarPartFlightDeck:
        return P(0, 0.61, 0.45);
    default:
        return P(0, 0.61, 0.49);
    }
}
static simd_float3 MotorMount(GarageDimensions *size) {
    return P(0, size.deckHeight - 0.015f, size.end - 0.42f);
}
static void WingSize(CarPart part, float *high, float *span) {
    *high = part == CarPartDoubleDeck ? 0.79f : 0.46f;
    *span = part == CarPartDoubleDeck ? 1.23f : 0.99f;
}
static NSArray<NSValue *> *FrontLights(CarPart part) {
    simd_float3 c, s;
    if (part == CarPartPlow) {
        c = P(0.62, 0.405, -0.665);
        s = P(0.24, 0.034, 0.057);
    } else if (part == CarPartFork) {
        c = P(0.77, 0.43, -0.873);
        s = P(0.24, 0.038, 0.032);
    } else {
        c = P(0.17, 0.366, -0.403);
        s = P(0.11, 0.027, 0.03);
    }
    return @[ BoxLight(P(-c.x, c.y, c.z), s), BoxLight(c, s) ];
}
static NSArray<NSValue *> *TailLamps(CarPart part) {
    if (part == CarPartFlightDeck)
        return @[
            BoxLight(P(-0.65, 0.487, 0.766), P(0.51, 0.038, 0.036)),
            BoxLight(P(0.65, 0.487, 0.766), P(0.51, 0.038, 0.036))
        ];
    if (part == CarPartTwinTail)
        return @[
            BoxLight(P(-0.76, 0.555, 0.87), P(0.48, 0.045, 0.042)),
            BoxLight(P(0.76, 0.555, 0.87), P(0.48, 0.045, 0.042))
        ];
    return @[ BoxLight(P(0, 0.411, 0.398), P(0.37, 0.029, 0.026)) ];
}
static NSArray<NSValue *> *Nozzles(CarPart part) {
    if (part == CarPartTwinJet)
        return @[ BoxNozzle(P(-0.30, 0.21, 0.78), 0.164), BoxNozzle(P(0.30, 0.21, 0.78), 0.164) ];
    if (part == CarPartReactor)
        return @[
            BoxNozzle(P(-0.34, 0.17, 0.76), 0.12), BoxNozzle(P(0, 0.35, 0.80), 0.23),
            BoxNozzle(P(0.34, 0.17, 0.76), 0.12)
        ];
    return @[ BoxNozzle(P(0, 0.14, 0.71), 0.147) ];
}
static void Pads(CarMeshShell *shell, simd_float3 mount, float span) {
    for (int side = -1; side <= 1; side += 2) {
        simd_float3 pad = mount + P(side * span, 0.025, 0);
        [shell box:CarMeshSlotMetal centre:pad size:P(0.18, 0.085, 0.16)];
        [shell box:CarMeshSlotAccent centre:pad + P(0, 0.047, 0) size:P(0.066, 0.018, 0.076)];
    }
}
// A continuous shoulder runs from the leading scoop to the rear light shelf.
// The arch follows the rolling radius, leaving the steering assembly independent.
static NSArray<NSValue *> *Shoulder(float side, float z, float inner, float outer, float base,
                                    float crown, float drop) {
    float x = side * inner, span = side * (outer - inner);
    return @[ B(x, base, z), B(x, crown - drop, z),
              B(x + span*.38, crown - drop*.21, z), B(x + span*.73, crown, z),
              B(x + span*.94, crown - .025, z), B(x + span, crown - .083, z),
              B(x + span, base, z) ];
}

static void AeroBody(CarMeshShell *shell, GarageDimensions *size, CarPart chassis) {
    float a = size.axle, x = size.track, width = size.tyreWidth * .5f;
    float outer = x + width + .047f, inner = size.bodyWidth * .47f;
    float waist = chassis == CarPartSprint ? .081f : chassis == CarPartVector ? .18f : .039f;
    float sill = size.deckHeight;
    for (int side = -1; side <= 1; side += 2) {
        NSMutableArray *rings = [NSMutableArray array];
        for (int end = -1; end <= 1; end += 2) {
            float r = end > 0 ? size.rearRadius : size.frontRadius;
            float z = end * a, h = 2 * r + .112f;
            for (int i = -5; i <= 5; i++) {
                float t = i / 5.f;
                float arch = r * (1 + sqrtf(fmaxf(0, 1 - t*t))) + .035f;
                float crown = h - .18f * t*t + .035f * t;
                [rings addObject:Shoulder(side, z + t*(r+.062f), inner, outer - .024f*t*t,
                                          arch, crown, fminf(.16f, (crown - arch)*.66f))];
            }
            if (end < 0) {
                [rings addObject:Shoulder(side, -.29f*a, inner, outer - waist, .22, sill + .165, .115)];
                [rings addObject:Shoulder(side, .14f*a, inner, outer - waist, .20, sill + .18, .076)];
            }
            // Stacked daylight blades in a recessed graphite bezel.
            float lip = z + end*(r + .062f), lamp = h - (end < 0 ? .307f : .237f);
            float span = outer - inner;
            [shell box:CarMeshSlotMetal centre:P(side*(inner + span*.55), lamp, lip)
                  size:P(span*.81, .108, .032)];
            if (end < 0) for (int i = 0; i < 2; i++)
                [shell box:CarMeshSlotGlow centre:P(side*(inner + span*.55), lamp + .026 - .046*i, lip + end*.017)
                      size:P(span*(.74 - .21*i), .019, .018)];
            if (end > 0) for (int i = -1; i <= 1; i++)
                [shell box:CarMeshSlotAccent centre:P(side*(outer - .19), h - .007 - i*i*.009, z + .077*i)
                      size:P(.164, .021, .023)];
        }
        [shell loft:CarMeshSlotPaint rings:rings endCap:nil];
        float f = size.frontRadius, r = size.rearRadius;
        float cheek = side * (inner + .075f);
        PANEL(shell, CarMeshSlotPaint, cheek, .61,
              S(-a-.36, .141, .29, .45), S(-a, .236, .34, sill+.18),
              S(-a*.4, .25, .41, sill+.22), S(.29*a, .29, .40, sill+.25),
              S(a, .28, .365, sill+.19), S(a+.30, .184, .32, sill+.11));
        // Dark wheel wells, a full-depth rocker and an inset intake.
        [shell box:CarMeshSlotMetal centre:P(side*(x - width - .075), .415, 0)
              size:P(.16, .40, a*1.98)];
        PANEL(shell, CarMeshSlotAccent, side*(outer - waist - .17), .84,
              S(-a+f+.074, .146, .135, .50), S(.14*a, .185, .129, sill+.062),
              S(a-r-.074, .172, .14, .57));
        [shell slab:CarMeshSlotMetal rootA:P(side*inner, .142, -a+f)
              rootB:P(side*inner, .142, a-r) tipA:P(side*outer, .125, -a+f+.06)
               tipB:P(side*outer, .125, a-r-.06) thickness:P(0, .048, 0)];
        [shell slab:CarMeshSlotPaint rootA:P(side*(outer - waist), .20, -.35*a)
              rootB:P(side*(outer - waist), .20, -.17*a)
               tipA:P(side*(outer - waist), sill+.062, .12*a)
               tipB:P(side*(outer - waist), sill+.062, .31*a) thickness:P(side*.043, 0, 0)];
    }
    float tail = a + size.rearRadius + .09f;
    PANEL(shell, CarMeshSlotMetal, 0, .96,
          S(a, inner*1.4, .26, sill), S(tail-.13, outer*.91, .21, sill+.008),
          S(tail, outer*.88, .325, sill-.043));
    for (int i = 0; i < 3; i++)
        [shell box:CarMeshSlotAccent centre:P(0, sill - .058 - .037*i, tail)
              size:P(outer*1.73, .021, .051)];
}

static void Frame(CarPart part, GarageDimensions *size, CarMeshShell *shell, CarMeshMarkings *markings,
                  simd_float3 ink, GaragePaint paint) {
    AeroBody(shell, size, part);
    float w = size.bodyWidth, h = size.deckHeight, end = size.end;
    PANEL(shell, CarMeshSlotMetal, 0, 0.91f, S(-end - 0.05, w * 0.61, 0.25, 0.39),
          S(-end * 0.64, w, 0.24, 0.41), S(end * 0.67, w, 0.24, 0.41), S(end + 0.05, w * 0.62, 0.25, 0.39));
    float core = part == CarPartAtlas ? w * 0.65f : w;
    NSArray *hull = PANEL(shell, CarMeshSlotPaint, 0, part == CarPartSprint ? 0.49f : 0.69f,
                          S(-end - 0.06, core * 0.47, 0.31, h * 0.89),
                          S(-end * 0.56, core * 0.88, 0.33, h + 0.05), S(-end * 0.12, core, 0.33, h + 0.13),
                          S(end * 0.34, core * 0.91, 0.33, h + 0.06), S(end + 0.05, core * 0.61, 0.32, h));
    if (markings) {
        CarMeshFace bonnet = CarMeshFaceRoof(hull[0], hull[1]);
        simd_float3 text = [CarMesh legible:GaragePaintRGB(paint) on:ink];
        [shell decal:[NSString stringWithFormat:@"%ld", (long)markings.number]
               color:text
               plate:&ink
              centre:bonnet.centre - P(0, 0, 0.03)
              normal:bonnet.normal
                  up:P(0, 0, -1)
              height:fminf(0.3f, bonnet.length * 0.5f)
            maxWidth:bonnet.rise * 0.85f];
    }
    if (part != CarPartSprint)
        for (int side = -1; side <= 1; side += 2) {
            float x = side * w * (part == CarPartAtlas ? 0.94f : 0.75f),
                  span = part == CarPartAtlas ? w * 0.32f : w * 0.40f;
            PANEL(shell, CarMeshSlotPaint, x, 0.74f, S(-end * 0.84, span * 0.55, 0.33, h - 0.09),
                  S(-end * 0.40, span, 0.31, h + 0.02), S(end * 0.24, span, 0.30, h + 0.08),
                  S(end * 0.78, span * 0.68, 0.31, h - 0.08));
            [shell box:CarMeshSlotGlow
                centre:P(x + side * span * 0.63, h - 0.085, -end * 0.28)
                  size:P(0.035, 0.025, end * 0.49)];
            for (int i = 0; i < 3; i++)
                [shell box:CarMeshSlotMetal
                    centre:P(x, h + 0.055, end * 0.10 + i * 0.083)
                      size:P(span, 0.041, 0.039)];
        }
    PANEL(shell, CarMeshSlotPaint, 0, .74,
          S(-end-.16, w*.74, .34, h+.02), S(-end*.73, w*.93, .38, h+.14),
          S(-end*.44, w*.72, .40, h+.18));
    float glassWidth = core * (part == CarPartAtlas ? 1.04f : 1.01f),
          rise = part == CarPartSprint ? 0.439f : 0.493f, nose = -end * 0.87f, tail = end * 0.67f,
          sill = h + 0.04f, crown = h + rise + 0.015f;
    shell.mapping = ^simd_float2(simd_float3 p, simd_float3 n, simd_float3 c) {
        return (simd_float2){(p.z - nose) / (tail - nose), (p.y - sill) / (crown - sill)};
    };
    NSArray *canopy =
        PANEL(shell, CarMeshSlotGlass, 0, 0.34f, S(nose, glassWidth * 0.66, sill, h + 0.10),
              S(-end * 0.27, glassWidth, h + 0.09, h + rise),
              S(-end * 0.02, glassWidth * 0.94, h + 0.09, crown),
              S(end * .26, glassWidth * .77, sill, crown - .08), S(tail, glassWidth * .36, sill, h + .14));
    shell.mapping = nil;
    float bow = -end * 0.27f;
    NSMutableArray *bowRings = [NSMutableArray array];
    for (int side = -1; side <= 1; side += 2) {
        float z = bow + side * 0.028f;
        NSUInteger i = 1;
        while (i < canopy.count && UNBOX(canopy[i][0]).z < z) i++;
        NSArray *a = canopy[i - 1], *b = canopy[i];
        float az = UNBOX(a[0]).z, bz = UNBOX(b[0]).z, t = (z - az) / (bz - az);
        NSMutableArray *ring = [NSMutableArray array];
        for (NSUInteger j = 0; j < a.count; j++) {
            simd_float3 p = UNBOX(a[j]) + (UNBOX(b[j]) - UNBOX(a[j])) * t;
            [ring addObject:B(p.x * 1.025f, p.y + 0.009f, z)];
        }
        [bowRings addObject:ring];
    }
    [shell loft:CarMeshSlotAccent rings:bowRings endCap:nil];
    for (int side = -1; side <= 1; side += 2)
        [shell box:CarMeshSlotAccent
            centre:P(side * glassWidth, h + 0.10, -end * 0.27)
              size:P(0.09, 0.046, end * 0.56)];
}
static void Front(CarPart part, CarMeshShell *shell) {
    if (part == CarPartPlow) {
        PANEL(shell, CarMeshSlotPaint, 0, 0.74f, S(-0.72, 0.68, 0.27, 0.40), S(-0.63, 0.99, 0.25, 0.56),
              S(-0.46, 0.87, 0.26, 0.66), S(-0.26, 0.48, 0.27, 0.62), S(0.14, 0.30, 0.32, 0.51));
        PANEL(shell, CarMeshSlotMetal, 0, 0.74f, S(-0.731, 0.46, 0.28, 0.35), S(-0.62, 0.53, 0.27, 0.43));
    } else if (part == CarPartFork) {
        PANEL(shell, CarMeshSlotMetal, 0, 0.74f, S(-0.61, 0.91, 0.29, 0.41), S(-0.46, 0.86, 0.31, 0.48),
              S(0.14, 0.29, 0.32, 0.50));
        for (int side = -1; side <= 1; side += 2) {
            PANEL(shell, CarMeshSlotPaint, side * 0.77f, 0.74f, S(-0.87, 0.26, 0.31, 0.47),
                  S(-0.69, 0.39, 0.29, 0.61), S(-0.45, 0.28, 0.32, 0.67));
            [shell box:CarMeshSlotAccent centre:P(side * 0.77, 0.603, -0.60) size:P(0.16, 0.038, 0.17)];
        }
    } else {
        PANEL(shell, CarMeshSlotPaint, 0, 0.63f, S(-0.40, 0.31, 0.28, 0.39), S(-0.29, 0.54, 0.28, 0.44),
              S(0.14, 0.37, 0.30, 0.52));
        [shell box:CarMeshSlotMetal centre:P(0, 0.29, -0.22) size:P(0.86, 0.099, 0.22)];
    }
    for (int side = -1; side <= 1; side += 2) {
        float reach = part == CarPartNeedle ? .40f : part == CarPartPlow ? .73f : .89f;
        float edge = part == CarPartNeedle ? .77f : .95f;
        [shell slab:CarMeshSlotMetal rootA:P(0, .235, -.03) rootB:P(0, .235, -reach)
               tipA:P(side*edge, .19, -.04) tipB:P(side*edge, .19, -reach*.75)
          thickness:P(0, .045, 0)];
        [shell slab:CarMeshSlotAccent rootA:P(side*.16, .43, -.04) rootB:P(side*.17, .36, -reach*.74)
               tipA:P(side*edge, .22, -.04) tipB:P(side*edge, .22, -reach*.71)
          thickness:P(0, .065, 0)];
        [shell slab:CarMeshSlotGlow rootA:P(side*.18, .39, -reach*.76) rootB:P(side*.18, .39, -reach*.72)
               tipA:P(side*edge, .235, -reach*.74) tipB:P(side*edge, .235, -reach*.70)
          thickness:P(0, .028, 0)];
    }
    for (NSValue *v in FrontLights(part)) {
        CarMeshHeadlightMount m;
        [v getValue:&m size:sizeof(m)];
        [shell box:CarMeshSlotGlow centre:m.centre size:m.size];
    }
    CarSlot attachment;
    if (CarPartAttachment(part, &attachment)) Pads(shell, AddonMount(part), 0.33f);
}
static void Rear(CarPart part, CarMeshShell *shell) {
    float aft = part == CarPartCutTail ? .39f : part == CarPartFlightDeck ? .76f : .86f;
    float span = part == CarPartCutTail ? .45f : .90f;
    PANEL(shell, CarMeshSlotMetal, 0, .93, S(-.03, span * .74, .19, .37),
          S(aft * .74, span, .19, .39), S(aft, span * .93, .265, .36));
    for (int i = -3; i <= 3; i++) {
        float x = i * span * .28f;
        [shell slab:CarMeshSlotAccent rootA:P(x, .325, .05) rootB:P(x, .33, aft)
               tipA:P(x * 1.09, .12, .17) tipB:P(x * 1.09, .13, aft + .025)
          thickness:P(.032, 0, 0)];
    }
    if (part == CarPartFlightDeck) {
        PANEL(shell, CarMeshSlotPaint, 0, 0.74f, S(-0.13, 0.35, 0.31, 0.50), S(0.19, 0.65, 0.26, 0.59),
              S(0.50, 1.04, 0.30, 0.65), S(0.76, 0.85, 0.37, 0.55));
        for (int side = -1; side <= 1; side += 2)
            [shell box:CarMeshSlotAccent centre:P(side * 0.76, 0.585, 0.63) size:P(0.13, 0.074, 0.24)];
    } else if (part == CarPartTwinTail) {
        PANEL(shell, CarMeshSlotMetal, 0, 0.74f, S(-0.14, 0.31, 0.31, 0.54), S(0.54, 0.84, 0.28, 0.46));
        for (int side = -1; side <= 1; side += 2)
            PANEL(shell, CarMeshSlotPaint, side * 0.76f, 0.74f, S(0.37, 0.29, 0.34, 0.57),
                  S(0.60, 0.38, 0.30, 0.74), S(0.86, 0.26, 0.38, 0.66));
        [shell box:CarMeshSlotAccent centre:P(0, 0.53, 0.49) size:P(1.16, 0.17, 0.27)];
    } else
        PANEL(shell, CarMeshSlotPaint, 0, 0.74f, S(-0.13, 0.45, 0.31, 0.48), S(0.16, 0.49, 0.27, 0.52),
              S(0.39, 0.31, 0.34, 0.44));
    CarSlot attachment;
    if (CarPartAttachment(part, &attachment)) Pads(shell, AddonMount(part), 0.49f);
}
static void Splitter(CarPart part, CarMeshShell *shell) {
    if (part == CarPartDivePlanes) {
        [shell box:CarMeshSlotMetal centre:P(0, 0.073, -0.04) size:P(1.54, 0.073, 0.17)];
        for (int side = -1; side <= 1; side += 2) {
            PANEL(shell, CarMeshSlotPaint, side * 0.88f, 0.74f, S(-0.46, 0.27, 0.09, 0.14),
                  S(-0.25, 0.39, 0.11, 0.19), S(0.12, 0.24, 0.15, 0.21));
            [shell box:CarMeshSlotAccent centre:P(side * 1.20, 0.22, -0.21) size:P(0.07, 0.17, 0.24)];
        }
    } else {
        PANEL(shell, CarMeshSlotPaint, 0, 0.92f, S(-0.42, 0.58, 0.07, 0.12), S(-0.29, 1.07, 0.08, 0.14),
              S(0.10, 0.78, 0.11, 0.16));
        [shell box:CarMeshSlotAccent centre:P(0, 0.135, -0.34) size:P(0.71, 0.025, 0.085)];
    }
}
static void Wing(CarPart part, CarMeshShell *shell, CarMeshMarkings *markings, GaragePaint paint) {
    shell.plain = YES;
    float high, span;
    WingSize(part, &high, &span);
    for (int side = -1; side <= 1; side += 2) {
        [shell slab:CarMeshSlotMetal
                rootA:P(side * 0.49, 0.03, -0.07)
                rootB:P(side * 0.49, 0.03, 0.08)
                 tipA:P(side * 0.71, high, 0.06)
                 tipB:P(side * 0.71, high, 0.24)
            thickness:P(0.046, 0, 0)];
        [shell slab:CarMeshSlotAccent rootA:P(side * span * .94, high - .14, -.07)
              rootB:P(side * span * .94, high - .14, .29)
               tipA:P(side * span * 1.08, high + .17, .18)
               tipB:P(side * span * 1.08, high + .17, .48) thickness:P(.058, 0, 0)];
    }
    NSArray *blade =
        PANEL(shell, CarMeshSlotPaint, 0, 1, S(-0.11, span * 0.82, high, high + 0.07),
              S(0.05, span, high + 0.015, high + 0.09), S(0.40, span * 0.92, high + 0.041, high + 0.07));
    if (markings) {
        CarMeshFace top = CarMeshFaceRoof(blade[blade.count - 2], blade.lastObject);
        [shell decal:markings.maker
               color:Graphics(paint)
               plate:NULL
              centre:top.centre
              normal:top.normal
                  up:P(0, 0, -1)
              height:top.length * 0.62f
            maxWidth:top.rise * 0.7f];
    }
    if (part == CarPartDoubleDeck)
        PANEL(shell, CarMeshSlotPaint, 0, 1, S(-0.04, 0.74, 0.34, 0.41), S(0.12, 0.93, 0.35, 0.43),
              S(0.36, 0.84, 0.36, 0.42));
}
static NSArray<NSValue *> *NozzleRing(simd_float3 p, float radius, float depth, float scale) {
    NSMutableArray *ring = [NSMutableArray array];
    for (int i = 0; i < 16; i++) {
        float a = i * 2 * (float)M_PI / 16;
        [ring addObject:BOX(p + P(cosf(a) * radius * scale, sinf(a) * radius * scale, depth))];
    }
    return ring;
}
static void Motor(CarPart part, CarMeshShell *shell) {
    float width = part == CarPartPulse ? 0.24f : 0.47f;
    PANEL(shell, CarMeshSlotMetal, 0, 0.74f, S(-0.35, width * 0.8, -0.035, 0.12),
          S(0.64, width, -0.03, 0.16));
    if (part == CarPartReactor) {
        PANEL(shell, CarMeshSlotPaint, 0, 0.74f, S(-0.31, 0.30, 0.07, 0.22), S(-0.12, 0.38, 0.04, 0.61),
              S(0.36, 0.39, 0.08, 0.56), S(0.59, 0.31, 0.08, 0.47));
        for (int side = -1; side <= 1; side += 2)
            [shell box:CarMeshSlotGlow centre:P(side * 0.235, 0.557, 0.16) size:P(0.039, 0.075, 0.30)];
    }
    for (NSValue *v in Nozzles(part)) {
        CarMeshExhaust n;
        [v getValue:&n size:sizeof(n)];
        simd_float3 p = n.position;
        float r = n.radius;
        [shell loft:CarMeshSlotStainless
              rings:@[
                  NozzleRing(p, r, -0.94, 0.64), NozzleRing(p, r, -0.71, 1.14), NozzleRing(p, r, -0.27, 1.19),
                  NozzleRing(p, r, -0.14, 0.91)
              ]
             endCap:nil];
        [shell loft:CarMeshSlotStainless
              rings:@[
                  NozzleRing(p, r, -0.25, 0.92), NozzleRing(p, r, -0.075, 1.03), NozzleRing(p, r, -0.02, 0.98)
              ]
             endCap:nil];
        [shell loft:CarMeshSlotGlow
              rings:@[ NozzleRing(p, r, -0.069, 0.76), NozzleRing(p, r, -0.014, 0.73) ]
             endCap:nil];
        [shell loft:CarMeshSlotMetal
              rings:@[ NozzleRing(p, r, -0.027, 0.35), NozzleRing(p, r, -0.009, 0.31) ]
             endCap:nil];
    }
}
static SCNNode *MakePart(CarPart part, GarageDimensions *size, GaragePaint paint, CarPart chassis,
                         CarMeshMarkings *markings, const CarLivery *livery, simd_float3 light) {
    CarMeshShell *shell = [CarMeshShell new];
    CarSlot slot = CarPartSlot(part);
    simd_float3 ink = livery ? livery->color : Graphics(paint);
    BOOL body = slot == CarSlotFrame || slot == CarSlotFront || slot == CarSlotRear;
    CarLivery bodyLivery = {livery ? livery->style : LiveryStyle(chassis), ink};
    if (body) shell.origin = P(0, 0, slot == CarSlotFront ? -size.end : slot == CarSlotRear ? size.end : 0);
    switch (slot) {
    case CarSlotFrame:
        Frame(part, size, shell, markings, ink, paint);
        break;
    case CarSlotFront:
        Front(part, shell);
        break;
    case CarSlotRear:
        Rear(part, shell);
        break;
    case CarSlotMotor:
        Motor(part, shell);
        break;
    case CarSlotSplitter:
        Splitter(part, shell);
        break;
    case CarSlotWing:
        Wing(part, shell, markings, paint);
        break;
    case CarSlotWheels:
        break;
    }
    return Node(CarPartString(part), shell, paint, YES, body ? &bodyLivery : NULL, light);
}
static SCNNode *Suspension(GarageDimensions *size) {
    CarMeshShell *shell = [CarMeshShell new];
    for (NSNumber *v in WheelPositionAllCases()) {
        WheelPosition position = (WheelPosition)v.integerValue;
        float side = WheelPositionSide(position), z = WheelPositionIsFront(position) ? -size.axle : size.axle,
              radius = WheelPositionIsFront(position) ? size.frontRadius : size.rearRadius,
              hub = side * (size.track - size.tyreWidth * 0.42f), root = side * size.bodyWidth * 0.65f;
        float deltas[] = {-0.19f, 0.17f}, heights[] = {0.36f, 0.44f};
        for (int i = 0; i < 2; i++)
            [shell slab:CarMeshSlotMetal
                    rootA:P(root, heights[i], z + deltas[i] - 0.065)
                    rootB:P(root, heights[i], z + deltas[i] + 0.065)
                     tipA:P(hub, radius, z - 0.046)
                     tipB:P(hub, radius, z + 0.046)
                thickness:P(0, 0.036, 0)];
    }
    return Node(@"suspension", shell, CarSlotFactoryPaint(CarSlotFrame), YES, NULL, P(0.27, 0.87, 1));
}
static NSArray<NSValue *> *WheelRing(float x, float radius, int segments) {
    NSMutableArray *ring = [NSMutableArray arrayWithCapacity:segments];
    for (int i = 0; i < segments; i++) {
        float angle = i * 2 * (float)M_PI / segments;
        [ring addObject:BOX(MeshWheelRingPoint(x, radius, MeshWheelRingDirection(angle)))];
    }
    return ring;
}
// Joins two rings with the faces turned toward the axle, for the inside of a rim.
static void Bore(CarMeshShell *shell, CarMeshSlot slot, NSArray<NSValue *> *a, NSArray<NSValue *> *b) {
    MeshRingStrip(a.count, ^(NSUInteger i, NSUInteger j) {
        simd_float3 p = UNBOX(a[i]), q = UNBOX(a[j]), r = UNBOX(b[j]), t = UNBOX(b[i]),
                    centre = (p + q + r + t) / 4;
        [shell quad:slot a:p b:q c:r d:t from:centre + P(0, centre.y, centre.z)];
    });
}
static SCNNode *Wheel(CarPart part, float radius, float width, GaragePaint paint, float inboard) {
    CarMeshShell *shell = [CarMeshShell new], *brake = [CarMeshShell new];
    const int segments = 32;
    float back = inboard * width * 0.51f;
    [brake loft:CarMeshSlotMetal
          rings:@[
              WheelRing(back + inboard * 0.030f, radius * 0.60f, segments),
              WheelRing(back + inboard * 0.052f, radius * 0.60f, segments)
          ]
         endCap:nil];
    [brake loft:CarMeshSlotMetal
          rings:@[
              WheelRing(back, radius * 0.27f, segments),
              WheelRing(back + inboard * 0.13f, radius * 0.21f, segments)
          ]
         endCap:nil];
    for (int side = -1; side <= 1; side += 2) {
        float inner = side * width * 0.43f, outer = side * width * 0.51f,
              rim = radius * (part == CarPartAero ? 0.78f : 0.68f);
        // The barrel ends in a rolled lip, and the face behind it is a shallow dish rising to
        // the hub, so the wheel shows a turning gradient instead of one flat disc.
        NSArray *lip = WheelRing(outer + side * 0.008f, rim * 0.93f, segments),
                *well = WheelRing(outer - side * 0.028f, rim * 0.85f, segments);
        [shell loft:CarMeshSlotPaint
              rings:@[ WheelRing(inner, rim, segments), WheelRing(outer, rim * 0.97f, segments), lip ]
             endCap:nil];
        Bore(shell, CarMeshSlotPaint, lip, well);
        [shell loft:CarMeshSlotPaint rings:@[ well, WheelRing(outer, radius * 0.31f, segments) ] endCap:nil];
        if (side == inboard) continue;
        Bore(shell, CarMeshSlotGlow, WheelRing(outer + side * .012f, rim * .96f, segments),
             WheelRing(outer + side * .013f, rim * .91f, segments));
        [shell loft:CarMeshSlotMetal
              rings:@[
                  WheelRing(outer, radius * 0.30f, segments),
                  WheelRing(outer + side * 0.034f, radius * 0.25f, segments)
              ]
             endCap:nil];
        [shell loft:CarMeshSlotAccent
              rings:@[
                  WheelRing(outer + side * 0.034f, radius * 0.15f, 6),
                  WheelRing(outer + side * 0.066f, radius * 0.12f, 6)
              ]
             endCap:nil];
        int spokes = part == CarPartSlick ? 9 : part == CarPartAero ? 12 : 7;
        for (int i = 0; i < spokes; i++) {
            float angle = 2 * (float)M_PI * i / spokes;
            simd_float3 along = P(0, cosf(angle), sinf(angle)), across = P(0, -sinf(angle), cosf(angle)),
                        root = along * radius * 0.2f + P(outer + side * 0.022f, 0, 0),
                        tip = (along * .92f + across * .24f) * rim + P(outer + side * .009f, 0, 0);
            [shell slab:CarMeshSlotStainless
                    rootA:root - across * radius * .042f
                    rootB:root + across * radius * .042f
                     tipA:tip - across * radius * .085f
                     tipB:tip + across * radius * .029f
                thickness:P(0.012, 0, 0)];
        }
    }
    SCNNode *node = Node(CarPartString(part), shell, paint, NO, NULL, P(0.27, 0.87, 1));
    SCNMaterial *steel = [CarMesh steel];
    [node
        addChildNode:[SCNNode
                         nodeWithGeometry:[brake geometryMaterials:@[ steel, steel, steel, steel, steel ]]]];
    CarMeshShell *tyre = [CarMeshShell new];
    tyre.mapping = ^simd_float2(simd_float3 p, simd_float3 n, simd_float3 centre) {
        float middle = atan2f(centre.z, centre.y), angle = atan2f(p.z, p.y);
        if (angle - middle > M_PI)
            angle -= 2 * (float)M_PI;
        else if (middle - angle > M_PI)
            angle += 2 * (float)M_PI;
        return (simd_float2){angle / (2 * (float)M_PI), p.x / width + 0.5f};
    };
    // Bead, bulging sidewall, two shoulder bands and the crown: each band turns little enough
    // from the last for the shell to shade the carcass as one round section. Mud lugs run out
    // over the upper shoulder; a road tread stays on the crown.
    BOOL lugged = part == CarPartWideTrack;
    static const float profile[][2] = {
        {0.49f, 0.73f}, {0.52f, 0.85f}, {0.47f, 0.935f}, {0.37f, 0.985f}, {0, 1}};
    const int bands = sizeof(profile) / sizeof(profile[0]) - 1;
    for (int side = -1; side <= 1; side += 2)
        for (int k = 0; k < bands; k++) {
            NSArray *low = WheelRing(side * width * profile[k][0], radius * profile[k][1], segments),
                    *high = WheelRing(side * width * profile[k + 1][0], radius * profile[k + 1][1], segments);
            MeshRingStrip(segments, ^(NSUInteger i, NSUInteger j) {
                [tyre quad:k >= bands - (lugged ? 2 : 1) ? CarMeshSlotPaint : CarMeshSlotMetal
                         a:UNBOX(low[i])
                         b:UNBOX(low[j])
                         c:UNBOX(high[j])
                         d:UNBOX(high[i])
                      from:P(0, 0, 0)];
            });
        }
    SCNMaterial *rubber = [CarMesh rubber:nil pitch:0 around:radius],
                *tread = lugged ? [CarMesh rubber:ProceduralTextures.tyreLugs
                                            pitch:ProceduralTexturesTyreLugPitch
                                           around:radius]
                                : [CarMesh rubber:ProceduralTextures.tyreTread
                                            pitch:ProceduralTexturesTyreTreadPitch
                                           around:radius];
    [node
        addChildNode:[SCNNode
                         nodeWithGeometry:[tyre
                                              geometryMaterials:@[ tread, rubber, rubber, rubber, rubber ]]]];
    return node;
}
@implementation GarageMesh
+ (CarModel *)build:(GarageBuild *)build
               glow:(simd_float3)glow
           markings:(CarMeshMarkings *)markings
             livery:(const CarLivery *)livery {
    GarageDimensions *size = [[GarageDimensions alloc] initWithBuild:build];
    SCNNode *car = [SCNNode node], *ground = [SCNNode node];
    ground.simdPosition = P(0, -CarMeshAxleHeight, 0);
    [car addChildNode:ground];
    CarPart chassis = CarPartSprint;
    [build partAt:CarSlotFrame result:&chassis];
    SCNNode *frame =
        MakePart(chassis, size, [build paintFor:CarSlotFrame wheel:nil], chassis, markings, livery, glow);
    [ground addChildNode:frame];
    for (NSNumber *item in @[ @(CarSlotFront), @(CarSlotRear), @(CarSlotMotor) ]) {
        CarSlot slot = (CarSlot)item.integerValue;
        CarPart part;
        if (![build partAt:slot result:&part]) continue;
        SCNNode *node =
            MakePart(part, size, [build paintFor:slot wheel:nil], chassis, markings, livery, glow);
        node.simdPosition = slot == CarSlotFront  ? P(0, 0, -size.end)
                            : slot == CarSlotRear ? P(0, 0, size.end)
                                                  : MotorMount(size);
        [frame addChildNode:node];
        CarSlot socket;
        if (CarPartAttachment(part, &socket)) {
            SCNNode *mount = [SCNNode node];
            mount.name = [CarSlotString(socket) stringByAppendingString:@"-mount"];
            mount.simdPosition = AddonMount(part);
            [node addChildNode:mount];
            CarPart addon;
            if ([build partAt:socket result:&addon])
                [mount addChildNode:MakePart(addon, size, [build paintFor:socket wheel:nil], chassis,
                                             markings, livery, glow)];
        }
    }
    CarPart motor = CarPartPulse;
    [build partAt:CarSlotMotor result:&motor];
    NSMutableArray *exhausts = [NSMutableArray array];
    for (NSValue *v in Nozzles(motor)) {
        CarMeshExhaust n;
        [v getValue:&n size:sizeof(n)];
        [exhausts addObject:BoxNozzle(n.position + MotorMount(size) + ground.simdPosition, n.radius)];
    }
    [car addChildNode:[CarMesh makeFlames:exhausts glow:glow]];
    CarPart rear = CarPartCutTail;
    [build partAt:CarSlotRear result:&rear];
    simd_float3 tailEnd = P(0, -CarMeshAxleHeight, size.end);
    NSMutableArray *lamps = [NSMutableArray array];
    for (NSValue *v in TailLamps(rear)) {
        CarMeshLamp l;
        [v getValue:&l size:sizeof(l)];
        [lamps addObject:BoxLight(l.centre + tailEnd, l.size)];
    }
    float inner = size.bodyWidth * .47f;
    float span = size.track + size.tyreWidth * .5f + .047f - inner;
    for (int side = -1; side <= 1; side += 2) {
        float x = side * (inner + span * .55f), y = size.rearRadius * 2 - .125f - CarMeshAxleHeight;
        float z = size.axle + size.rearRadius + .081f;
        [lamps addObject:BoxLight(P(x, y, z), P(span * .76, .033, .018))];
        [lamps addObject:BoxLight(P(x + side * span * .354, y - .026, z), P(.041, .05, .018))];
    }
    CarPart wing;
    if ([build partAt:CarSlotWing result:&wing]) {
        float high, span;
        WingSize(wing, &high, &span);
        [lamps addObject:BoxLight(P(0, high + 0.055, 0.412) + tailEnd + AddonMount(rear),
                                  P(span * 1.56, 0.026, 0.024))];
    }
    [car addChildNode:[CarMesh makeTailLights:lamps]];
    [ground addChildNode:Suspension(size)];
    NSMutableArray *wheels = [NSMutableArray array], *radii = [NSMutableArray array];
    CarPart wheelPart = CarPartSlick;
    [build partAt:CarSlotWheels result:&wheelPart];
    for (NSNumber *n in WheelPositionAllCases()) {
        WheelPosition position = (WheelPosition)n.integerValue;
        float radius = WheelPositionIsFront(position) ? size.frontRadius : size.rearRadius,
              side = WheelPositionSide(position);
        SCNNode *wheel =
            Wheel(wheelPart, radius, size.tyreWidth, [build paintFor:CarSlotWheels wheel:n], -side);
        wheel.name = WheelPositionString(position);
        wheel.simdPosition = P(side * size.track, radius - CarMeshAxleHeight,
                               WheelPositionIsFront(position) ? -size.axle : size.axle);
        [car addChildNode:wheel];
        [wheels addObject:wheel];
        [radii addObject:@(radius)];
    }
    CarPart front = CarPartNeedle;
    [build partAt:CarSlotFront result:&front];
    simd_float3 offset = P(0, -CarMeshAxleHeight, -size.end);
    NSMutableArray *mounts = [NSMutableArray array];
    for (NSValue *v in FrontLights(front)) {
        CarMeshHeadlightMount m;
        [v getValue:&m size:sizeof(m)];
        [mounts addObject:BoxLight(m.centre + offset, m.size)];
    }
    return [[CarModel alloc] initWithNode:car wheels:wheels radii:radii headlightMounts:mounts];
}
+ (SCNNode *)preview:(CarPart)part {
    GarageBuild *build = [GarageBuild new];
    [build equip:@(part) at:CarPartSlot(part)];
    GarageDimensions *size = [[GarageDimensions alloc] initWithBuild:build];
    if (CarPartSlot(part) == CarSlotWheels)
        return Wheel(part, size.rearRadius, size.tyreWidth, CarSlotFactoryPaint(CarSlotWheels), 1);
    CarPart chassis = CarPartSprint;
    [build partAt:CarSlotFrame result:&chassis];
    SCNNode *node =
        MakePart(part, size, CarSlotFactoryPaint(CarPartSlot(part)), chassis, nil, NULL, P(0.27, 0.87, 1));
    if (CarPartSlot(part) == CarSlotRear) [node addChildNode:[CarMesh makeTailLights:TailLamps(part)]];
    return node;
}
@end
