#import "../Car/Car.h"
#import "Procedural/Procedural.h"
#import "Track.h"

@interface TrackMeshBuilder ()
+ (SCNNode *)sceneryNodeForPath:(TrackPath *)path;
@end

@implementation RaceTrackWorld
- (instancetype)initWithTrack:(TrackPath *)track {
    if ((self=[super init])) {
        _node=[SCNNode node];
        [_node addChildNode:[TrackMeshBuilder sceneryNodeForPath:track]];
        [_node addChildNode:[CityScenery buildPath:track]];
    }
    return self;
}
@end

const float TrackSectionsBendCurvature = .0035f;
const NSInteger TrackMeshBuilderHeadlightReceiverMask = 1 << 1;
const float TrackMeshBuilderBarrierOffset = .55f, TrackMeshBuilderKeelDepth = 2.6f,
            TrackMeshBuilderShoulder = 1.7f;
const float TrackRailInnerOffset = .8f, TrackRailOuterOffset = 1.4f, TrackRailHeight = 1.3f;
static uint64_t Bound(SplitMix64 *r, uint64_t n) {
    uint64_t threshold = (uint64_t)(-n) % n;
    for (;;) {
        __uint128_t product = (__uint128_t)SplitMix64Next(r) * n;
        if ((uint64_t)product >= threshold) return (uint64_t)(product >> 64);
    }
}
NSData *TrackSectionsPlan(TrackPath *path) {
    NSInteger n = path.sectionCount, per = TrackPathSectionSamples;
    NSMutableData *curvData = [NSMutableData dataWithLength:(NSUInteger)n * sizeof(float)];
    float *curv = curvData.mutableBytes;
    for (NSInteger s = 0; s < n; s++) {
        float sum = 0;
        for (NSInteger j = 0; j < per; j++) sum += path.samples[s * per + j].curvature;
        curv[s] = sum / (float)per;
    }
    SplitMix64 rng = SplitMix64Make(path.definition.seed + 303);
    DeckPattern accents[] = {DeckPatternChevrons, DeckPatternBarcode, DeckPatternGrate, DeckPatternBands},
                motifs[3][6];
    for (int m = 0; m < 3; m++) {
        motifs[m][0] = DeckPatternPlain;
        motifs[m][1] = DeckPatternChevrons;
        motifs[m][2] = DeckPatternPlain;
        motifs[m][3] = m == 0 ? DeckPatternBoost : accents[Bound(&rng, 4)];
        motifs[m][4] = DeckPatternPlain;
        motifs[m][5] = accents[Bound(&rng, 4)];
    }
    NSMutableData *out = [NSMutableData dataWithLength:(NSUInteger)n * sizeof(TrackSection)];
    TrackSection *sections = out.mutableBytes;
    Enclosure *enclosures = NULL;
    NSInteger ec = 0;
    NSData *enData = path.definition.enclosures ?: EnclosureRandom(path.definition.seed);
    enclosures = (Enclosure *)enData.bytes;
    ec = (NSInteger)(enData.length / sizeof(Enclosure));
    EnclosureKind *kind = calloc((size_t)n, sizeof(*kind));
    BOOL *has = calloc((size_t)n, sizeof(BOOL));
    for (NSInteger e = 0; e < ec; e++) {
        NSInteger first = MAX(2, (NSInteger)floorf(enclosures[e].start * (float)n + .5f));
        NSInteger last = MIN(n - 3, first + MAX(3, (NSInteger)floorf(enclosures[e].length * (float)n + .5f)));
        if (first <= last)
            for (NSInteger i = first; i <= last; i++) {
                has[i] = YES;
                kind[i] = enclosures[e].kind;
            }
    }
    for (NSInteger i = 0; i < n; i++) {
        float here = curv[i], ahead = fmaxf(fabsf(curv[(i + 1) % n]), fabsf(curv[(i + 2) % n]));
        TrackSection s = {.deck = DeckPatternPlain, .wall = WallPatternStrip};
        if (i == 0) {
            s.deck = DeckPatternStart;
        } else if (fabsf(here) < TrackSectionsBendCurvature && ahead >= TrackSectionsBendCurvature) {
            s.deck = DeckPatternBands;
            s.wall = WallPatternHazard;
        } else if (fabsf(here) >= TrackSectionsBendCurvature) {
            s.wall = WallPatternBlocks;
        } else {
            s.deck = motifs[(i / 12) % 3][i % 6];
            s.wall = i % 3 == 1 ? WallPatternLabel : WallPatternStrip;
        }
        s.hasEnclosure = has[i];
        s.enclosure = kind[i];
        s.portalIn = has[i] && !has[(i + n - 1) % n];
        s.portalOut = has[i] && !has[(i + 1) % n];
        sections[i] = s;
    }
    free(kind);
    free(has);
    return out;
}
typedef struct {
    float scale, offset, y;
} ProfilePoint;
typedef NS_ENUM(NSInteger, PieceKind) {
    PieceDeck,
    PieceGutter,
    PieceWallRight,
    PieceWallLeft,
    PieceHull,
    PieceBelly,
    PieceTunnelWall,
    PieceTunnelLight
};
typedef struct {
    ProfilePoint a, b;
    PieceKind kind;
} Piece;
static ProfilePoint P(float s, float o, float y) {
    return (ProfilePoint){s, o, y};
}
static simd_float2 ProfilePos(ProfilePoint p, float w) {
    return simd_make_float2(w * p.scale + p.offset, p.y);
}
static void EnclosureRings(EnclosureKind kind, ProfilePoint inner[8], ProfilePoint outer[8]) {
    EnclosureShape sh = EnclosureKindShape(kind);
    float w = 1.4f + sh.margin, thick = 1.6f, wo = w + thick, ho = sh.height + thick, co = sh.chamfer + .7f;
    inner[0] = P(1, 1.4f, 1.3f);
    inner[1] = P(1, w, 1.3f);
    inner[2] = P(1, w, sh.height - sh.chamfer);
    inner[3] = P(1, w - sh.chamfer, sh.height);
    inner[4] = P(-1, -(w - sh.chamfer), sh.height);
    inner[5] = P(-1, -w, sh.height - sh.chamfer);
    inner[6] = P(-1, -w, 1.3f);
    inner[7] = P(-1, -1.4f, 1.3f);
    outer[0] = P(1, 1.7f, -.4f);
    outer[1] = P(1, wo, -.4f);
    outer[2] = P(1, wo, ho - co);
    outer[3] = P(1, wo - co, ho);
    outer[4] = P(-1, -(wo - co), ho);
    outer[5] = P(-1, -wo, ho - co);
    outer[6] = P(-1, -wo, -.4f);
    outer[7] = P(-1, -1.7f, -.4f);
}
static NSInteger BuildEnclosurePieces(EnclosureKind kind, Piece *out) {
    ProfilePoint a[8], b[8];
    EnclosureRings(kind, a, b);
    PieceKind k[7] = {PieceHull,        PieceTunnelWall, PieceTunnelLight, PieceTunnelWall,
                      PieceTunnelLight, PieceTunnelWall, PieceHull};
    for (int i = 0; i < 7; i++) out[i] = (Piece){a[i], a[i + 1], k[i]};
    for (int i = 0; i < 7; i++) out[i + 7] = (Piece){b[i + 1], b[i], PieceHull};
    return 14;
}
static Piece BaseProfile[12];
static dispatch_once_t profileOnce;
static void InitProfile(void) {
    dispatch_once(&profileOnce, ^{
        ProfilePoint p[12] = {P(-1, 0, 0), P(1, 0, 0), P(1, .4f, 0),
                              P(1, TrackRailInnerOffset, TrackRailHeight),
                              P(1, TrackRailOuterOffset, TrackRailHeight),
                              P(1, TrackMeshBuilderShoulder, -.4f),
                              P(.4f, 0, -2.6f), P(-.4f, 0, -2.6f),
                              P(-1, -TrackMeshBuilderShoulder, -.4f),
                              P(-1, -TrackRailOuterOffset, TrackRailHeight),
                              P(-1, -TrackRailInnerOffset, TrackRailHeight), P(-1, -.4f, 0)};
        PieceKind k[12] = {PieceDeck,  PieceGutter, PieceWallRight, PieceHull, PieceHull,     PieceHull,
                           PieceBelly, PieceHull,   PieceHull,      PieceHull, PieceWallLeft, PieceGutter};
        for (int i = 0; i < 12; i++) BaseProfile[i] = (Piece){p[i], p[(i + 1) % 12], k[i]};
    });
}
static simd_float3 Make3(float x, float y, float z) {
    return simd_make_float3(x, y, z);
}
static uint32_t AddV(MeshBuilder *m, simd_float3 p, simd_float3 n, simd_float2 uv) {
    return [m vertex:p normal:n uv:uv color:Make3(1, 1, 1) uv2:simd_make_float2(0, 0)];
}
// Intersect the reflected view with the illuminated rail on the banked
// road. Derivatives recover the local metre scale even on widening corners.
static void ReflectRails(SCNMaterial *deck, TrackTheme theme) {
    deck.shaderModifiers = @{ SCNShaderModifierEntryPointSurface :
        @"#pragma arguments\n"
         "float3 railLight;\n"
         "#pragma body\n"
         "float2 uv = _surface.diffuseTexcoord;\n"
         "float3 dpdx = dfdx(_surface.position), dpdy = dfdy(_surface.position);\n"
         "float3 n = normalize(_surface.normal), v = normalize(_surface.view);\n"
         "float3 across = dpdx * dfdy(uv.y) - dpdy * dfdx(uv.y);\n"
         "float det = dfdx(uv.x) * dfdy(uv.y) - dfdy(uv.x) * dfdx(uv.y);\n"
         "float span = max(length(across), 1e-8);\n"
         "float3 right = across * (sign(det) / span);\n"
         "float width = clamp(span / max(abs(det), 1e-9), 6.0, 60.0);\n"
         "float pitch = max(dot(n,v), 0.035);\n"
         "float slope = dot(reflect(-v, n), right) / pitch;\n"
         "float distance = (uv.x - 0.5) * width;\n"
         "float rough = saturate(_surface.roughness);\n"
         "float scatter = 0.30 + rough * 2.8;\n"
         "float edge = (abs(distance + slope * 1.06) - (0.5*width + 0.6)) / scatter;\n"
         "float shelf = (abs(distance + slope * 6.3) - (0.5*width - 0.5)) / (scatter * 1.8);\n"
         "float pool = 0.35 + 0.65 * pow(0.5 + 0.5*cos(uv.y * 6.283), 3.0);\n"
         "float fresnel = (1.0 - pitch) * (1.0 - rough);\n"
         "_surface.emission.rgb += fresnel * fresnel * (railLight * exp(-edge*edge) * 0.68\n"
         "                          + float3(1.0,0.78,0.5) * exp(-shelf*shelf) * pool * 0.28);\n" };
    [deck setValue:[NSValue valueWithSCNVector3:SCNVector3FromFloat3(theme.neonA)] forKey:@"railLight"];
}

@implementation TrackMeshBuilder
+ (SCNMaterial *)hullMaterialTheme:(TrackTheme)t seed:(uint64_t)s {
    return [[ProceduralTextures hullTheme:t seed:s + 60] materialName:@"hull"
                                                                 tile:simd_make_float2(1, 1)
                                                                 glow:1];
}
+ (SCNMaterial *)neon:(simd_float3)c intensity:(CGFloat)i {
    SCNMaterial *m = [SCNMaterial material];
    m.lightingModelName = SCNLightingModelConstant;
    UIColor *color = [UIColor colorWithRed:c.x green:c.y blue:c.z alpha:1];
    m.diffuse.contents = UIColor.blackColor;
    m.emission.contents = color;
    m.emission.intensity = i;
    return m;
}
+ (SCNNode *)buildTrackNodePath:(TrackPath *)path {
    SCNNode *root = [self sceneryNodeForPath:path];
    [root childNodeWithName:@"trackMesh" recursively:NO].physicsBody = [self collisionBodyForPath:path];
    return root;
}
+ (SCNNode *)sceneryNodeForPath:(TrackPath *)path {
    InitProfile();
    TrackTheme theme = path.definition.theme;
    uint64_t seed = path.definition.seed;
    NSData *sectionData = TrackSectionsPlan(path);
    const TrackSection *sections = sectionData.bytes;
    NSInteger per = TrackPathSectionSamples;
    NSMutableData *allPieces = [NSMutableData data];
    NSInteger *starts = calloc((size_t)path.sectionCount + 1, sizeof(NSInteger));
    for (NSInteger si = 0; si < path.sectionCount; si++) {
        starts[si] = (NSInteger)(allPieces.length / sizeof(Piece));
        [allPieces appendBytes:BaseProfile length:sizeof(BaseProfile)];
        if (sections[si].hasEnclosure) {
            Piece ep[14];
            BuildEnclosurePieces(sections[si].enclosure, ep);
            [allPieces appendBytes:ep length:sizeof(ep)];
        }
    }
    starts[path.sectionCount] = (NSInteger)(allPieces.length / sizeof(Piece));
    Piece *pieces = allPieces.mutableBytes;
    NSInteger gutter = 8 + 4, hull = gutter + 1, belly = gutter + 2, twall = gutter + 3, tlight = gutter + 4;
    NSInteger apronBoost = tlight + 1;
    MeshBuilder *mesh = [[MeshBuilder alloc] initWithMaterialCount:apronBoost + 1 colors:NO secondUV:NO];
    for (NSInteger si = 0; si < path.sectionCount; si++) {
        NSInteger pc = starts[si + 1] - starts[si];
        Piece *slice = pieces + starts[si];
        uint32_t *prev = calloc((size_t)pc * 2, sizeof(uint32_t));
        for (NSInteger row = 0; row <= per; row++) {
            PathSample s = [path sampleAt:si * per + row];
            float v = (float)row / (float)per;
            uint32_t *cur = calloc((size_t)pc * 2, sizeof(uint32_t));
            for (NSInteger pi = 0; pi < pc; pi++) {
                Piece q = slice[pi];
                simd_float2 a = ProfilePos(q.a, s.halfWidth), b = ProfilePos(q.b, s.halfWidth), d = b - a;
                simd_float3 normal = simd_normalize(s.right * (-d.y) + s.up * d.x),
                            pa = s.position + s.right * a.x + s.up * a.y,
                            pb = s.position + s.right * b.x + s.up * b.y;
                simd_float2 ua = simd_make_float2(0, v), ub = simd_make_float2(1, v);
                switch (q.kind) {
                case PieceWallLeft: {
                    simd_float2 t = ua;
                    ua = ub;
                    ub = t;
                    if (sections[si].wall == WallPatternLabel) {
                        ua.y = 1 - v;
                        ub.y = 1 - v;
                    }
                    break;
                }
                case PieceHull:
                    ua = simd_make_float2(0, v * 2);
                    ub = simd_make_float2(simd_length(d) / 8, v * 2);
                    break;
                case PieceBelly:
                    ua.y = v * 2;
                    ub.y = v * 2;
                    break;
                case PieceTunnelWall:
                    if (fabsf(d.x) > fabsf(d.y)) {
                        ua.x = a.x / 8 + .5f;
                        ub.x = b.x / 8 + .5f;
                    } else {
                        ua.x = (a.y - 1.3f) / 8;
                        ub.x = (b.y - 1.3f) / 8;
                    }
                    break;
                default:
                    break;
                }
                cur[pi * 2] = AddV(mesh, pa, normal, ua);
                cur[pi * 2 + 1] = AddV(mesh, pb, normal, ub);
                if (row > 0) {
                    NSInteger slot = 0;
                    switch (q.kind) {
                    case PieceDeck:
                        // The apron covers the starting grid and extends past the line
                        // without changing the race section or hiding an active boost pad.
                        slot = sections[si].deck;
                        if (si == 0 || si >= path.sectionCount - 3)
                            slot = slot == DeckPatternBoost ? apronBoost : DeckPatternStart;
                        break;
                    case PieceWallRight:
                    case PieceWallLeft:
                        slot = 8 + sections[si].wall;
                        break;
                    case PieceGutter:
                        slot = gutter;
                        break;
                    case PieceHull:
                        slot = hull;
                        break;
                    case PieceBelly:
                        slot = belly;
                        break;
                    case PieceTunnelWall:
                        slot = twall;
                        break;
                    case PieceTunnelLight:
                        slot = tlight;
                        break;
                    }
                    [mesh quad:slot a:prev[pi * 2] b:prev[pi * 2 + 1] c:cur[pi * 2 + 1] d:cur[pi * 2]];
                }
            }
            free(prev);
            prev = cur;
        }
        free(prev);
        if (sections[si].hasEnclosure) {
            for (int exit = 0; exit <= 1; exit++)
                if (exit ? sections[si].portalOut : sections[si].portalIn) {
                    PathSample s = [path sampleAt:si * per + (exit ? per : 0)];
                    simd_float3 normal = simd_cross(s.up, s.right) * (exit ? 1 : -1);
                    ProfilePoint in[8], out[8];
                    EnclosureRings(sections[si].enclosure, in, out);
                    for (int k = 0; k < 7; k++) {
                        simd_float2 q0 = ProfilePos(in[k], s.halfWidth),
                                    q1 = ProfilePos(in[k + 1], s.halfWidth),
                                    q2 = ProfilePos(out[k], s.halfWidth),
                                    q3 = ProfilePos(out[k + 1], s.halfWidth);
                        uint32_t i0 = AddV(mesh, s.position + s.right * q0.x + s.up * q0.y, normal, q0 / 8),
                                 i1 = AddV(mesh, s.position + s.right * q1.x + s.up * q1.y, normal, q1 / 8),
                                 o0 = AddV(mesh, s.position + s.right * q2.x + s.up * q2.y, normal, q2 / 8),
                                 o1 = AddV(mesh, s.position + s.right * q3.x + s.up * q3.y, normal, q3 / 8);
                        if (exit)
                            [mesh quad:hull a:i0 b:i1 c:o1 d:o0];
                        else
                            [mesh quad:hull a:i0 b:o0 c:o1 d:i1];
                    }
                }
        }
    }
    free(starts);
    NSMutableArray *materials = [NSMutableArray array];
    for (NSNumber *x in DeckPatternAllCases()) {
        NSInteger p = x.integerValue;
        [materials addObject:[[ProceduralTextures deck:(DeckPattern)p theme:theme seed:seed + (uint64_t)p]
                                 materialName:[NSString stringWithFormat:@"deck-%ld", (long)p]
                                         tile:simd_make_float2(1, 1)
                                         glow:3.2]];
    }
    for (NSNumber *x in WallPatternAllCases()) {
        NSInteger p = x.integerValue;
        NSString *label =
            [NSString stringWithFormat:@"%@  //  MAGLOCK ZONE", path.definition.name.uppercaseString];
        [materials addObject:[[ProceduralTextures wall:(WallPattern)p
                                                 theme:theme
                                                  seed:seed + 40 + (uint64_t)p
                                                 label:label]
                                 materialName:[NSString stringWithFormat:@"wall-%ld", (long)p]
                                         tile:simd_make_float2(1, 1)
                                         glow:1]];
    }
    SCNMaterial *gut = [SCNMaterial material];
    gut.lightingModelName = SCNLightingModelPhysicallyBased;
    gut.diffuse.contents = [UIColor colorWithWhite:.62 alpha:1];
    gut.roughness.contents = @.6;
    gut.metalness.contents = @0;
    [materials addObject:gut];
    [materials addObject:[self hullMaterialTheme:theme seed:seed]];
    [materials addObject:[[ProceduralTextures bellyTheme:theme
                                                    seed:seed + 61] materialName:@"belly"
                                                                            tile:simd_make_float2(1, 1)
                                                                            glow:1.6]];
    [materials addObject:[[ProceduralTextures tunnelWallTheme:theme
                                                         seed:seed + 62] materialName:@"tunnel-wall"
                                                                                 tile:simd_make_float2(1, 1)
                                                                                 glow:2.2]];
    [materials addObject:[[ProceduralTextures tunnelLightTheme:theme
                                                          seed:seed + 63] materialName:@"tunnel-light"
                                                                                  tile:simd_make_float2(1, 1)
                                                                                  glow:3.2]];
    [materials addObject:[[ProceduralTextures apronBoostTheme:theme seed:seed + DeckPatternBoost]
                             materialName:@"apron-boost"
                                     tile:simd_make_float2(1, 1)
                                     glow:3.2]];
    for (NSNumber *pattern in DeckPatternAllCases()) ReflectRails(materials[pattern.integerValue], theme);
    ReflectRails(materials[apronBoost], theme);
    SCNNode *node = [SCNNode nodeWithGeometry:[mesh geometryMaterials:materials skipping:[NSSet set]]];
    node.name = @"trackMesh";
    node.categoryBitMask |= TrackMeshBuilderHeadlightReceiverMask;
    SCNNode *root = [SCNNode node];
    root.name = @"trackRoot";
    [root addChildNode:node];
    return root;
}
+ (SCNNode *)collisionNodeForPath:(TrackPath *)path {
    SCNNode *node = [SCNNode node];
    node.name = @"trackCollision";
    node.physicsBody = [self collisionBodyForPath:path];
    return node;
}
+ (SCNPhysicsBody *)collisionBodyForPath:(TrackPath *)path {
    MeshBuilder *coll = [self collisionGeometry:path];
    SCNPhysicsBody *body = [SCNPhysicsBody
        bodyWithType:SCNPhysicsBodyTypeStatic
               shape:[SCNPhysicsShape
                         shapeWithGeometry:[coll collisionGeometry]
                                   options:@{SCNPhysicsShapeTypeKey : SCNPhysicsShapeTypeConcavePolyhedron}]];
    body.categoryBitMask = PhysicsCategoryTrack;
    body.collisionBitMask = PhysicsCategoryCar;
    return body;
}
+ (MeshBuilder *)collisionGeometry:(TrackPath *)path {
    MeshBuilder *m = [[MeshBuilder alloc] initWithMaterialCount:1 colors:NO secondUV:NO];
    NSInteger n = path.stepCount;
    uint32_t *rows = calloc((size_t)n * 6, sizeof(uint32_t));
    for (NSInteger i = 0; i < n; i++) {
        PathSample s = path.samples[i];
        PathDeckEdges e = PathSampleDeckEdges(s);
        simd_float3 top = s.up * 6, foot = s.up;
        rows[i * 6] = AddV(m, e.left, simd_make_float3(0, 0, 0), simd_make_float2(0, 0));
        rows[i * 6 + 1] = AddV(m, e.right, simd_make_float3(0, 0, 0), simd_make_float2(0, 0));
        rows[i * 6 + 2] = AddV(m, e.left + top, simd_make_float3(0, 0, 0), simd_make_float2(0, 0));
        rows[i * 6 + 3] = AddV(m, e.left - foot, simd_make_float3(0, 0, 0), simd_make_float2(0, 0));
        rows[i * 6 + 4] = AddV(m, e.right + top, simd_make_float3(0, 0, 0), simd_make_float2(0, 0));
        rows[i * 6 + 5] = AddV(m, e.right - foot, simd_make_float3(0, 0, 0), simd_make_float2(0, 0));
    }
    for (NSInteger i = 0; i < n; i++) {
        NSInteger j = (i + 1) % n;
        uint32_t *a = rows + i * 6, *b = rows + j * 6;
        [m quad:0 a:a[0] b:a[1] c:b[1] d:b[0]];
        [m quad:0 a:a[2] b:a[3] c:b[3] d:b[2]];
        [m quad:0 a:a[5] b:a[4] c:b[4] d:b[5]];
    }
    free(rows);
    return m;
}
@end
