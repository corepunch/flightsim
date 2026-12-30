#import "TrackRender.h"
#import "../../mesh/Mesh.h"
#import <ImageIO/ImageIO.h>

typedef NS_ENUM(NSInteger, CitySlot) {
    SlotFacadeA,
    SlotFacadeB,
    SlotFacadeC,
    SlotHull,
    SlotNeonA,
    SlotNeonB,
    SlotFloor,
    SlotLamp,
    SlotServicePaint,
    SlotTrim,
    SlotDisplay,
    SlotBoards,
    SlotGantry,
    SlotDigits,
    SlotSignal,
    CitySlotCount
};
typedef struct {
    float x, z, radius;
} Tower;
typedef struct {
    simd_float3 a, b;
} SignRow;
static simd_float3 V(float x, float y, float z) {
    return simd_make_float3(x, y, z);
}
static NSInteger IntRange(SplitMix64 *r, NSInteger a, NSInteger b) {
    return a + (NSInteger)SplitMix64Bounded(r, (uint64_t)(b - a));
}
static float FRange(SplitMix64 *r, float a, float b) {
    return SplitMix64Float(r, a, b);
}
static uint32_t Vert(MeshBuilder *m, simd_float3 p, simd_float3 n, simd_float2 uv) {
    return [m vertex:p normal:n uv:uv color:V(1, 1, 1) uv2:simd_make_float2(0, 0)];
}
static void Box(MeshBuilder *m, NSInteger slot, simd_float3 origin, simd_float3x3 basis, simd_float3 size,
                simd_float3 color, BOOL top, NSNumber *topSlot) {
    [m box:slot origin:origin basis:basis size:size color:color top:top topSlot:topSlot vOffset:0];
}
static simd_float3x3 Basis(simd_float3 a, simd_float3 b, simd_float3 c) {
    simd_float3x3 m = {0};
    m.columns[0] = a;
    m.columns[1] = b;
    m.columns[2] = c;
    return m;
}
// Build inclined spars in each section's banked plane, including their
// lit inlays in the same city batch as the rest of the circuit.
static simd_float4x4 Spar(MeshBuilder *mesh, NSInteger slot, simd_float3 from, simd_float3 to,
                 simd_float3 normal, float width, float depth) {
    simd_float3 axis = simd_normalize(to - from);
    simd_float3 across = simd_normalize(simd_cross(axis, normal));
    simd_float3 along = simd_cross(across, axis);
    Box(mesh, slot, from, Basis(across, axis, along),
        V(width, simd_distance(from, to), depth), V(1, 1, 1), YES, nil);
    // Transform a unit cube centred at the origin into this exact spar.
    return (simd_float4x4){.columns = {
        simd_make_float4(across * width, 0), simd_make_float4(to - from, 0),
        simd_make_float4(along * depth, 0), simd_make_float4((from + to) * .5f, 1)
    }};
}

static simd_float3x3 Upright(simd_float3 right) {
    simd_float3 up = V(0, 1, 0);
    return Basis(right, up, simd_cross(right, up));
}
// A storey between two elliptical footprints. The horizontal texture
// coordinate runs around the perimeter so windows meet at each facet.
static void Drum(MeshBuilder *mesh, NSInteger slot, simd_float3 base, simd_float3x3 basis,
                 simd_float3 size, float topScale, simd_float3 color) {
    const int count = 16;
    float u = 0;
    simd_float3 roof = base + V(0, size.y, 0);
    simd_float3 last = basis.columns[0] * (size.x * .5f);
    for (int i = 1; i <= count; i++) {
        float a = -i * (2 * M_PI / count);
        simd_float3 next = simd_mul(basis, V(cosf(a)*size.x*.5f, 0, sinf(a)*size.z*.5f));
        simd_float3 p = roof + last * topScale, q = roof + next * topScale;
        [mesh flatQuad:slot a:base+last b:base+next c:q d:p uvOrigin:simd_make_float2(u, base.y) color:color];
        if (slot != SlotNeonA && slot != SlotNeonB) {
            uint32_t v[3];
            simd_float3 points[] = {roof, p, q};
            for (int j = 0; j < 3; j++)
                v[j] = Vert(mesh, points[j], V(0,1,0), points[j].xz * .125f);
            [mesh triangle:SlotHull a:v[0] b:v[1] c:v[2]];
        }
        u += simd_distance(last, next);
        last = next;
    }
}

static void Observatory(MeshBuilder *mesh, simd_float3 o, simd_float3x3 b, simd_float3 s,
                        NSInteger neon, simd_float3 color, float taper) {
    float h = s.y;
    Drum(mesh, SlotFacadeC, o, b, V(s.x*.73, h, s.z*.73), .51, color);
    for (int i = 0; i < 3; i++) {
        float y = h * (.56f + .178f*i);
        float span = i == 2 ? 1.21f : .91f + .17f*taper;
        simd_float3 edge = V(s.x*span, 0, s.z*span);
        Drum(mesh, SlotTrim, o+V(0,y-h*.027,0), b, edge*.54f + V(0,h*.027,0), 1/.54f, color);
        Drum(mesh, SlotFacadeB, o+V(0,y,0), b, edge + V(0,h*.06,0), .96, color);
        Drum(mesh, neon, o+V(0,y+.42,0), b, edge*1.012f + V(0,.62,0), 1, color);
        Drum(mesh, SlotTrim, o+V(0,y+h*.06,0), b, edge + V(0,1.22,0), .92, color);
    }
    Box(mesh, SlotHull, o + V(0,h,0), b, V(1.2, 33, 1.2), color, YES, nil);
    Box(mesh, SlotNeonB, o + V(0,h+33,0), b, V(1.4, 1.5, 1.4), color, YES, nil);
}

// Three luminous abstract emblems share an atlas and a draw call.
static SCNMaterial *DisplayMaterial(TrackTheme theme) {
    NSInteger tileWidth = theme.compactSurfaces ? 128 : 256;
    UIImage *atlas = [ProceduralTextures imageWidth:3 * tileWidth height:2 * tileWidth shade:^simd_float3(float u, float v) {
        float tile = u * 3, x = tile - floorf(tile) - .5f, y = 2*v - 1;
        float radius = hypotf(x, y+.14f);
        float signal;
        if (tile < 1) {
            float sun = 1 - smoothstep(.34f,.35f,radius);
            float horizon = smoothstep(.37f,.40f,cosf(y*65)) * smoothstep(-.2f,.17f,y);
            signal = sun * (1 - horizon);
        } else if (tile < 2) {
            float wave = y - .78f*fabsf(x) + .25f;
            signal = (1 - smoothstep(.24f,.27f,fabsf(wave))) * smoothstep(-.15f,.08f,cosf(wave*38));
        } else {
            signal = 1 - smoothstep(.035f,.043f,fabsf(radius-.29f));
            signal += 1 - smoothstep(.023f,.031f,fabsf(x+.44f*y));
        }
        float scan = .84f + .16f*cosf(v*402.124f);
        simd_float3 ink = tile < 1 ? theme.neonB : tile < 2 ? theme.neonA : theme.window;
        float bars = fabsf(y-.62f) < .044f && fabsf(x) < .28f && sinf(x*85) > -.34f ? .7f : 0;
        return (.075f + scan*(.95f * signal + bars)) * ink +
               V(.07f,.13f,.23f) * (1 + sinf(6*y + 4*x));
    }];
    SCNMaterial *mat = [SCNMaterial material];
    mat.lightingModelName = SCNLightingModelConstant;
    mat.diffuse.contents = UIColor.blackColor;
    mat.emission.contents = atlas;
    mat.emission.mipFilter = SCNFilterModeLinear;
    mat.emission.intensity = 1.65;
    mat.doubleSided = YES;
    return mat;
}

// UV bounds follow the painted cell edges in atlas pixels. Keep the nearest
// sample inside the frame on both sides of each join.
static void Panel(MeshBuilder *mesh, CitySlot slot, simd_float3 centre, simd_float3 half,
                  simd_float3 up, simd_float4 bounds, simd_float2 size) {
    simd_float3 n = simd_normalize(simd_cross(half, up));
    simd_float2 lo = (bounds.xy + 1) / size, hi = (bounds.zw - 1) / size;
    uint32_t a = Vert(mesh, centre-half-up, n, simd_make_float2(lo.x,hi.y));
    uint32_t b = Vert(mesh, centre+half-up, n, hi);
    uint32_t c = Vert(mesh, centre+half+up, n, simd_make_float2(hi.x,lo.y));
    uint32_t d = Vert(mesh, centre-half+up, n, lo);
    [mesh quad:slot a:a b:b c:c d:d];
}

static void Billboard(MeshBuilder *mesh, simd_float3 centre, simd_float3 right,
                      float width, int tile, int columns) {
    Panel(mesh, SlotDisplay, centre, right*(width*.5f), V(0,width,0),
          (simd_float4){tile*64,0,(tile+1)*64,128}, (simd_float2){columns*64,128});
}

static void SkyCourt(MeshBuilder *mesh, simd_float3 o, simd_float3x3 b, simd_float3 s,
                     NSInteger neon, simd_float3 color, float split) {
    simd_float3 lateral = b.columns[2], face = b.columns[0];
    float roof = s.y * (.77f + .14f*split);
    for (int side = -1; side <= 1; side += 2) {
        float height = side < 0 ? s.y : roof;
        simd_float3 core = o + lateral * (side * .34f * s.z);
        Box(mesh, SlotFacadeB, core, b, V(s.x*.77, height, s.z*.32), color, YES, @(SlotHull));
        Box(mesh, SlotTrim, core + lateral*(side*s.z*.105f), b,
            V(s.x*.84, height+4, s.z*.064), color, YES, nil);
        for (int f = -1; f <= 1; f += 2) {
            simd_float3 edge = core + face * (f * .39f*s.x);
            Box(mesh, neon, edge + V(0,height*.54,0), b, V(.4, height*.46, .71), color, YES, nil);
        }
    }
    if (split > .21f) {
        int tile = MIN(2, (int)(split*3));
        simd_float3 centre = o - lateral*(.34f*s.z) + V(0, s.y*.79f, 0);
        for (int side = -1; side <= 1; side += 2)
            Billboard(mesh, centre + face*(side*(s.x*.46f+.32f)), lateral * side, s.z*.44f, tile, 3);
    }
    for (int i = 0; i < 3; i++) {
        float y = roof*(.48f + i*.227f);
        Box(mesh, SlotHull, o + V(0,y,0), b, V(s.x*.92, 3.2, s.z*.95), color, YES, nil);
        Box(mesh, SlotFacadeA, o + V(0,y+3.2,0), b, V(s.x*.86, 8, s.z*.91), color, YES, @(SlotTrim));
        Box(mesh, neon, o + V(0,y+.34,0), b, V(s.x*.93, .57, s.z*.96), color, YES, nil);
    }
}

static void Terraces(MeshBuilder *mesh, simd_float3 o, simd_float3x3 b, simd_float3 s,
                     NSInteger neon, simd_float3 color, float stagger) {
    float rise = s.y * .08f;
    Box(mesh, SlotFacadeC, o, b, V(s.x*.88, s.y*.6, s.z*.87), color, YES, @(SlotHull));
    for (int i = 0; i < 5; i++) {
        float angle = (i-2) * (.075f + .19f*stagger);
        simd_float3x3 tier = Upright(b.columns[0]*cosf(angle) + b.columns[2]*sinf(angle));
        simd_float3 base = o + V(0, s.y*.6 + rise*i, 0);
        float w = s.x*(1 - .085f*i), d = s.z*(1 - .045f*i);
        Box(mesh, SlotFacadeA, base, tier, V(w, rise, d), color, YES, @(SlotHull));
        Box(mesh, SlotTrim, base, tier, V(w+1.6, 2, d+1.6), color, YES, nil);
        Box(mesh, i % 2 ? SlotLamp : neon, base + V(0,1.35,0), tier, V(w+1.7,.45,d+1.7), color, YES, nil);
    }
}

// An elevated terminal spans the circuit at the end of the grid.
// All members over the driving surface are above the gantry envelope.
static void Terminal(MeshBuilder *mesh, PathSample s, float floorY, TrackLandmark landmark, int posters) {
    simd_float3 right = simd_normalize(V(s.right.x,0,s.right.z));
    simd_float3x3 b = Upright(right);
    simd_float3 normal = b.columns[2], up = V(0,1,0), white = V(1,1,1);
    float span = s.halfWidth + 26, height = 28;
    simd_float3 deck = s.position + up*height;
    for (int side = -1; side <= 1; side += 2) {
        simd_float3 edge = s.position + right*(side*span);
        float high = 58 + side * 9;
        float leg = edge.y - floorY;
        Box(mesh, SlotFacadeB, edge - up*leg, b, V(16, leg+high, 21), white, YES, @(SlotHull));
        Box(mesh, SlotTrim, edge + up*16, b, V(20, 3.2, 26), white, YES, nil);
        Box(mesh, SlotNeonA, edge + up*17, b, V(20.3, .49, 26.3), white, YES, nil);
        Billboard(mesh, edge + normal*10.8f + up*29, right, 14, (landmark + (side > 0)) % posters, posters);
        Spar(mesh, SlotTrim, edge - up*13, deck + right*(side*span*.42f), normal, 3.5, 6);
        Spar(mesh, SlotNeonB, edge - up*13, deck + right*(side*span*.42f), normal, .54, 6.2);
        Box(mesh, SlotHull, edge + up*high, b, V(7, 17, 9), white, YES, nil);
        Box(mesh, SlotLamp, edge + up*(high+17), b, V(7,.5,9), white, YES, nil);
    }
    Box(mesh, SlotHull, deck, b, V(span*2, 2, 14), white, YES, nil);
    Box(mesh, SlotFacadeB, deck + up*2, b, V(span*2, 7, 12), white, YES, @(SlotTrim));
    Box(mesh, SlotNeonA, deck + up*.35f, b, V(span*2, .5, 14.3), white, YES, nil);
    simd_float3 base = deck + up*9;
    if (landmark == TrackLandmarkBeacon) {
        // The broadcast hall has a lit sign on both approaches and offset antennae.
        Box(mesh, SlotFacadeC, base, b, V(29, 43, 16), white, YES, @(SlotHull));
        for (int side = -1; side <= 1; side += 2) {
            Billboard(mesh, base + normal*(side*8.15f) + up*22, right*side, 20, posters == 4 ? 2 : 0, posters);
            simd_float3 mast = base + right*(side*15.3f);
            float h = 44 + side*8;
            Box(mesh, SlotTrim, mast, b, V(4,h,19), white, YES, nil);
            Box(mesh, SlotNeonA, mast + up*3, b, V(.83,h-3,19.1), white, YES, nil);
            Box(mesh, SlotHull, mast + up*h, b, V(1,11,1), white, YES, nil);
            Box(mesh, SlotNeonB, mast + up*(h+11), b, V(1.3,1.4,1.3), white, YES, nil);
            for (int i = 0; i < 4; i++) {
                simd_float3 wing = base + up*(5 + 6*i) + right*(side*(span+14)*.5f);
                Box(mesh, SlotFacadeA, wing, b, V(span-14,4,9), white, YES, @(SlotHull));
                Box(mesh, SlotLamp, wing, b, V(span-14,.38,9.3), white, YES, nil);
            }
        }
        return;
    }
    if (landmark == TrackLandmarkCableBridge) {
        // The two planes of stays converge at a split, swept-back pylon.
        for (int side = -1; side <= 1; side += 2) {
            simd_float3 foot = base + right*(side*span*.78f);
            simd_float3 tip = base + right*(side*3) + up*57 - normal*10;
            Spar(mesh, SlotServicePaint, foot, tip, normal, 4.7, 7);
            Spar(mesh, SlotNeonB, foot, tip, normal, .9, 7.3);
            for (int i = 1; i <= 8; i++) {
                simd_float3 anchor = base + right*(side*span*(.8f-.085f*i));
                simd_float3 head = simd_mix(foot, tip, V(1,1,1)*(.35f+.075f*i));
                Spar(mesh, SlotLamp, anchor, head, normal, .42, .42);
            }
        }
        return;
    }
    if (landmark == TrackLandmarkSpire) {
        Drum(mesh, SlotFacadeC, base, b, V(17,63,17), .32, white);
        for (int i = 0; i < 3; i++) {
            simd_float3 floor = base + up*(3 + 15*i);
            float width = span*(1.46f-.32f*i);
            simd_float3 shell = V(width,0,width*.57f);
            Drum(mesh, SlotTrim, floor, b, shell*.39f + up*6, 1/.39f, white);
            Drum(mesh, SlotFacadeA, floor + up*6, b, shell + up*6, .84, white);
            Drum(mesh, SlotNeonB, floor + up*6, b, shell*1.01f + up*.9f, 1, white);
            Drum(mesh, SlotLamp, floor + up*12, b, shell*.85f + up*.42f, 1, white);
        }
        Drum(mesh, SlotNeonA, base + up*63, b, V(2,13,2), .1, white);
        return;
    }
    // Inclined suspension hoop with paired luminous rails and radial tie struts.
    const int segments = 48;
    float radius = span*.81f;
    simd_float3 centre = deck + up*(radius*.76f);
    simd_float3 tilted = up*.94f - normal*.342f;
    simd_float3 axis = simd_cross(right,tilted);
    for (int i = 0; i < segments; i++) {
        float a = i * (2*M_PI/segments), z = (i+1) * (2*M_PI/segments);
        simd_float3 p = right*cosf(a) + tilted*sinf(a), q = right*cosf(z) + tilted*sinf(z);
        Spar(mesh, SlotTrim, centre+p*radius, centre+q*radius, axis, 3.4, 5);
        if (i%6) Spar(mesh, SlotNeonB, centre+p*radius, centre+q*radius, axis, .88, 5.2);
        if (i%3 == 0) Spar(mesh, SlotLamp, centre+p*(radius-2), centre+p*(radius+2), axis, .49, 5.3);
    }
}

static SCNMaterial *PaintedMaterial(NSString *file, BOOL tiled) {
    NSURL *url = [NSBundle.mainBundle URLForResource:file withExtension:nil];
    CGImageSourceRef source = url ? CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL) : NULL;
    CGImageRef image = source ? CGImageSourceCreateImageAtIndex(source, 0, NULL) : NULL;
    if (source) CFRelease(source);
    if (!image)
        [NSException raise:NSInternalInconsistencyException format:@"Cannot load track texture %@", file];
    SCNMaterial *material = [SCNMaterial material];
    material.name = file;
    material.lightingModelName = SCNLightingModelConstant;
    material.diffuse.contents = CFBridgingRelease(image);
    if (tiled) {
        material.diffuse.wrapS = material.diffuse.wrapT = SCNWrapModeRepeat;
        material.diffuse.contentsTransform = SCNMatrix4MakeScale(1.f / 48, 1.f / 48, 1);
    }
    // Blend the repeating facade maps while keeping the sign atlas cells crisp.
    SCNFilterMode filter = tiled ? SCNFilterModeLinear : SCNFilterModeNearest;
    material.diffuse.magnificationFilter = filter;
    material.diffuse.minificationFilter = filter;
    material.diffuse.mipFilter = filter;
    material.diffuse.maxAnisotropy = 1;
    return material;
}

static SCNMaterial *CityPaint(NSString *name, simd_float3 color, CGFloat roughness) {
    SCNMaterial *paint = [SCNMaterial material];
    paint.name = name;
    paint.lightingModelName = SCNLightingModelPhysicallyBased;
    paint.diffuse.contents = [UIColor colorWithRed:color.x green:color.y blue:color.z alpha:1];
    paint.roughness.contents = @(roughness);
    return paint;
}
static NSData *SignPair(simd_float3 a, simd_float3 b) {
    SignRow row = {a, b};
    return [NSData dataWithBytes:&row length:sizeof(row)];
}
static SCNNode *SignNode(UIImage *image, NSArray<NSData *> *rows) {
    MeshBuilder *mesh = [[MeshBuilder alloc] initWithMaterialCount:1 colors:NO secondUV:NO];
    uint32_t prevA = 0, prevB = 0;
    BOOL has = NO;
    for (NSUInteger r = 0; r < rows.count; r++) {
        const SignRow *pair = rows[r].bytes;
        float v = 1 - (float)r / (float)(rows.count - 1);
        uint32_t ia = Vert(mesh, pair->a, V(0, 1, 0), simd_make_float2(0, v)),
                 ib = Vert(mesh, pair->b, V(0, 1, 0), simd_make_float2(1, v));
        if (has) [mesh quad:0 a:prevA b:prevB c:ib d:ia];
        prevA = ia;
        prevB = ib;
        has = YES;
    }
    SCNMaterial *m = [SCNMaterial material];
    m.lightingModelName = SCNLightingModelConstant;
    m.diffuse.contents = UIColor.blackColor;
    m.emission.contents = image;
    m.emission.intensity = 2.2;
    m.blendMode = SCNBlendModeAdd;
    m.writesToDepthBuffer = NO;
    m.doubleSided = YES;
    SCNNode *node = [SCNNode nodeWithGeometry:[mesh geometryMaterials:@[ m ] skipping:[NSSet set]]];
    node.castsShadow = NO;
    node.renderingOrder = 10;
    return node;
}
enum { TurnChevronCount = 6 };

static void AddTurnChevron(MeshBuilder *mesh, PathSample frame, float side, float phase) {
    // Leave a gap above the rail cap in the banked track frame.
    float rail = (TrackRailInnerOffset + TrackRailOuterOffset) * .5f;
    simd_float3 base = frame.position + frame.right * (side * (frame.halfWidth + rail)) +
                       frame.up * (TrackRailHeight + .72f);
    simd_float3 normal = simd_cross(frame.forward, frame.up);
    const simd_float2 outer[6] = {{-1.10f, 0}, {-.34f, 0}, {.68f, 1.48f}, {-.34f, 2.96f},
                                  {-1.10f, 2.96f}, {-.08f, 1.48f}};
    const simd_float2 inner[6] = {{-.88f, .12f}, {-.41f, .12f}, {.52f, 1.48f}, {-.41f, 2.84f},
                                  {-.88f, 2.84f}, {.05f, 1.48f}};
    uint32_t rim[6], hole[6], fill[6];
    for (int k = 0; k < 6; k++) {
        simd_float3 a = base + frame.forward * outer[k].x + frame.up * outer[k].y;
        simd_float3 b = base + frame.forward * inner[k].x + frame.up * inner[k].y;
        simd_float2 outlineUV = simd_make_float2(phase, 0), fillUV = simd_make_float2(phase, 1);
        rim[k] = Vert(mesh, a, normal, outlineUV);
        hole[k] = Vert(mesh, b, normal, outlineUV);
        fill[k] = Vert(mesh, b, normal, fillUV);
    }
    for (int k = 0; k < 6; k++) {
        int j = (k + 1) % 6;
        [mesh quad:0 a:rim[k] b:rim[j] c:hole[j] d:hole[k]];
    }
    [mesh quad:0 a:fill[0] b:fill[1] c:fill[2] d:fill[5]];
    [mesh quad:0 a:fill[5] b:fill[2] c:fill[3] d:fill[4]];
}

static SCNMaterial *TurnChevronMaterial(void) {
    SCNMaterial *material = [SCNMaterial material];
    material.name = @"turn-chevron";
    material.lightingModelName = SCNLightingModelConstant;
    material.blendMode = SCNBlendModeAdd;
    material.doubleSided = YES;
    material.writesToDepthBuffer = NO;
    material.shaderModifiers = @{
        SCNShaderModifierEntryPointGeometry : @"#pragma varyings\n"
                                               "float2 chevron;\n"
                                               "#pragma body\n"
                                               "out.chevron = _geometry.texcoords[0];\n",
        // Keep the outlines lit and above the race camera’s HDR bloom threshold.
        // The bright fill travels along the rail without flashing the rims off.
        SCNShaderModifierEntryPointFragment : @"#pragma body\n"
                                               "float gap = abs(fract(scn_frame.time / 1.22 - in.chevron.x + 0.5) - 0.5);\n"
                                               "float pulse = 1.0 - smoothstep(0.055, 0.22, gap);\n"
                                               "float rim = 0.90 + 0.28 * pulse;\n"
                                               "float lum = mix(rim, 0.76 * pulse, in.chevron.y);\n"
                                               "_output.color = float4(float3(2.85, 2.12, 0.075) * lum, 1.0);\n"
    };
    return material;
}

// MARK: - Street frontage and viaducts

// Reserve the whole footprint before adding any mesh. Check every nearby
// alignment of the circuit, including the outside of an adjacent hall.
static BOOL ReserveLot(NSMutableData *lots, TrackPath *path, const TrackSection *sections,
                       simd_float3 base, float radius, float gap) {
    simd_float2 center = simd_make_float2(base.x, base.z);
    const Tower *placed = lots.bytes;
    for (NSUInteger i = 0; i < lots.length / sizeof(Tower); i++) {
        float reach = placed[i].radius + radius + 5;
        if (simd_distance_squared(center, simd_make_float2(placed[i].x, placed[i].z)) <= reach * reach)
            return NO;
    }
    const PathSample *samples = path.samples;
    for (NSInteger i = 0; i < path.stepCount; i += 3) {
        const TrackSection *section = sections + i / TrackPathSectionSamples;
        float offset = gap;
        if (section->hasEnclosure)
            offset = fmaxf(offset, EnclosureKindShape(section->enclosure).margin + 5);
        float extent = radius + samples[i].halfWidth + offset;
        if (simd_distance_squared(center, simd_make_float2(samples[i].position.x, samples[i].position.z))
            < extent * extent) return NO;
    }
    Tower lot = {base.x, base.z, radius};
    [lots appendBytes:&lot length:sizeof(lot)];
    return YES;
}

// A two-storey crossing between a pair of occupied lots. The underside is
// visible from the chase camera, unlike the ground-facing base of a tower.
static void Walkway(MeshBuilder *mesh, simd_float3 o, simd_float3x3 b, float span) {
    simd_float3 white = V(1,1,1), up = b.columns[1], r = b.columns[0]*span, d = b.columns[2]*3;
    Box(mesh, SlotHull, o, b, V(span*2, 1.4f, 6), white, NO, nil);
    [mesh flatQuad:SlotTrim a:o-r-d b:o+r-d c:o+r+d d:o-r+d uvOrigin:simd_make_float2(0,0) color:white];
    Box(mesh, SlotFacadeB, o + up*1.4f, b, V(span*2, 6, 5.2f), white, YES, @(SlotHull));
    Box(mesh, SlotNeonA, o + up*.9f, b, V(span*2, .22f, 6.1f), white, NO, nil);
    for (int side = -1; side <= 1; side += 2) {
        simd_float3 foot = o + r*side - up*6;
        Spar(mesh, SlotTrim, foot, o + r*(side*.5f), b.columns[2], 1.2f, 4);
        Spar(mesh, SlotLamp, foot, o + r*(side*.5f), b.columns[2], .15f, 4.1f);
    }
}

// Recessed roof with a swept top. Paired fins slope in opposite directions.
static void StreetCrown(MeshBuilder *mesh, simd_float3 base, simd_float3x3 b, int wing, float rise) {
    simd_float3 x = b.columns[0] * 5.8f, z = b.columns[2] * (wing ? 2.4f : 6.2f);
    base += b.columns[2] * (wing * 4.f);
    simd_float3 low = V(0, rise * .38f, 0), high = V(0, rise, 0), white = V(1,1,1);
    simd_float3 feet[] = {base-x+z, base+x+z, base+x-z, base-x-z};
    simd_float3 roof[4];
    for (int k = 0; k < 4; k++)
        roof[k] = feet[k] + (((k == 1 || k == 2) != (wing < 0)) ? high : low);
    for (int k = 0; k < 4; k++) {
        int next = (k + 1) % 4;
        [mesh flatQuad:SlotHull a:feet[k] b:feet[next] c:roof[next] d:roof[k]
              uvOrigin:simd_make_float2(0,0) color:white];
    }
    [mesh flatQuad:SlotTrim a:roof[0] b:roof[1] c:roof[2] d:roof[3]
          uvOrigin:simd_make_float2(0,0) color:white];
}

// Keep the window bands continuous across cut corners. Start each tower at a
// different position on the tile, including the second half of wide panels.
static void StreetTower(MeshBuilder *mesh, simd_float3 lot, simd_float3x3 b,
                        NSInteger bay, int side, float top) {
    float cut = 2 + bay % 3, x = 8.5f, z = 9;
    simd_float2 ring[] = {{cut-x,z}, {x-cut,z}, {x,z-cut}, {x,cut-z},
                          {x-cut,-z}, {cut-x,-z}, {-x,cut-z}, {-x,z-cut}};
    simd_float3 base = lot + V(0,5.2f,0), up = V(0,top-5.2f,0), white = V(1,1,1);
    simd_float3 corners[8];
    for (int k = 0; k < 8; k++)
        corners[k] = base + b.columns[0]*ring[k].x + b.columns[2]*ring[k].y;
    NSInteger facade = bay % 2 ? SlotFacadeB : SlotFacadeA;
    float u = (bay * 13) % 48, v = 4 * (bay % 12);
    for (int k = 0; k < 8; k++) {
        simd_float3 a = corners[k], c = corners[(k+1)%8];
        [mesh flatQuad:facade a:a b:c c:c+up d:a+up uvOrigin:simd_make_float2(u,v) color:white];
        u += simd_distance(a,c);
    }
    for (int k = 0; k < 3; k++)
        [mesh flatQuad:SlotHull a:corners[0]+up b:corners[2*k+1]+up
                     c:corners[2*k+2]+up d:corners[2*k+3]+up uvOrigin:simd_make_float2(0,0) color:white];
    simd_float3 seam = side > 0 ? corners[7] : corners[2];
    Box(mesh, SlotLamp, seam, b, V(.32f, top-6, .42f), white, YES, nil);
    if (bay % 3 == 0) {
        StreetCrown(mesh, base+up, b, -1, 16);
        StreetCrown(mesh, base+up, b, 1, 23);
    } else {
        StreetCrown(mesh, base+up, b, 0, 7 + 4 * (bay % 4));
    }
}

static void StreetLots(MeshBuilder *mesh, TrackPath *path, const TrackSection *sections,
                       NSMutableData *lots, float floorY, NSInteger i) {
    PathSample s = path.samples[i * TrackPathSectionSamples + TrackPathSectionSamples / 2];
    simd_float3x3 b = Upright(simd_normalize(V(s.right.x, 0, s.right.z)));
    simd_float3 right = b.columns[0], white = V(1,1,1);
    float reach = s.halfWidth + 19, radius = hypotf(9.3f, 9.6f);
    int built = 0;
    for (int side = -1; side <= 1; side += 2) {
        simd_float3 lot = s.position + right*(side*reach);
        if (!ReserveLot(lots, path, sections, lot, radius, 5.5f)) continue;
        built++;
        NSInteger bay = i / 2 + (side > 0 ? 3 : 0);
        NSInteger trim = bay % 3 == 0 ? SlotNeonB : SlotNeonA;
        // Vary the roofline and the first occupied floor without widening the lot.
        float top = 37 + 4 * ((bay * 7) % 12) + (bay % 5 == 0 ? 48 : 0);
        simd_float3 face = lot - right*(side*8.6f);
        Box(mesh, SlotFacadeC, V(lot.x, floorY, lot.z), b, V(17, lot.y-floorY+5, 18), white, NO, nil);
        StreetTower(mesh, lot, b, bay, side, top);
        Box(mesh, SlotTrim, lot+V(0,4,0), b, V(18.5f, 1.2f, 19), white, YES, nil);
        Box(mesh, trim, lot+V(0,4.8f,0), b, V(18.6f, .22f, 19.2f), white, NO, nil);
        if (bay % 3 != 1) {
            int posters = path.definition.signDirectory ? 4 : 3;
            Billboard(mesh, face+V(0,15,0), b.columns[2]*side, 8, (int)(bay % posters), posters);
        }
    }
    // Leave the terminal and the banked approach to each corner in full view.
    if (built == 2 && i % 6 == 2 && fabsf(s.curvature) < TrackSectionsBendCurvature)
        Walkway(mesh, s.position + V(0,16,0), b, reach - 8);
}

static void ConcourseFrame(MeshBuilder *mesh, PathSample s, EnclosureKind kind, BOOL portal) {
    EnclosureShape shape = EnclosureKindShape(kind);
    float w = s.halfWidth + TrackRailOuterOffset + shape.margin - .36f;
    float h = shape.height - .32f, c = shape.chamfer;
    simd_float3 n = simd_cross(s.right, s.up), center = s.position + s.up*h;
    float depth = portal ? 2 : .72f;
    NSInteger light = kind == EnclosureKindHall ? SlotLamp : SlotNeonA;
    for (int side = -1; side <= 1; side += 2) {
        simd_float3 out = s.right * side;
        simd_float3 foot = s.position + out*w + s.up*TrackRailHeight;
        simd_float3 shoulder = center + out*w - s.up*c;
        simd_float3 crown = center + out*(w - c);
        Spar(mesh, SlotTrim, foot, shoulder, n, .7f, depth);
        Spar(mesh, SlotHull, shoulder, crown, n, .86f, depth);
        Spar(mesh, light, shoulder - out*.24f, crown - s.up*.24f, n, .23f, depth+.08f);
        if (portal) Spar(mesh, SlotNeonB, foot, shoulder, n, .25f, depth+.1f);
    }
    simd_float3 half = s.right*(w - c);
    Spar(mesh, SlotTrim, center-half, center+half, n, .7f, depth);
    if (portal) Spar(mesh, light, center-half, center+half, n, .20f, depth+.1f);
}

static void BridgeTower(MeshBuilder *mesh, TrackPath *path, NSInteger section) {
    NSInteger per = TrackPathSectionSamples, at = section * per + per / 2;
    PathSample s = path.samples[at];
    simd_float3 up = V(0,1,0), normal = simd_normalize(V(s.forward.x,0,s.forward.z));
    simd_float3 right = simd_cross(normal, up);
    float span = s.halfWidth + 3.6f;
    simd_float3 crown = s.position + up*31;
    Spar(mesh, SlotTrim, crown-right*span, crown+right*span, normal, 2.2f, 3.6f);
    Spar(mesh, SlotLamp, crown-right*span, crown+right*span, normal, .28f, 3.7f);
    for (int side = -1; side <= 1; side += 2) {
        simd_float3 out = right*side, foot = s.position + out*span - up*6;
        simd_float3 peak = crown + out*span + up*9;
        Spar(mesh, SlotTrim, foot, peak, normal, 2.5f, 4.1f);
        Spar(mesh, SlotNeonA, foot+up*2, peak, normal, .33f, 4.2f);
        Spar(mesh, SlotNeonB, peak, peak+up*1.4f, normal, .85f, 1.2f);
        for (int direction = -1; direction <= 1; direction += 2)
            for (int k = 1; k <= 3; k++) {
                PathSample a = path.samples[at + direction * per * k];
                // Tie into the outer hull below the shoulder, clear of the kerb
                // even where banking and width change across the anchor shoe.
                simd_float3 edge = a.position + a.right*(side*a.halfWidth) - a.up*.85f;
                simd_float3 anchor = edge + a.right*(side*3.4f);
                Spar(mesh, SlotHull, edge + a.right*(side*TrackRailInnerOffset), anchor,
                     a.forward, 1.2f, 1.8f);
                Spar(mesh, k == 3 ? SlotLamp : SlotTrim, peak-up*(3 + (3-k)*5), anchor, out, .3f, .32f);
            }
    }
    simd_float3 tie = s.position - s.up*3;
    Spar(mesh, SlotHull, tie-s.right*span, tie+s.right*span, s.forward, 2.4f, 5);
}

static void BuildDistricts(MeshBuilder *mesh, TrackPath *path, const TrackSection *sections,
                           NSMutableData *lots, float floorY) {
    NSInteger count = path.sectionCount, per = TrackPathSectionSamples;
    for (NSInteger i = 0; i < count; i++) {
        TrackSection s = sections[i];
        if (s.trackside == TracksideStreet) {
            if (s.hasEnclosure) {
                if (s.portalIn || s.portalOut || i % 2 == 0) {
                    NSInteger row = s.portalIn ? 0 : s.portalOut ? per - 1 : per / 2;
                    ConcourseFrame(mesh, path.samples[i * per + row], s.enclosure, s.portalIn || s.portalOut);
                }
            } else if (i % 2 == 0) {
                StreetLots(mesh, path, sections, lots, floorY, i);
            }
        } else if (s.trackside == TracksideBridge && !s.hasEnclosure) {
            NSInteger start = i;
            while (i+1 < count && sections[i+1].trackside == TracksideBridge && !sections[i+1].hasEnclosure) i++;
            // Each fan reaches three sections forward and back.
            if (i-start >= 13) {
                BridgeTower(mesh, path, start+3);
                BridgeTower(mesh, path, i-3);
            } else if (i-start >= 6) {
                BridgeTower(mesh, path, (start+i)/2);
            }
        }
    }
}

// The front of a gate faces back down the course. Its structure and labels
// are part of the city mesh, with a separate material only for the four lamps.
static void SectorPosts(MeshBuilder *mesh, PathSample s, simd_float3x3 frame, NSInteger number) {
    static const int edges[] = {0,28,53,78,104,128};
    simd_float3 front = frame.columns[2], white = V(1,1,1);
    for (int side = -1; side <= 1; side += 2) {
        simd_float3 foot = s.position + s.right * (side * (s.halfWidth + 2.7f));
        simd_float3 centre = foot + s.up * 3.55f;
        Box(mesh, SlotTrim, foot - s.up, frame, V(.42f,3.55f,.5f), white, NO, nil);
        Box(mesh, SlotHull, centre - s.up*1.1f, frame, V(3.2f,2.2f,.45f), white, YES, nil);
        for (int k = 0; k < 2; k++) {
            int digit = (int)((k ? number : number / 10) % 10);
            int col = digit % 5, y = digit / 5 * 32;
            Panel(mesh, SlotDigits, centre + front*.24f + s.right*(k ? .75f : -.75f),
                  s.right*.75f, s.up, (simd_float4){edges[col],y,edges[col+1],y+32}, (simd_float2){128,64});
        }
    }
}

static void PaintedGate(MeshBuilder *mesh, PathSample s, simd_float3x3 frame, NSInteger index) {
    if (index % 3) {
        SectorPosts(mesh, s, frame, index);
        return;
    }
    BOOL start = index == 0;
    int row = start ? 0 : 1 + (int)((index / 3 - 1) % 3);
    float reach = s.halfWidth + 3.4f, beam = start ? 3.4f : 2.6f;
    float height = start ? 8.6f : 8.f, halfSign = (beam - .32f) * 2;
    simd_float3 r = s.right, up = s.up, front = frame.columns[2], white = V(1,1,1);
    simd_float3 header = s.position + up*height;
    simd_float3 face = header + up*(beam*.5f) + front*1.52f;
    simd_float2 atlas = {256,256};
    Box(mesh, SlotHull, header, frame, V(2*reach+2,beam,3), white, YES, nil);
    Box(mesh, SlotTrim, header + up*beam, frame, V(2*reach+2.25f,.32f,3.24f), white, YES, nil);
    Panel(mesh, SlotBoards, face, r*halfSign, up*(beam*.5f-.16f),
          (simd_float4){0,row*64,256,row*64+64}, atlas);
    for (int side = -1; side <= 1; side += 2) {
        simd_float3 out = r*side, foot = s.position + out*reach;
        Box(mesh, SlotHull, foot - up*1.25f, frame, V(2,height+1.25f,2.8f), white, NO, nil);
        Box(mesh, SlotTrim, foot - up*1.25f, frame, V(2.42f,4.35f,3.1f), white, YES, nil);
        Panel(mesh, SlotGantry, foot + up*1.85f + front*1.57f, r*1.16f, up*1.15f,
              (simd_float4){128,0,256,128}, atlas);
        for (int k = 0; k < 3; k++) {
            float span = (height - 3.1f) / 3;
            Panel(mesh, SlotGantry, foot + up*(3.1f + (k+.5f)*span) + front*1.42f,
                  r*.96f, up*(span*.5f), (simd_float4){0,0,128,128}, atlas);
        }
        simd_float3 knee = foot + up*4.4f, shoulder = header + out*(reach-4.3f);
        Spar(mesh, SlotTrim, knee, shoulder, front, 1.08f, 2.24f);
        Spar(mesh, SlotLamp, knee, shoulder, front, .12f, 2.28f);
        float bay = (reach + .92f - halfSign) * .5f;
        for (int k = 0; k < 2; k++) {
            simd_float3 centre = face + out*(halfSign + (k+.5f)*bay);
            float radius = fminf(beam*.40f, bay*.42f);
            Panel(mesh, SlotGantry, centre, r*(bay*.5f), up*(beam*.5f-.08f),
                  (simd_float4){0,128,128,256}, atlas);
            if (start)
                Panel(mesh, SlotSignal, centre + front*.04f, r*radius, up*radius,
                      (simd_float4){128,128,256,256}, atlas);
        }
    }
}

@implementation CityScenery
+ (SCNNode *)buildPath:(TrackPath *)path lampPairs:(NSMutableData *)pairs startSignal:(SCNMaterial *)signal {
    TrackTheme theme = path.definition.theme;
    uint64_t seed = path.definition.seed;
    SplitMix64 rng = SplitMix64Make(seed + 909);
    MeshBuilder *mesh = [[MeshBuilder alloc] initWithMaterialCount:CitySlotCount colors:YES secondUV:NO];
    float floorY = FLT_MAX;
    for (NSInteger i = 0; i < path.stepCount; i++) floorY = fminf(floorY, path.samples[i].position.y);
    floorY -= 190;
    NSData *plan = TrackSectionsPlan(path);
    const TrackSection *sections = plan.bytes;
    NSMutableData *placed = [NSMutableData data];
    NSInteger terminal = (NSInteger)(128 * path.stepCount / path.totalLength);
    PathSample site = [path sampleAt:terminal];
    Tower reservation = {site.position.x, site.position.z, site.halfWidth + 43};
    [placed appendBytes:&reservation length:sizeof(reservation)];
    Terminal(mesh, site, floorY, theme.landmark, path.definition.signDirectory ? 4 : 3);
    if (path.definition.tracksideSpans) {
        BuildDistricts(mesh, path, sections, placed, floorY);
    } else {
        [self buildTowers:path sections:sections floorY:floorY rng:&rng placed:placed mesh:mesh];
        simd_float2 mid = (path.boundsMin + path.boundsMax) / 2;
        float reach = 4000;
        [mesh flatQuad:SlotFloor
                     a:V(mid.x - reach, floorY, mid.y + reach)
                     b:V(mid.x + reach, floorY, mid.y + reach)
                     c:V(mid.x + reach, floorY, mid.y - reach)
                     d:V(mid.x - reach, floorY, mid.y - reach)
              uvOrigin:simd_make_float2(0, 0)
                 color:V(1, 1, 1)];
    }
    [self buildPylons:path floorY:floorY mesh:mesh];
    NSArray<SCNNode *> *signs = [self buildGates:path sections:sections rng:&rng mesh:mesh lampPairs:pairs];
    SCNNode *turnChevrons = [self turnChevronsForPath:path sections:sections];
    NSString *directory = path.definition.signDirectory;
    SCNMaterial *gantry = directory ? PaintedMaterial([directory stringByAppendingPathComponent:@"gantry.png"], NO) : nil;
    if (signal) {
        signal.lightingModelName = SCNLightingModelConstant;
        signal.diffuse.contents = gantry.diffuse.contents;
        signal.diffuse.magnificationFilter = signal.diffuse.minificationFilter = SCNFilterModeNearest;
        signal.diffuse.mipFilter = SCNFilterModeNearest;
        signal.diffuse.maxAnisotropy = 1;
    }
    // Resolve only populated slots. An authored street never bakes the city grid.
    SCNGeometry *geometry = [mesh geometryWithMaterialForSlot:^SCNMaterial *(NSInteger slot) {
        switch ((CitySlot)slot) {
        case SlotFacadeA:
        case SlotFacadeB:
        case SlotFacadeC: {
            if (path.definition.facadeImages) return PaintedMaterial(path.definition.facadeImages[slot], YES);
            TextureSet *t = [ProceduralTextures facadeVariant:slot theme:theme seed:seed + 70 + (uint64_t)slot];
            return [t materialName:[NSString stringWithFormat:@"facade-%ld", (long)slot]
                              tile:simd_make_float2(48, 48) glow:2.55];
        }
        case SlotHull: {
            SCNMaterial *hull = [TrackMeshBuilder hullMaterialTheme:theme seed:seed];
            for (SCNMaterialProperty *p in
                 @[ hull.diffuse, hull.metalness, hull.roughness, hull.emission, hull.normal ])
                p.contentsTransform = SCNMatrix4MakeScale(1 / 8.f, 1 / 8.f, 1);
            return hull;
        }
        case SlotNeonA: return [TrackMeshBuilder neon:theme.neonA intensity:3.2];
        case SlotNeonB: return [TrackMeshBuilder neon:theme.neonB intensity:3.2];
        case SlotFloor:
            return [[ProceduralTextures cityFloorTheme:theme seed:seed + 80]
                materialName:@"city-floor" tile:simd_make_float2(800, 800) glow:1.5];
        case SlotLamp: return [TrackMeshBuilder neon:theme.window intensity:2];
        case SlotServicePaint: return CityPaint(@"service paint", V(.62f, .34f, .09f), .66);
        case SlotTrim: return CityPaint(@"city trim", V(.28f, .32f, .37f), .62);
        case SlotDisplay:
            if (!directory) return DisplayMaterial(theme);
            return PaintedMaterial([directory stringByAppendingPathComponent:@"sponsors.png"], NO);
        case SlotBoards: return PaintedMaterial([directory stringByAppendingPathComponent:@"boards.png"], NO);
        case SlotDigits: return PaintedMaterial([directory stringByAppendingPathComponent:@"digits.png"], NO);
        case SlotGantry: return gantry;
        case SlotSignal: return signal;
        case CitySlotCount: return nil;
        }
    }];
    SCNNode *node = [SCNNode nodeWithGeometry:geometry];
    node.name = @"city";
    node.castsShadow = NO;
    if (turnChevrons) [node addChildNode:turnChevrons];
    for (SCNNode *s in signs) [node addChildNode:s];
    return node;
}
+ (void)buildTowers:(TrackPath *)path
           sections:(const TrackSection *)sections
             floorY:(float)floorY
                rng:(SplitMix64 *)rng
             placed:(NSMutableData *)placed
               mesh:(MeshBuilder *)mesh {
    float step = path.totalLength / (float)path.stepCount;
    float spacing[][4] = {{31, 51, 22, 89}, {57, 91, 112, 320}}, sizes[][2] = {{24, 44}, {39, 78}},
          rises[][2] = {{-35, 120}, {40, 260}};
    for (int ring = 0; ring < 2; ring++)
        for (int si = 0; si < 2; si++) {
            float side = si ? 1 : -1, arc = FRange(rng, 0, 40);
            while (arc < path.totalLength) {
                PathSample s = [path sampleAt:(NSInteger)(arc / step)];
                arc += FRange(rng, spacing[ring][0], spacing[ring][1]);
                float width = FRange(rng, sizes[ring][0], sizes[ring][1]),
                      depth = FRange(rng, sizes[ring][0], sizes[ring][1]),
                      radius = .5f * sqrtf(width * width + depth * depth);
                simd_float3 forward = simd_normalize(V(s.forward.x, 0, s.forward.z)),
                            right = simd_cross(forward, V(0, 1, 0));
                float offset = s.halfWidth + FRange(rng, spacing[ring][2], spacing[ring][3]) + depth / 2;
                simd_float3 base = s.position + right * (side * offset);
                float top = s.position.y + FRange(rng, rises[ring][0], rises[ring][1]);
                NSInteger style = IntRange(rng, 0, 3);
                float shade = FRange(rng, .7f, 1.1f), details[4];
                for (int k = 0; k < 4; k++) details[k] = FRange(rng, 0, 1);
                // Allow for projecting balconies and the rotating floor plates.
                radius = fmaxf(radius + 1.5f, .61f * fmaxf(width, depth));
                if (!ReserveLot(placed, path, sections, base, radius, 14)) continue;
                [self addTowerAt:V(base.x, floorY, base.z)
                           basis:Upright(right)
                            size:V(width, top - floorY, depth)
                           style:style
                        district:(NSInteger)((path.definition.seed / 10 + (uint64_t)(arc / 380)) % 4)
                           shade:shade
                         details:details
                            mesh:mesh];
            }
        }
}
+ (void)addTowerAt:(simd_float3)o
             basis:(simd_float3x3)b
              size:(simd_float3)s
             style:(NSInteger)style
          district:(NSInteger)district
             shade:(float)shade
           details:(float *)d
              mesh:(MeshBuilder *)mesh {
    simd_float3 color = V(shade, shade, shade);
    NSInteger neon = d[0] < .5f ? SlotNeonA : SlotNeonB;
    // Neighbouring lots share an architectural character, with other
    // building types mixed in to keep each skyline irregular.
    NSInteger type = d[2] < .56f ? district : (NSInteger)(d[1] * 4);
    if (type == 0) {
        Observatory(mesh, o, b, s, neon, color, d[3]);
        return;
    }
    if (type == 1) {
        SkyCourt(mesh, o, b, s, neon, color, d[3]);
        return;
    }
    if (type == 2) {
        Terraces(mesh, o, b, s, neon, color, d[3]);
        return;
    }
    float body = s.y * (.68f + d[1] * .2f);
    Box(mesh, style, o, b, V(s.x, body, s.z), color, YES, @(SlotHull));
    // Broken vertical light runs and recessed sky lounges break up the
    // facade grid. Stay inside the clearance used to place each building.
    for (int side = -1; side <= 1; side += 2) {
        simd_float3 edge = o + b.columns[0] * (side * .42f * s.x);
        float rise = body * (side > 0 ? .98f : .71f);
        Box(mesh, SlotTrim, edge, b, V(s.x * .078f, rise, s.z + .34f), color, YES, nil);
        Box(mesh, neon, edge + V(0, rise * .57f, 0), b, V(.47f, rise * .42f, s.z + .51f),
            V(1, 1, 1), YES, nil);
    }
    float deck = body * (.61f + .22f*d[3]);
    Box(mesh, SlotHull, o + V(0, deck, 0), b, V(s.x + .68f, 3.9f, s.z + .7f), color, YES, nil);
    Box(mesh, SlotLamp, o + V(0, deck + .72f, 0), b, V(s.x + .77f, .46f, s.z + .79f), color, YES, nil);
    if (d[2] > .72f)
        Box(mesh, neon, o + V(0, body - 4, 0), b, V(s.x + .8f, 1, s.z + .8f), V(1, 1, 1), YES, nil);
    float roof = body;
    if (d[2] < .75f) {
        float h = s.y - body, inset = .55f + d[3] * .25f;
        Box(mesh, style, o + V(0, roof, 0), b, V(s.x * inset, h * .7f, s.z * inset), color * .9f, YES,
            @(SlotHull));
        roof += h * .7f;
    }
    // Keep the projections within the existing tower clearance.
    if (style == SlotFacadeC) {
        for (int k = -1; k <= 1; k++) {
            simd_float3 fin = simd_mul(b, V((float)k * s.x * .27f, 0, 0));
            Box(mesh, SlotTrim, o + fin, b, V(1.05f, body * .91f, s.z + .52f), color, YES, nil);
        }
    }
    float roofWidth = s.x * (roof > body ? .55f : .89f);
    float roofDepth = s.z * (roof > body ? .55f : .89f);
    if (d[1] > .32f) {
        for (int side = -1; side <= 1; side += 2) {
            simd_float3 centre = o + b.columns[0]*(side*(s.x*.5f+.63f)) + V(0,body*.84f,0);
            Billboard(mesh, centre, b.columns[2] * side, fminf(s.z*.72f, body*.15f), (int)(d[0]*2.99f), 3);
        }
    }
    if (style != SlotFacadeB) {
        float depth = roofDepth * .31f;
        for (int k = -1; k <= 1; k += 2) {
            simd_float3 equipment = simd_mul(b, V((float)k * roofWidth * .29f, roof, 0));
            Box(mesh, SlotHull, o + equipment, b, V(roofWidth * .29f, 2.8f, depth), color, YES, nil);
            Box(mesh, SlotTrim, o + equipment + V(0, 2.8f, 0), b, V(roofWidth * .32f, .35f, depth * 1.12f),
                color, YES, nil);
        }
    }
    if (d[3] < .55f) {
        Box(mesh, SlotHull, o + V(0, roof, 0), b, V(1.6f, 26 + d[1] * 30, 1.6f), V(.6f, .6f, .6f), YES, nil);
        Box(mesh, SlotNeonB, o + V(0, roof + 26 + d[1] * 30, 0), b, V(1.4f, 1.4f, 1.4f), V(1, 1, 1), YES,
            nil);
    }
    if (d[0] > .88f) {
        simd_float3 corner = simd_mul(b, V(s.x / 2 * (d[1] < .5f ? 1 : -1), 0, s.z / 2));
        Box(mesh, neon, o + corner + V(0, body * .35f, 0), b, V(1.2f, body * .6f, 1.2f), V(1, 1, 1), YES,
            nil);
    }
}
+ (void)buildPylons:(TrackPath *)path floorY:(float)floorY mesh:(MeshBuilder *)mesh {
    NSInteger per = TrackPathSectionSamples;
    for (NSInteger section = 4; section < path.sectionCount; section += 8) {
        PathSample s = path.samples[section * per];
        simd_float3 forward = simd_normalize(V(s.forward.x, 0, s.forward.z)),
                    right = simd_cross(forward, V(0, 1, 0));
        simd_float3x3 upright = Upright(right), frame = Basis(s.right, s.up, simd_cross(s.right, s.up));
        simd_float3 underside = s.position - s.up * TrackMeshBuilderKeelDepth;
        Box(mesh, SlotHull, underside - s.up * 2.2f, frame, V(s.halfWidth * 1.3f, 2.2f, 6), V(.9f, .9f, .9f),
            YES, nil);
        float top = underside.y - 1.6f;
        Box(mesh, SlotHull, V(s.position.x, floorY, s.position.z), upright, V(3.6f, top - floorY, 3.6f),
            V(.8f, .8f, .8f), NO, nil);
    }
}
+ (SCNNode *)turnChevronsForPath:(TrackPath *)path sections:(const TrackSection *)sections {
    NSInteger per = TrackPathSectionSamples;
    float step = path.totalLength / (float)path.stepCount;
    const float spacing = 3.2f;
    MeshBuilder *mesh = [[MeshBuilder alloc] initWithMaterialCount:1 colors:NO secondUV:NO];
    for (NSInteger section = 0; section < path.sectionCount; section += 2) {
        if (sections[section].hasEnclosure) continue;
        float mean = 0;
        for (NSInteger j = 0; j < per; j++) mean += path.samples[section * per + j].curvature;
        mean /= per;
        if (fabsf(mean) < TrackSectionsBendCurvature) continue;
        float side = mean > 0 ? -1 : 1;
        float centre = step * (section * per + per / 2);
        float start = centre - spacing * (TurnChevronCount - 1) * .5f;
        float end = start + spacing * (TurnChevronCount - 1);
        // Keep each bank of chevrons together and off the tunnel portals.
        NSInteger firstSection = (NSInteger)floorf((start - 1.1f) / (step * per));
        NSInteger lastSection = (NSInteger)floorf((end + .7f) / (step * per));
        if (firstSection < 0 || lastSection >= path.sectionCount) continue;
        BOOL open = YES;
        for (NSInteger i = firstSection; i <= lastSection; i++)
            if (sections[i].hasEnclosure) open = NO;
        if (!open) continue;
        for (int i = 0; i < TurnChevronCount; i++) {
            PathSample frame = [path frameAt:start + i * spacing];
            AddTurnChevron(mesh, frame, side, (float)i / TurnChevronCount);
        }
    }
    if (mesh.isEmpty) return nil;
    SCNGeometry *geometry = [mesh geometryMaterials:@[ TurnChevronMaterial() ] skipping:[NSSet set]];
    SCNNode *node = [SCNNode nodeWithGeometry:geometry];
    node.name = @"turn-chevrons";
    node.castsShadow = NO;
    node.renderingOrder = 11;
    return node;
}
+ (NSArray<SCNNode *> *)buildGates:(TrackPath *)path
                          sections:(const TrackSection *)sections
                               rng:(SplitMix64 *)rng
                              mesh:(MeshBuilder *)mesh lampPairs:(NSMutableData *)pairs {
    TrackTheme theme = path.definition.theme;
    NSMutableArray *signs = [NSMutableArray array];
    NSInteger per = TrackPathSectionSamples, section = 0, index = 0;
    for (NSInteger i = 1; i < path.sectionCount; i += 2) {
        if (sections[i].hasEnclosure || sections[i].trackside == TracksideBridge) continue;
        if (sections[i].trackside == TracksideStreet && i % 4 != 1) continue;
        PathSample road = path.samples[i * per + per / 2];
        simd_float3 normal = simd_cross(road.right, road.up);
        TrackLampPair pair = {.span = (NSUInteger)i / TrackShadowSpanSections};
        for (int side = -1; side <= 1; side += 2) {
            simd_float3 outward = road.right * side;
            simd_float3 foot = road.position + outward * (road.halfWidth + TrackMeshBuilderShoulder + .86f);
            float height = i % 6 == 1 ? 8.5f : 5.9f;
            simd_float3 elbow = foot + outward * 1.25f + road.up * height;
            simd_float3 tip = elbow + road.up * 1.8f - outward * (height * .69f);
            unsigned post = side < 0 ? 0 : 2;
            pair.spars[post] = Spar(mesh, SlotHull, foot - road.up * 1.2f, elbow, normal, .68f, 1.06f);
            pair.spars[post + 1] = Spar(mesh, SlotTrim, elbow, tip, normal, .53f, 1.12f);
            Spar(mesh, SlotLamp, elbow - road.up * .27f, tip - road.up * .27f, normal, .16f, 1.15f);
            Spar(mesh, side < 0 ? SlotNeonB : SlotNeonA, foot + road.up, elbow, normal, .16f, 1.11f);
        }
        [pairs appendBytes:&pair length:sizeof(pair)];
    }
    while (section < path.sectionCount - 3) {
        if (sections[section].hasEnclosure || sections[section].trackside == TracksideBridge) {
            section++;
            continue;
        }
        PathSample s = path.samples[section * per + per / 2];
        simd_float3x3 frame = Basis(s.right, s.up, simd_cross(s.right, s.up));
        if (path.definition.signDirectory) {
            PaintedGate(mesh, s, frame, index++);
            section += IntRange(rng, 9, 16);
            continue;
        }
        BOOL start = section == 0;
        NSInteger neon = (start || index % 2 == 1) ? SlotNeonB : SlotNeonA;
        float reach = s.halfWidth + TrackMeshBuilderShoulder + 1.2f, height = start ? 9.5f : 8,
              beam = start ? 2.4f : 1.4f;
        simd_float3 white = V(1.1f, 1.1f, 1.1f);
        for (int side = -1; side <= 1; side += 2) {
            simd_float3 foot = s.position + s.right * (side * reach) - s.up * 1.2f;
            simd_float3 knee = foot + s.up * (height * .58f);
            simd_float3 shoulder = foot + s.up * (height + 1.32f) - s.right * (side * reach * .48f);
            Spar(mesh, SlotHull, knee, shoulder, frame.columns[2], 1.09f, 2.67f);
            Spar(mesh, neon, knee, shoulder, frame.columns[2], .21f, 2.76f);
            Box(mesh, SlotHull, foot, frame, V(1.4f, height + 1.2f, 2.4f), white, NO, nil);
            Box(mesh, SlotServicePaint, foot, frame, V(1.62f, 2.25f, 2.62f), white, YES, nil);
            Box(mesh, SlotTrim, foot + s.up * 2.25f, frame, V(1.58f, .40f, 2.62f), white, YES, nil);
            if (start) {
                Box(mesh, SlotTrim, foot + s.up * 5.2f, frame, V(1.96f, 5.7f, 2.9f), white, YES, nil);
                Box(mesh, neon, foot + s.up * 5.65f, frame, V(.18f, 4.65f, 3.02f), white, YES, nil);
                Box(mesh, SlotTrim, foot + s.up * (height + beam + 1.2f), frame, V(1.7f, 1.28f, 2.7f),
                    white, YES, nil);
                Box(mesh, SlotLamp, foot + s.up * (height + beam + 2.45f), frame, V(1.0f, .25f, 1.1f),
                    white, YES, nil);
            }
        }
        simd_float3 header = s.position + s.up * height;
        Box(mesh, SlotHull, header, frame, V(reach * 2 + 1.4f, beam, 2.8f), white, YES, nil);
        Box(mesh, SlotTrim, header, frame, V(reach * 2 + 1.65f, .24f, 2.96f), white, YES, nil);
        Box(mesh, neon, header + s.up * (beam - .14f), frame, V(reach * 2 + 1.55f, .15f, 2.91f), white, YES, nil);
        if (start) {
            Box(mesh, SlotTrim, header + s.up * beam, frame, V(reach * 2 + 1.65f, .42f, 3.15f), white, YES, nil);
            for (int side = -1; side <= 1; side += 2) {
                for (int i = 0; i < 3; i++) {
                    simd_float3 light = header + s.right * (side * (2.1f + i * .69f)) - s.up * .40f;
                    Box(mesh, SlotLamp, light, frame, V(.47f, .29f, 2.92f), white, YES, nil);
                }
            }
        }
        float xs[] = {-.6f, -.2f, .2f, .6f};
        for (int i = 0; i < 4; i++)
            Box(mesh, SlotLamp, s.position + s.right * (xs[i] * s.halfWidth) + s.up * (height - .25f), frame,
                V(1.6f, .25f, .8f), V(1, 1, 1), YES, nil);
        NSString *words[] = {@"MAX 600 KPH", @"CAUTION", @"GO"};
        BOOL numbered = start || index % 3 != 0;
        NSString *text = start      ? @"START"
                         : numbered ? [NSString stringWithFormat:@"%02ld", (long)index]
                                    : words[(index / 3) % 3];
        simd_float3 amber = V(1, .68f, .12f),
                    color = numbered ? (neon == SlotNeonB ? theme.neonB : theme.neonA) : amber;
        ProceduralTexturesLettering *letter = [ProceduralTextures sign:text color:color height:128];
        simd_float3 forward = simd_cross(s.up, s.right);
        float sh = beam * .8f, half = fminf(sh * letter.aspect, s.halfWidth * 1.6f) / 2;
        simd_float3 face = s.position + s.up * (height + beam / 2) - forward * 1.45f;
        [signs addObject:SignNode(letter.image, @[
                   SignPair(face - s.right * half - s.up * sh / 2, face + s.right * half - s.up * sh / 2),
                   SignPair(face - s.right * half + s.up * sh / 2, face + s.right * half + s.up * sh / 2)
               ])];
        if (!start && numbered) {
            NSInteger centre = section * per + per / 2;
            float length = 10, halfDeck = fminf(length * letter.aspect, 9) / 2;
            NSMutableArray *rows = [NSMutableArray array];
            for (int k = -9; k <= -4; k++) {
                PathSample d = [path sampleAt:centre + k];
                simd_float3 p = d.position + d.up * .05f;
                [rows addObject:SignPair(p - d.right * halfDeck, p + d.right * halfDeck)];
            }
            [signs addObject:SignNode(letter.image, rows)];
        }
        section += IntRange(rng, 9, 16);
        index++;
    }
    return signs;
}
@end
