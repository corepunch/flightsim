#import "TrackRender.h"
#import "../../mesh/Mesh.h"

@interface TrackMeshBuilder ()
+ (SCNNode *)sceneryNodeForPath:(TrackPath *)path;
@end

@implementation RaceTrackWorld
- (instancetype)initWithTrack:(TrackPath *)track {
    if ((self=[super init])) {
        _node=[SCNNode node];
        [_node addChildNode:[TrackMeshBuilder sceneryNodeForPath:track]];
        if (track.definition.signDirectory) _startSignal = [SCNMaterial material];
        [_node addChildNode:[CityScenery buildPath:track lampPairs:nil startSignal:_startSignal]];
    }
    return self;
}
@end

const NSInteger TrackMeshBuilderHeadlightReceiverMask = 1 << 1;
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
enum {
    BasePieceCount = 12,
    EnclosurePieceCount = 14,
};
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
static void BuildEnclosurePieces(EnclosureKind kind, Piece *out) {
    ProfilePoint a[8], b[8];
    EnclosureRings(kind, a, b);
    PieceKind k[7] = {PieceHull,        PieceTunnelWall, PieceTunnelLight, PieceTunnelWall,
                      PieceTunnelLight, PieceTunnelWall, PieceHull};
    for (int i = 0; i < 7; i++) out[i] = (Piece){a[i], a[i + 1], k[i]};
    for (int i = 0; i < 7; i++) out[i + 7] = (Piece){b[i + 1], b[i], PieceHull};
}
// The kerb uses the existing coplanar gutter faces. Only the internal
// split moves, leaving the barrier, underside and collision profile intact.
static void BuildProfile(Piece out[BasePieceCount], float inset) {
    ProfilePoint p[BasePieceCount] = {P(-1, inset, 0), P(1, -inset, 0), P(1, .4f, 0),
                          P(1, TrackRailInnerOffset, TrackRailHeight),
                          P(1, TrackRailOuterOffset, TrackRailHeight),
                          P(1, TrackMeshBuilderShoulder, -.4f),
                          P(.4f, 0, -2.6f), P(-.4f, 0, -2.6f),
                          P(-1, -TrackMeshBuilderShoulder, -.4f),
                          P(-1, -TrackRailOuterOffset, TrackRailHeight),
                          P(-1, -TrackRailInnerOffset, TrackRailHeight), P(-1, -.4f, 0)};
    PieceKind k[BasePieceCount] = {PieceDeck,  PieceGutter, PieceWallRight, PieceHull, PieceHull,     PieceHull,
                       PieceBelly, PieceHull,   PieceHull,      PieceHull, PieceWallLeft, PieceGutter};
    for (int i = 0; i < BasePieceCount; i++) out[i] = (Piece){p[i], p[(i + 1) % BasePieceCount], k[i]};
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

static TextureSet *CourseHullTexture(TrackTheme theme, uint64_t seed) {
    return [ProceduralTextures hullTheme:theme seed:seed + 60];
}

@implementation TrackMeshBuilder
+ (SCNMaterial *)hullMaterialTheme:(TrackTheme)theme seed:(uint64_t)seed {
    return [CourseHullTexture(theme, seed) materialName:@"hull" tile:simd_make_float2(1, 1) glow:1];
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
+ (SCNNode *)buildTrackNodePath:(TrackPath *)path category:(NSUInteger)category collidesWith:(NSUInteger)mask {
    SCNNode *root = [self sceneryNodeForPath:path];
    [root childNodeWithName:@"trackMesh" recursively:NO].physicsBody = [self collisionBodyForPath:path category:category collidesWith:mask];
    return root;
}
+ (MeshBuilder *)courseMesh:(TrackPath *)path shelteredRows:(nullable NSMutableData *)rowsUnderCover
                 shadowEnds:(nullable NSMutableData *)shadowEnds {
    TrackTheme theme = path.definition.theme;
    NSData *sectionData = TrackSectionsPlan(path);
    const TrackSection *sections = sectionData.bytes;
    NSInteger per = TrackPathSectionSamples;
    Piece slice[BasePieceCount + EnclosurePieceCount];
    BuildProfile(slice, theme.compactSurfaces ? 1.2f : 0);
    float kerbRepeats = fmaxf(1, roundf(path.step * per / 4.f));
    uint32_t rows[2][2 * (BasePieceCount + EnclosurePieceCount)];
    uint32_t *prev = rows[0], *cur = rows[1];
    MeshBuilder *mesh = [[MeshBuilder alloc] initWithMaterialCount:CourseSlotCount colors:NO secondUV:NO];
    for (NSInteger si = 0; si < path.sectionCount; si++) {
        NSInteger pc = BasePieceCount;
        if (sections[si].hasEnclosure) {
            BuildEnclosurePieces(sections[si].enclosure, slice + BasePieceCount);
            pc += EnclosurePieceCount;
        }
        NSInteger deckSlot = TrackDeckSurface(sections[si].deck, theme.compactSurfaces);
        // Cover the grid and the section past the line without hiding an active pad.
        if (si == 0 || si >= path.sectionCount - 3)
            deckSlot = deckSlot == DeckPatternBoost ? CourseApronBoostSlot : DeckPatternStart;
        for (NSInteger row = 0; row <= per; row++) {
            PathSample s = [path sampleAt:si * per + row];
            float v = (float)row / (float)per;
            for (NSInteger pi = 0; pi < pc; pi++) {
                Piece q = slice[pi];
                simd_float2 a = ProfilePos(q.a, s.halfWidth), b = ProfilePos(q.b, s.halfWidth), d = b - a;
                simd_float3 normal = simd_normalize(s.right * (-d.y) + s.up * d.x),
                            pa = s.position + s.right * a.x + s.up * a.y,
                            pb = s.position + s.right * b.x + s.up * b.y;
                simd_float2 ua = simd_make_float2(0, v), ub = simd_make_float2(1, v);
                switch (q.kind) {
                case PieceDeck:
                    if (theme.compactSurfaces) {
                        // ReflectRails uses the full width, including the inset.
                        ua.x = .5f + .5f * a.x / s.halfWidth;
                        ub.x = .5f + .5f * b.x / s.halfWidth;
                    }
                    break;
                case PieceGutter:
                    if (theme.compactSurfaces) {
                        // U runs outwards on both sides. V follows the course.
                        ua.x = a.x < 0 ? 1 : 0;
                        ub.x = 1 - ua.x;
                        ua.y = ub.y = v * kerbRepeats;
                    }
                    break;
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
                // Leave the portal row exposed on both adjoining sections.
                // Interpolation fades the open sky over the first covered span.
                if (rowsUnderCover && q.kind == PieceDeck && sections[si].hasEnclosure &&
                    !(row == 0 && sections[si].portalIn) && !(row == per && sections[si].portalOut))
                    [rowsUnderCover appendBytes:&cur[pi * 2] length:sizeof(uint32_t)];
                if (row > 0) {
                    NSInteger slot = 0;
                    switch (q.kind) {
                    case PieceDeck:
                        slot = deckSlot;
                        break;
                    case PieceWallRight:
                    case PieceWallLeft:
                        slot = CourseWallSlot + sections[si].wall;
                        break;
                    case PieceGutter:
                        slot = CourseGutterSlot;
                        break;
                    case PieceHull:
                        slot = CourseHullSlot;
                        break;
                    case PieceBelly:
                        slot = CourseBellySlot;
                        break;
                    case PieceTunnelWall:
                        slot = CourseTunnelWallSlot;
                        break;
                    case PieceTunnelLight:
                        slot = CourseTunnelLightSlot;
                        break;
                    }
                    [mesh quad:slot a:prev[pi * 2] b:prev[pi * 2 + 1] c:cur[pi * 2 + 1] d:cur[pi * 2]];
                }
            }
            uint32_t *next = prev;
            prev = cur;
            cur = next;
        }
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
                            [mesh quad:CourseHullSlot a:i0 b:i1 c:o1 d:o0];
                        else
                            [mesh quad:CourseHullSlot a:i0 b:o0 c:o1 d:i1];
                    }
                }
        }
        // A section has its own end rows, so no triangle straddles a range.
        // Keep four sections together for shadow culling (about 64 metres).
        if (shadowEnds && ((si + 1) % TrackShadowSpanSections == 0 || si + 1 == path.sectionCount)) {
            uint32_t end = (uint32_t)(mesh.positions.length / sizeof(simd_float3));
            [shadowEnds appendBytes:&end length:sizeof(end)];
        }
    }
    return mesh;
}
+ (TextureSet *)courseTexture:(NSUInteger)slot path:(TrackPath *)path surfaces:(TrackSurfaceBaker *)surfaces {
    TrackTheme theme = path.definition.theme;
    uint64_t seed = path.definition.seed;
    if (slot < CourseWallSlot) {
        return [surfaces deck:(DeckPattern)slot apron:slot == DeckPatternStart];
    }
    if (slot < CourseGutterSlot) {
        WallPattern pattern = (WallPattern)(slot - CourseWallSlot);
        NSString *label = pattern == WallPatternLabel
            ? [NSString stringWithFormat:@"%@  //  MAGLOCK ZONE", path.definition.name.uppercaseString]
            : @"";
        return [surfaces wall:pattern label:label];
    }
    switch (slot) {
    case CourseGutterSlot:
        return theme.compactSurfaces ? [surfaces kerb] : nil;
    case CourseHullSlot:
        return CourseHullTexture(theme, seed);
    case CourseBellySlot:
        return [ProceduralTextures bellyTheme:theme seed:seed + 61];
    case CourseTunnelWallSlot:
        return [ProceduralTextures tunnelWallTheme:theme seed:seed + 62];
    case CourseTunnelLightSlot:
        return [ProceduralTextures tunnelLightTheme:theme seed:seed + 63];
    case CourseApronBoostSlot:
        return [surfaces deck:DeckPatternBoost apron:YES];
    default:
        return nil;
    }
}
+ (SCNNode *)sceneryNodeForPath:(TrackPath *)path {
    MeshBuilder *mesh = [self courseMesh:path shelteredRows:nil shadowEnds:nil];
    TrackTheme theme = path.definition.theme;
    static NSString *const names[] = {@"hull", @"belly", @"tunnel-wall", @"tunnel-light", @"apron-boost"};
    static const CGFloat glows[] = {1, 1.6, 2.2, 3.2, 3.2};
    TrackSurfaceBaker *surfaces = [[TrackSurfaceBaker alloc] initWithTrack:path.definition];
    SCNGeometry *geometry = [mesh geometryWithMaterialForSlot:^SCNMaterial *(NSInteger slot) {
        if (slot == CourseGutterSlot && !theme.compactSurfaces) {
            SCNMaterial *gutter = [SCNMaterial material];
            gutter.lightingModelName = SCNLightingModelPhysicallyBased;
            gutter.diffuse.contents = [UIColor colorWithWhite:.62 alpha:1];
            gutter.roughness.contents = @.6;
            gutter.metalness.contents = @0;
            return gutter;
        }
        NSString *name;
        CGFloat glow;
        if (slot < CourseWallSlot) {
            name = [NSString stringWithFormat:@"deck-%lu", (unsigned long)slot];
            glow = 3.2;
        } else if (slot < CourseGutterSlot) {
            name = [NSString stringWithFormat:@"wall-%lu", (unsigned long)(slot - CourseWallSlot)];
            glow = 1;
        } else if (slot == CourseGutterSlot) {
            name = @"kerb";
            glow = 2.2;
        } else {
            name = names[slot - CourseHullSlot];
            glow = glows[slot - CourseHullSlot];
        }
        SCNMaterial *material = [[self courseTexture:slot path:path surfaces:surfaces] materialName:name
                                                                         tile:simd_make_float2(1, 1)
                                                                         glow:glow];
        if (slot < CourseWallSlot || slot == CourseApronBoostSlot) ReflectRails(material, theme);
        return material;
    }];
    SCNNode *node = [SCNNode nodeWithGeometry:geometry];
    node.name = @"trackMesh";
    node.categoryBitMask |= TrackMeshBuilderHeadlightReceiverMask;
    SCNNode *root = [SCNNode node];
    root.name = @"trackRoot";
    [root addChildNode:node];
    return root;
}
+ (SCNNode *)collisionNodeForPath:(TrackPath *)path category:(NSUInteger)category collidesWith:(NSUInteger)mask {
    SCNNode *node = [SCNNode node];
    node.name = @"trackCollision";
    node.physicsBody = [self collisionBodyForPath:path category:category collidesWith:mask];
    return node;
}
+ (SCNPhysicsBody *)collisionBodyForPath:(TrackPath *)path category:(NSUInteger)category collidesWith:(NSUInteger)mask {
    MeshBuilder *coll = [self collisionGeometry:path];
    SCNPhysicsBody *body = [SCNPhysicsBody
        bodyWithType:SCNPhysicsBodyTypeStatic
               shape:[SCNPhysicsShape
                         shapeWithGeometry:[coll collisionGeometry]
                                   options:@{SCNPhysicsShapeTypeKey : SCNPhysicsShapeTypeConcavePolyhedron}]];
    body.categoryBitMask = category;
    body.collisionBitMask = mask;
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
