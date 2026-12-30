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
    SCNNode *node = [shell finishNodeWithMaterials:[CarMesh materialsPaint:color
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
        return P(0, 0, -.51);
    case CarPartFork:
        return P(0, 0, -.64);
    case CarPartFlightDeck:
        return P(0, .60, .45);
    default:
        return P(0, .60, .49);
    }
}
static simd_float3 MotorMount(GarageDimensions *size) {
    return P(0, size.deckHeight - 0.015f, size.end - 0.42f);
}
static void WingSize(CarPart part, float *high, float *span) {
    *high = part == CarPartDoubleDeck ? 0.59f : 0.39f;
    *span = part == CarPartDoubleDeck ? 1.02f : .91f;
}
static float BumperHalfWidth(GarageDimensions *size) {
    return size.track + size.tyreWidth * .5f;
}
static float FenderWidth(GarageDimensions *size) {
    return BumperHalfWidth(size) + .047f;
}
// Leave the same clear central channel for every swappable motor, including
// the twin jet's 0.30 m offset and 0.164 m radius plus its steel rim.
static const float ExhaustClearance = .50f;
static float HoodHalfWidth(GarageDimensions *size) {
    return fmaxf(.374f, size.bodyWidth * .47f);
}
// The light bezels and the beam origins share the same points on the fenders.
static NSArray<NSValue *> *FrontLights(GarageDimensions *size) {
    float inner = HoodHalfWidth(size);
    float span = FenderWidth(size) - inner;
    float x = inner + span * .55f, y = size.frontRadius * 2 - .195f;
    float z = -size.axle - size.frontRadius - .138f;
    simd_float3 blade = P(span * .69, .031, .016);
    return @[ BoxLight(P(-x, y, z), blade), BoxLight(P(x, y, z), blade) ];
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
              B(x + span*.94, crown - .021, z), B(x + span, crown - fminf(.079f, (crown-base)*.72f), z),
              B(x + span, base, z) ];
}

static void AeroBody(CarMeshShell *shell, GarageDimensions *size, CarPart chassis) {
    float a = size.axle, x = size.track, width = size.tyreWidth * .5f;
    float outer = FenderWidth(size), inner = HoodHalfWidth(size);
    float waist = chassis == CarPartSprint ? .081f : chassis == CarPartVector ? .18f : .039f;
    float sill = size.deckHeight;
    for (int side = -1; side <= 1; side += 2) {
        NSMutableArray *rings = [NSMutableArray array];
        for (int end = -1; end <= 1; end += 2) {
            float r = end > 0 ? size.rearRadius : size.frontRadius;
            float z = end * a, h = 2 * r + .112f;
            float opening = end < 0 ? inner : ExhaustClearance;
            for (int i = -5; i <= 5; i++) {
                float t = i / 5.f;
                float arch = r * (1 + sqrtf(fmaxf(0, 1 - t*t))) + .035f;
                float crown = h - .18f * t*t + .035f * t;
                [rings addObject:Shoulder(side, z + t*(r+.062f), opening, outer - .024f*t*t,
                                          arch, crown, fminf(.16f, (crown - arch)*.66f))];
            }
            if (end < 0) {
                [rings addObject:Shoulder(side, -.29f*a, inner, outer - waist, .22, sill + .165, .115)];
                [rings addObject:Shoulder(side, .14f*a, inner, outer - waist, .20, sill + .18, .076)];
                continue;
            }
            float lip = z + r + .062f, span = outer - opening;
            [shell box:CarMeshSlotMetal centre:P(side*(opening + span*.55), h - .237, lip+.057)
                  size:P(span*.81, .108, .032)];
        }
        [shell loft:CarMeshSlotPaint rings:rings endCap:nil];
        float f = size.frontRadius, r = size.rearRadius;
        // Tie the sills to the lower ends of both arches, clear of the rolling tires.
        float front = -a + f + .062f, rear = a - r - .062f;
        float belt = outer - waist;
        [shell box:CarMeshSlotMetal centre:P(side*(x - width - .075), .415, 0)
              size:P(.16, .40, a*1.98)];
        [shell loft:CarMeshSlotPaint rings:@[
            Shoulder(side, front, inner, outer-.028, .17, f+.18, .045),
            Shoulder(side, front*.57, inner, belt, .16, sill+.11, .073),
            Shoulder(side, rear*.38, inner, belt, .16, sill+.12, .073),
            Shoulder(side, rear, inner, outer-.028, .17, r+.18, .045)
        ] endCap:nil];
        [shell slab:CarMeshSlotAccent rootA:P(side*inner, .142, front)
              rootB:P(side*inner, .142, rear) tipA:P(side*outer, .125, front+.045)
               tipB:P(side*outer, .125, rear-.045) thickness:P(0, .048, 0)];
        // A swept inlet feeds the rear wheel well. Its outer lip follows the rising shoulder.
        [shell slab:CarMeshSlotMetal rootA:P(side*(belt-.01), .251, rear*.28)
              rootB:P(side*(outer-.08), .222, rear*.92)
               tipA:P(side*belt, sill+.018, -a*.047)
               tipB:P(side*(outer-.06), sill+.054, rear*.69) thickness:P(side*.034, 0, 0)];
        [shell slab:CarMeshSlotPaint rootA:P(side*(outer-.07), .188, rear*.79)
              rootB:P(side*(outer-.05), .188, rear*.94)
               tipA:P(side*(outer-.057), sill+.083, rear*.54)
               tipB:P(side*(outer-.043), sill+.092, rear*.72) thickness:P(side*.036, 0, 0)];
        for (int j = 0; j < 3; j++) {
            float dz = j * rear * .105f;
            [shell slab:CarMeshSlotAccent rootA:P(side*(belt+.014), .27, rear*.36+dz)
                  rootB:P(side*(belt+.014), .27, rear*.41+dz)
                   tipA:P(side*(belt+.046), sill-.015, rear*.11+dz)
                   tipB:P(side*(belt+.046), sill-.015, rear*.16+dz) thickness:P(.014, 0, 0)];
        }
        // Continue each arch down into the bumper instead of ending at the axle line.
        for (int end = -1; end <= 1; end += 2) {
            float radius = end < 0 ? f : r, lip = end*(a + radius + .062f);
            float opening = end < 0 ? inner : ExhaustClearance;
            float top = 2*radius - (end < 0 ? .12f : .07f);
            [shell loft:CarMeshSlotPaint rings:@[
                Shoulder(side, lip - end*.022, opening, outer-.043, .162, radius+.059, .05),
                Shoulder(side, lip + end*.005, opening, outer-.064, .165, top, .042),
                Shoulder(side, lip + end*.062, opening, outer-.148, .214, top-.065, .04)
            ] endCap:nil];
            // The dark lower return folds under the sill and carries the cooling slats.
            [shell slab:CarMeshSlotAccent rootA:P(side*opening, .156, lip+end*.074)
                  rootB:P(side*opening, .156, lip-end*.018)
                   tipA:P(side*(outer-.088), .146, lip+end*.079)
                   tipB:P(side*(outer-.043), .146, lip-end*.019) thickness:P(0, .043, 0)];
            float vent = side*(opening+(outer-opening)*.64f);
            float ventWidth = (outer-opening)*.42f;
            [shell box:CarMeshSlotMetal centre:P(vent, .318, lip+end*.059)
                  size:P(ventWidth, .133, .034)];
            for (int j = -1; j <= 1; j += 2)
                [shell box:CarMeshSlotAccent centre:P(vent, .319+j*.025, lip+end*.078)
                      size:P(ventWidth*.95, .014, .016)];
        }
    }
    for (NSValue *v in FrontLights(size)) {
        CarMeshHeadlightMount light;
        [v getValue:&light size:sizeof(light)];
        [shell box:CarMeshSlotAccent centre:light.centre + P(0, 0, .020)
              size:P(light.size.x+.082, .098, .036)];
        [shell box:CarMeshSlotGlow centre:light.centre size:light.size];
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
    // A continuous cowl bridges the inner edges of the fenders and carries the windscreen.
    float belt = fmaxf(h+.18f, size.frontRadius*2-.005f);
    float cabin = size.track - size.tyreWidth*.5f - .035f;
    float rise = part == CarPartAtlas ? .465f : part == CarPartVector ? .404f : .353f;
    float roof = belt + rise;
    NSArray *hood = PANEL(shell, CarMeshSlotPaint, 0, .74,
          S(-end-.17, w*.86, .30, fmaxf(h+.026f, belt-.164f)), S(-end*.73, cabin, .33, belt-.022),
          S(-end*.34, cabin, .32, belt+.022), S(end*.42, cabin, .31, belt+.016),
          S(end, cabin*.84, .33, h+.014));
    if (markings) {
        CarMeshFace bonnet = CarMeshFaceRoof(hood[0], hood[1]);
        [shell decal:[NSString stringWithFormat:@"%ld", (long)markings.number]
               color:[CarMesh legible:GaragePaintRGB(paint) on:ink] plate:&ink
              centre:bonnet.centre normal:bonnet.normal up:P(0, 0, 1)
              height:fminf(.211f, bonnet.length*.55f) maxWidth:bonnet.rise*.8f];
    }
    // Keep roof rails, A-pillars, windscreen and side glazing on one continuous skin.
    float start = -end * .72f, rake = part == CarPartAtlas ? -.137f : -.064f;
    float rear = part == CarPartSprint ? .219f : .275f;
    Station sections[] = {
        S(start, cabin*.86, belt-.095, belt+.013),
        S(end*rake-.098, cabin, belt-.055, roof-.025),
        S(end*rake, cabin, belt-.051, roof),
        S(end*rear, cabin*.96, belt-.038, roof-.023),
        S(end*rear+.142, cabin*.94, belt-.038, roof-.072),
        S(end*.76, cabin*.76, h-.022, h+.16)
    };
    simd_float2 (^glassUV)(simd_float3, simd_float3, simd_float3) =
        ^simd_float2(simd_float3 p, simd_float3 n, simd_float3 c) {
            return (simd_float2){p.z / (2 * end) + .5f, simd_clamp((p.y - belt) / rise, 0.f, 1.f)};
        };
    simd_float3 last[8];
    const NSUInteger count = sizeof(sections) / sizeof(*sections);
    for (NSUInteger i = 0; i < count; i++) {
        Station c = sections[i];
        float half = c.width, z = c.z, low = c.bottom, top = c.top;
        float rail = half * (part == CarPartAtlas ? .67f : .57f);
        simd_float3 ring[] = {
            P(-half,low,z), P(-half,low+.049,z), P(-rail-.065,top-.034,z), P(-rail,top,z),
            P(rail,top,z), P(rail+.065,top-.034,z), P(half,low+.049,z), P(half,low,z)
        };
        if (i) {
            simd_float3 inside = P(0, (top+low+last[0].y+last[3].y)*.25f, (z+last[0].z)*.5f);
            for (int j = 0; j < 8; j++) {
                int next = (j+1)%8;
                BOOL sideGlass = (j == 1 || j == 5) && i <= 3;
                BOOL window = (j == 3 && (i == 1 || i == count-1)) || sideGlass;
                if (window) shell.mapping = glassUV;
                [shell quad:window ? CarMeshSlotGlass : CarMeshSlotPaint a:last[j] b:last[next]
                          c:ring[next] d:ring[j] from:inside];
                if (window) shell.mapping = nil;
            }
        }
        if (i == 0 || i == count-1) {
            simd_float3 centre = P(0, (top+low)*.5f, z);
            for (int j = 0; j < 8; j++)
                [shell tri:CarMeshSlotPaint a:centre b:ring[j] c:ring[(j+1)%8]
                         from:centre + P(0, 0, i == 0 ? .1 : -.1)];
        }
        memcpy(last, ring, sizeof(ring));
    }
    // Mirrors project past the glass on short stalks, within the width of the fenders.
    for (int side = -1; side <= 1; side += 2) {
        float z = -.29f*end, y = belt+.11f, x = cabin+.126f;
        [shell slab:CarMeshSlotAccent rootA:P(side*(cabin-.10), belt, z)
              rootB:P(side*(cabin-.10), belt, z+.061) tipA:P(side*x, y, z-.04)
               tipB:P(side*x, y, z+.047) thickness:P(0, .021, 0)];
        [shell box:CarMeshSlotPaint centre:P(side*x, y+.014, z) size:P(.192, .077, .105)];
        [shell box:CarMeshSlotGlass centre:P(side*x, y+.014, z+.051) size:P(.153, .054, .012)];
    }
}
// A single full-width loft keeps the two halves joined without internal end caps.
static NSArray<NSValue *> *LipSection(float x, float y, float front, float back, float halfHeight) {
    return @[ B(x, y-halfHeight, front), B(x, y-halfHeight, back),
              B(x, y+halfHeight, back), B(x, y+halfHeight, front) ];
}

// Bumper stations are measured in fractions of the fitted track width. The lateral
// taper keeps the corners behind the centre of the nose and clears both wheel wells.
static void Front(CarPart part, CarMeshShell *shell) {
    BOOL fork = part == CarPartFork, plow = part == CarPartPlow;
    float reach = fork ? .87f : plow ? .72f : .40f;
    float tip = fork ? .58f : plow ? .65f : .455f;
    float height = plow ? .405f : .337f;
    float edge = fork ? .92f : plow ? .89f : .72f;
    // The intake is recessed behind a continuous brow. The lower lip follows the
    // same sweep so that the two corner pieces close against the fenders.
    float swept = reach * .69f;
    [shell box:CarMeshSlotMetal centre:P(0, (height+.09)*.5, -reach+.077)
          size:P(1.74*tip, height-.179, .092)];
    PANEL(shell, CarMeshSlotPaint, 0, .76,
          S(-reach, tip, height-.076, height+.01),
          S(-swept, edge, height-.053, height+.075),
          S(-reach*.46, .624, height-.027, .506), S(-.052, .38, .32, .565));
    [shell loft:CarMeshSlotAccent rings:@[
        LipSection(-edge, .146, -swept, -reach*.36, .017),
        LipSection(0, .15, -reach, -.09, .028),
        LipSection(edge, .146, -swept, -reach*.36, .017)
    ] endCap:nil];
    for (int side = -1; side <= 1; side += 2) {
        [shell loft:CarMeshSlotPaint rings:@[
            Shoulder(side, -reach+.012, tip*.78, tip, .141, height-.022, .027),
            Shoulder(side, -swept, tip*.87, edge, .147, height+.038, .046),
            Shoulder(side, -reach*.41, tip*.73, edge*(fork || plow ? 1.f : .80f), .158, height+.082, .039)
        ] endCap:nil];
    }
    for (int i = 0; i < 2; i++)
        [shell box:CarMeshSlotAccent centre:P(0, .194+i*.042, -reach+.031)
              size:P(tip*1.53, .013, .023)];
}

static void Rear(CarPart part, CarMeshShell *shell) {
    BOOL cut = part == CarPartCutTail, twin = part == CarPartTwinTail;
    float aft = cut ? .39f : twin ? .86f : .76f;
    float span = cut ? .71f : twin ? .977f : .958f;
    // Leave a clear channel behind the nozzles, above the diffuser.
    PANEL(shell, CarMeshSlotAccent, 0, .87, S(-.12, .48, .171, .359),
          S(aft*.57, span, .153, .355), S(aft, span*.83, .217, .378));
    for (int i = -2; i <= 2; i++) {
        float x = i * span * .33f;
        [shell slab:CarMeshSlotMetal rootA:P(x, .263, .07) rootB:P(x, .308, aft)
               tipA:P(x*1.09, .108, .104) tipB:P(x*1.09, .121, aft+.009)
          thickness:P(.022, 0, 0)];
    }
    [shell slab:CarMeshSlotMetal rootA:P(-span*.83, .358, aft)
          rootB:P(-span*.97, .35, aft*.57) tipA:P(span*.83, .358, aft)
           tipB:P(span*.97, .35, aft*.57) thickness:P(0, .045, 0)];
    if (cut) return;
    for (int side = -1; side <= 1; side += 2) {
        // The wing stands on the two rear buttresses, clear of the central exhaust.
        [shell loft:CarMeshSlotPaint rings:@[
            Shoulder(side, .12, .43, span*.69, .241, .505, .026),
            Shoulder(side, .33, .452, span*.98, .199, .583, .026),
            Shoulder(side, .547, .448, span*.99, .212, .641, .021),
            Shoulder(side, aft, twin ? .552 : .432, span*.832, .274, twin ? .505 : .471, .026)
        ] endCap:nil];
        [shell box:CarMeshSlotMetal centre:P(side*span*.705, .422, aft)
              size:P(span*.216, .048, .018)];
    }
    Pads(shell, AddonMount(part), .548f);
}
static void Splitter(CarPart part, CarMeshShell *shell) {
    // Both noses have a flat chin at the same floor datum.
    BOOL planes = part == CarPartDivePlanes;
    float span = planes ? .946f : .891f;
    [shell loft:CarMeshSlotMetal rings:@[
        LipSection(-span, .11, -.073, .164, .023),
        LipSection(0, .11, -.313, .162, .038),
        LipSection(span, .11, -.073, .164, .023)
    ] endCap:nil];
    [shell loft:CarMeshSlotPaint rings:@[
        LipSection(-span, .105, -.085, -.052, .013),
        LipSection(0, .105, -.322, -.286, .021),
        LipSection(span, .105, -.085, -.052, .013)
    ] endCap:nil];
    if (!planes) return;
    for (int side = -1; side <= 1; side += 2) {
        [shell slab:CarMeshSlotPaint rootA:P(side*(span-.017), .098, -.083)
                  rootB:P(side*(span-.057), .098, .137)
                   tipA:P(side*(span+.034), .171, -.056)
                   tipB:P(side*(span+.016), .263, .119) thickness:P(.021, 0, 0)];
    }
}
static void Wing(CarPart part, CarMeshShell *shell, CarMeshMarkings *markings, GaragePaint paint) {
    shell.plain = YES;
    float high, span;
    WingSize(part, &high, &span);
    for (int side = -1; side <= 1; side += 2) {
        [shell slab:CarMeshSlotMetal
                rootA:P(side * .548, .03, -0.07)
                rootB:P(side * .548, .03, 0.08)
                 tipA:P(side * 0.71, high, 0.06)
                 tipB:P(side * 0.71, high, 0.24)
            thickness:P(0.046, 0, 0)];
        [shell slab:CarMeshSlotAccent rootA:P(side * span * .89, high - .115, -.07)
              rootB:P(side * span * .89, high - .115, .29)
               tipA:P(side * span * .978, high + .139, .18)
               tipB:P(side * span * .978, high + .139, .48) thickness:P(.058, 0, 0)];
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
        PANEL(shell, CarMeshSlotPaint, 0, 1, S(-.04, .74, .277, .31), S(.12, .93, .285, .345),
              S(.36, .84, .32, .348));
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
NSString *GarageShellKey(CarPart part, GarageDimensions *size) {
    if (CarPartSlot(part) != CarSlotFrame) return CarPartString(part);
    return [NSString stringWithFormat:@"%@-%@", CarPartString(part), CarPartString(size.wheelPart)];
}

CarMeshShell *GaragePartShell(CarPart part, GarageDimensions *size, GaragePaint paint,
                              CarMeshMarkings *markings, simd_float3 ink) {
    CarMeshShell *shell = [CarMeshShell new];
    CarSlot slot = CarPartSlot(part);
    BOOL body = slot == CarSlotFrame || slot == CarSlotFront || slot == CarSlotRear;
    if (body) shell.origin = P(0, 0, slot == CarSlotFront ? -size.end : slot == CarSlotRear ? size.end : 0);
    switch (slot) {
    case CarSlotFrame:
        Frame(part, size, shell, markings, ink, paint);
        break;
    case CarSlotFront: {
        // The nose stretches across the track. Keep the stripes in the hood's metre scale.
        float width = BumperHalfWidth(size);
        shell.mapping = ^simd_float2(simd_float3 p, simd_float3 n, simd_float3 c) {
            return (simd_float2){p.x*width, p.z};
        };
        Front(part, shell);
        break;
    }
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
    shell.occlusionKey = GarageShellKey(part, size);
    return shell;
}
static SCNNode *MakePart(CarPart part, GarageDimensions *size, GaragePaint paint, CarPart chassis,
                         CarMeshMarkings *markings, const CarLivery *livery, simd_float3 light) {
    CarSlot slot = CarPartSlot(part);
    simd_float3 ink = livery ? livery->color : Graphics(paint);
    BOOL body = slot == CarSlotFrame || slot == CarSlotFront || slot == CarSlotRear;
    CarLivery bodyLivery = {livery ? livery->style : LiveryStyle(chassis), ink};
    CarMeshShell *shell = GaragePartShell(part, size, paint, markings, ink);
    SCNNode *node = Node(CarPartString(part), shell, paint, YES, body ? &bodyLivery : NULL, light);
    // Fit each fascia and its attached aero to the same track as the fenders.
    if (slot == CarSlotFront || slot == CarSlotRear)
        node.simdScale = P(BumperHalfWidth(size), 1, 1);
    return node;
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
// MARK: - Textured wheels

// The face and tread share Harbor's 128 px map. Only the outer cover takes garage paint.
static SCNMaterial *WheelTyre(CarPart part) {
    NSString *file = part == CarPartWideTrack ? @"8" : part == CarPartAero ? @"3" : @"4";
    NSString *path = [NSString stringWithFormat:@"plugins/mesh/wheels/%@.png", file];
    UIImage *map = [UIImage imageNamed:path];
    NSCAssert(map.CGImage, @"Missing wheel map %@", path);
    SCNMaterial *tyre = [SCNMaterial material];
    tyre.lightingModelName = SCNLightingModelPhysicallyBased;
    tyre.diffuse.contents = (__bridge id)map.CGImage;
    tyre.diffuse.mipFilter = SCNFilterModeLinear;
    tyre.diffuse.wrapS = tyre.diffuse.wrapT = SCNWrapModeClamp;
    tyre.roughness.contents = @.82;
    return tyre;
}

static SCNMaterial *WheelCover(SCNMaterial *tyre, GaragePaint paint) {
    SCNMaterial *cover = [tyre copy];
    // Let the machined face reflect more light through the paint, including on shaded wheels.
    cover.multiply.contents = [CarMesh color:P(.76f, .76f, .76f) + .24f * GaragePaintRGB(paint)];
    cover.diffuse.intensity = 1.65;
    cover.metalness.contents = @.18;
    cover.roughness.contents = @.36;
    return cover;
}

static SCNGeometry *WheelGeometry(float radius, float width, SCNMaterial *tyre, SCNMaterial *cover,
                                  SCNGeometry *other) {
    // A custom finish needs its own material bindings but shares both immutable mesh streams.
    SCNGeometry *near = other ? [other copy] : MeshWheelGeometry(radius, width, 20, YES, YES, nil);
    SCNGeometry *far = other ? [other.levelsOfDetail.firstObject.geometry copy] :
                               MeshWheelGeometry(radius, width, 10, NO, YES, nil);
    near.materials = far.materials = @[tyre, cover];
    near.levelsOfDetail = @[[SCNLevelOfDetail levelOfDetailWithGeometry:far screenSpaceRadius:14]];
    return near;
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
    float inner = ExhaustClearance;
    float span = FenderWidth(size) - inner;
    for (int side = -1; side <= 1; side += 2) {
        float x = side * (inner + span * .55f), y = size.rearRadius * 2 - .125f - CarMeshAxleHeight;
        float z = size.axle + size.rearRadius + .139f;
        [lamps addObject:BoxLight(P(x, y, z), P(span * .76, .033, .018))];
        [lamps addObject:BoxLight(P(x + side * span * .354, y - .026, z), P(.041, .05, .018))];
    }
    CarPart wing;
    if ([build partAt:CarSlotWing result:&wing]) {
        float high, span;
        WingSize(wing, &high, &span);
        [lamps addObject:BoxLight(P(0, high + 0.055, 0.412) + tailEnd + AddonMount(rear),
                                  P(span * 1.56 * BumperHalfWidth(size), .026, .024))];
    }
    [car addChildNode:[CarMesh makeTailLights:lamps]];
    [ground addChildNode:Suspension(size)];
    NSMutableArray *wheels = [NSMutableArray array], *radii = [NSMutableArray array];
    SCNMaterial *tyre = WheelTyre(size.wheelPart);
    SCNMaterial *covers[4] = {nil};
    GaragePaint paints[4];
    NSUInteger finishCount = 0;
    SCNGeometry *axles[2] = {nil};
    for (NSNumber *n in WheelPositionAllCases()) {
        WheelPosition position = (WheelPosition)n.integerValue;
        BOOL front = WheelPositionIsFront(position);
        float radius = front ? size.frontRadius : size.rearRadius, side = WheelPositionSide(position);
        GaragePaint paint = [build paintFor:CarSlotWheels wheel:n];
        NSUInteger finish = 0;
        while (finish < finishCount && paints[finish].hex != paint.hex) finish++;
        if (finish == finishCount) {
            finishCount++;
            paints[finish] = paint;
            covers[finish] = WheelCover(tyre, paint);
        }
        // Keep the physics pivot unrotated. The mesh's detailed face points along local +X.
        SCNGeometry *geometry = axles[front];
        if (!geometry || geometry.materials.lastObject != covers[finish])
            geometry = WheelGeometry(radius, size.tyreWidth, tyre, covers[finish], geometry);
        axles[front] = geometry;
        SCNNode *wheel = [SCNNode node], *tire = [SCNNode nodeWithGeometry:geometry];
        if (side < 0) tire.simdEulerAngles = P(0, M_PI, 0);
        [wheel addChildNode:tire];
        wheel.name = WheelPositionString(position);
        wheel.simdPosition = P(side * size.track, radius - CarMeshAxleHeight,
                               WheelPositionIsFront(position) ? -size.axle : size.axle);
        [car addChildNode:wheel];
        [wheels addObject:wheel];
        [radii addObject:@(radius)];
    }
    simd_float3 offset = ground.simdPosition;
    NSMutableArray *mounts = [NSMutableArray array];
    for (NSValue *v in FrontLights(size)) {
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
    if (CarPartSlot(part) == CarSlotWheels) {
        SCNMaterial *tyre = WheelTyre(part);
        SCNMaterial *cover = WheelCover(tyre, CarSlotFactoryPaint(CarSlotWheels));
        return [SCNNode nodeWithGeometry:WheelGeometry(size.rearRadius, size.tyreWidth, tyre, cover, nil)];
    }
    CarPart chassis = CarPartSprint;
    [build partAt:CarSlotFrame result:&chassis];
    SCNNode *node =
        MakePart(part, size, CarSlotFactoryPaint(CarPartSlot(part)), chassis, nil, NULL, P(0.27, 0.87, 1));
    return node;
}
@end
