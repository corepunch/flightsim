#import "Procedural.h"

typedef NS_ENUM(NSInteger, CitySlot) {
  SlotFacadeA,
  SlotFacadeB,
  SlotFacadeC,
  SlotHull,
  SlotNeonA,
  SlotNeonB,
  SlotFloor,
  SlotLamp,
  SlotArrow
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
static uint64_t Bound(SplitMix64 *r, uint64_t n) {
  uint64_t threshold = (uint64_t)(-n) % n;
  for (;;) {
    __uint128_t product = (__uint128_t)SplitMix64Next(r) * n;
    if ((uint64_t)product >= threshold)
      return (uint64_t)(product >> 64);
  }
}
static NSInteger IntRange(SplitMix64 *r, NSInteger a, NSInteger b) {
  return a + (NSInteger)Bound(r, (uint64_t)(b - a));
}
static float FRange(SplitMix64 *r, float a, float b) {
  return SplitMix64Float(r, a, b);
}
static uint32_t Vert(MeshBuilder *m, simd_float3 p, simd_float3 n,
                     simd_float2 uv) {
  return [m vertex:p
            normal:n
                uv:uv
             color:V(1, 1, 1)
               uv2:simd_make_float2(0, 0)];
}
static void Box(MeshBuilder *m, NSInteger slot, simd_float3 origin,
                simd_float3x3 basis, simd_float3 size, simd_float3 color,
                BOOL top, NSNumber *topSlot) {
  [m box:slot
       origin:origin
        basis:basis
         size:size
        color:color
          top:top
      topSlot:topSlot
      vOffset:0];
}
static simd_float3x3 Basis(simd_float3 a, simd_float3 b, simd_float3 c) {
  simd_float3x3 m = {0};
  m.columns[0] = a;
  m.columns[1] = b;
  m.columns[2] = c;
  return m;
}
static simd_float3x3 Upright(simd_float3 right) {
  simd_float3 up = V(0, 1, 0);
  return Basis(right, up, simd_cross(right, up));
}
static NSData *SignPair(simd_float3 a, simd_float3 b) {
  SignRow row = {a, b};
  return [NSData dataWithBytes:&row length:sizeof(row)];
}
static SCNNode *SignNode(UIImage *image, NSArray<NSData *> *rows) {
  MeshBuilder *mesh = [[MeshBuilder alloc] initWithMaterialCount:1
                                                          colors:NO
                                                        secondUV:NO];
  uint32_t prevA = 0, prevB = 0;
  BOOL has = NO;
  for (NSUInteger r = 0; r < rows.count; r++) {
    const SignRow *pair = rows[r].bytes;
    float v = 1 - (float)r / (float)(rows.count - 1);
    uint32_t ia = Vert(mesh, pair->a, V(0, 1, 0), simd_make_float2(0, v)),
             ib = Vert(mesh, pair->b, V(0, 1, 0), simd_make_float2(1, v));
    if (has)
      [mesh quad:0 a:prevA b:prevB c:ib d:ia];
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
  SCNNode *node = [SCNNode
      nodeWithGeometry:[mesh geometryMaterials:@[ m ] skipping:[NSSet set]]];
  node.castsShadow = NO;
  node.renderingOrder = 10;
  return node;
}
@implementation CityScenery
+ (SCNNode *)buildPath:(TrackPath *)path {
  TrackTheme theme = path.definition.theme;
  uint64_t seed = path.definition.seed;
  SplitMix64 rng = SplitMix64Make(seed + 909);
  MeshBuilder *mesh = [[MeshBuilder alloc] initWithMaterialCount:9
                                                          colors:YES
                                                        secondUV:NO];
  float floorY = FLT_MAX;
  for (NSInteger i = 0; i < path.stepCount; i++)
    floorY = fminf(floorY, path.samples[i].position.y);
  floorY -= 190;
  NSMutableArray<NSData *> *placed = [NSMutableArray array];
  [self buildTowers:path floorY:floorY rng:&rng placed:placed mesh:mesh];
  [self buildPylons:path floorY:floorY mesh:mesh];
  NSArray<SCNNode *> *signs = [self buildGates:path rng:&rng mesh:mesh];
  [self buildTurnArrows:path mesh:mesh];
  simd_float2 mid = (path.boundsMin + path.boundsMax) / 2;
  float reach = 4000;
  [mesh flatQuad:SlotFloor
               a:V(mid.x - reach, floorY, mid.y + reach)
               b:V(mid.x + reach, floorY, mid.y + reach)
               c:V(mid.x + reach, floorY, mid.y - reach)
               d:V(mid.x - reach, floorY, mid.y - reach)
        uvOrigin:simd_make_float2(0, 0)
           color:V(1, 1, 1)];
  NSMutableArray *materials = [NSMutableArray array];
  for (NSInteger i = 0; i < 3; i++) {
    TextureSet *t = [ProceduralTextures facadeVariant:i
                                                theme:theme
                                                 seed:seed + 70 + (uint64_t)i];
    [materials
        addObject:[t materialName:[NSString
                                      stringWithFormat:@"facade-%ld", (long)i]
                             tile:simd_make_float2(48, 48)
                             glow:1.8]];
  }
  SCNMaterial *hull = [TrackMeshBuilder hullMaterialTheme:theme seed:seed];
  for (SCNMaterialProperty *p in @[
         hull.diffuse, hull.metalness, hull.roughness, hull.emission,
         hull.normal
       ])
    p.contentsTransform = SCNMatrix4MakeScale(1 / 8.f, 1 / 8.f, 1);
  [materials addObject:hull];
  [materials addObject:[TrackMeshBuilder neon:theme.neonA intensity:3.2]];
  [materials addObject:[TrackMeshBuilder neon:theme.neonB intensity:3.2]];
  [materials addObject:[[ProceduralTextures cityFloorTheme:theme seed:seed + 80]
                           materialName:@"city-floor"
                                   tile:simd_make_float2(800, 800)
                                   glow:1.5]];
  [materials addObject:[TrackMeshBuilder neon:theme.window intensity:2]];
  SCNMaterial *arrow = [TrackMeshBuilder neon:V(1, .62f, .08f) intensity:3];
  arrow.doubleSided = YES;
  [materials addObject:arrow];
  SCNNode *node = [SCNNode
      nodeWithGeometry:[mesh geometryMaterials:materials skipping:[NSSet set]]];
  node.name = @"city";
  node.castsShadow = NO;
  for (SCNNode *s in signs)
    [node addChildNode:s];
  return node;
}
+ (BOOL)freeCenter:(simd_float2)c
            radius:(float)radius
              path:(TrackPath *)path
            placed:(NSArray<NSData *> *)placed {
  for (NSInteger i = 0; i < path.stepCount; i += 3) {
    PathSample s = path.samples[i];
    float clearance = radius + s.halfWidth + 14;
    if (simd_distance_squared(c, simd_make_float2(s.position.x, s.position.z)) <
        clearance * clearance)
      return NO;
  }
  for (NSData *v in placed) {
    Tower t;
    memcpy(&t, v.bytes, sizeof(t));
    if (hypotf(t.x - c.x, t.z - c.y) <= t.radius + radius + 5)
      return NO;
  }
  return YES;
}
+ (void)buildTowers:(TrackPath *)path
             floorY:(float)floorY
                rng:(SplitMix64 *)rng
             placed:(NSMutableArray<NSData *> *)placed
               mesh:(MeshBuilder *)mesh {
  float step = path.totalLength / (float)path.stepCount;
  float spacing[][4] = {{34, 58, 26, 90}, {70, 120, 130, 360}},
        sizes[][2] = {{18, 34}, {30, 60}}, rises[][2] = {{-35, 120}, {40, 260}};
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
        float offset = s.halfWidth +
                       FRange(rng, spacing[ring][2], spacing[ring][3]) +
                       depth / 2;
        simd_float3 base = s.position + right * (side * offset);
        float top = s.position.y + FRange(rng, rises[ring][0], rises[ring][1]);
        NSInteger style = IntRange(rng, 0, 3);
        float shade = FRange(rng, .7f, 1.1f), details[4];
        for (int k = 0; k < 4; k++)
          details[k] = FRange(rng, 0, 1);
        simd_float2 center = simd_make_float2(base.x, base.z);
        if (![self freeCenter:center radius:radius path:path placed:placed])
          continue;
        Tower tower = {base.x, base.z, radius};
        [placed addObject:[NSData dataWithBytes:&tower length:sizeof(tower)]];
        [self addTowerAt:V(base.x, floorY, base.z)
                   basis:Upright(right)
                    size:V(width, top - floorY, depth)
                   style:style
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
             shade:(float)shade
           details:(float *)d
              mesh:(MeshBuilder *)mesh {
  simd_float3 color = V(shade, shade, shade);
  NSInteger neon = d[0] < .5f ? SlotNeonA : SlotNeonB;
  float body = s.y * (.68f + d[1] * .2f);
  Box(mesh, style, o, b, V(s.x, body, s.z), color, YES, @(SlotHull));
  if (d[2] > .72f)
    Box(mesh, neon, o + V(0, body - 4, 0), b, V(s.x + .8f, 1, s.z + .8f),
        V(1, 1, 1), YES, nil);
  float roof = body;
  if (d[2] < .75f) {
    float h = s.y - body, inset = .55f + d[3] * .25f;
    Box(mesh, style, o + V(0, roof, 0), b, V(s.x * inset, h * .7f, s.z * inset),
        color * .9f, YES, @(SlotHull));
    roof += h * .7f;
  }
  if (d[3] < .55f) {
    Box(mesh, SlotHull, o + V(0, roof, 0), b, V(1.6f, 26 + d[1] * 30, 1.6f),
        V(.6f, .6f, .6f), YES, nil);
    Box(mesh, SlotNeonB, o + V(0, roof + 26 + d[1] * 30, 0), b,
        V(1.4f, 1.4f, 1.4f), V(1, 1, 1), YES, nil);
  }
  if (d[0] > .88f) {
    simd_float3 corner =
        simd_mul(b, V(s.x / 2 * (d[1] < .5f ? 1 : -1), 0, s.z / 2));
    Box(mesh, neon, o + corner + V(0, body * .35f, 0), b,
        V(1.2f, body * .6f, 1.2f), V(1, 1, 1), YES, nil);
  }
}
+ (void)buildPylons:(TrackPath *)path
             floorY:(float)floorY
               mesh:(MeshBuilder *)mesh {
  NSInteger per = TrackPathSectionSamples;
  for (NSInteger section = 4; section < path.sectionCount; section += 8) {
    PathSample s = path.samples[section * per];
    simd_float3 forward = simd_normalize(V(s.forward.x, 0, s.forward.z)),
                right = simd_cross(forward, V(0, 1, 0));
    simd_float3x3 upright = Upright(right),
                  frame = Basis(s.right, s.up, simd_cross(s.right, s.up));
    simd_float3 underside = s.position - s.up * TrackMeshBuilderKeelDepth;
    Box(mesh, SlotHull, underside - s.up * 2.2f, frame,
        V(s.halfWidth * 1.3f, 2.2f, 6), V(.9f, .9f, .9f), YES, nil);
    float top = underside.y - 1.6f;
    Box(mesh, SlotHull, V(s.position.x, floorY, s.position.z), upright,
        V(3.6f, top - floorY, 3.6f), V(.8f, .8f, .8f), NO, nil);
  }
}
+ (void)buildTurnArrows:(TrackPath *)path mesh:(MeshBuilder *)mesh {
  NSInteger per = TrackPathSectionSamples;
  NSData *data = TrackSectionsPlan(path);
  const TrackSection *sections = data.bytes;
  simd_float2 outline[7] = {{-4.5f, -.75f}, {.9f, -.75f}, {.9f, -2},
                            {4.5f, 0},      {.9f, 2},     {.9f, .75f},
                            {-4.5f, .75f}};
  for (NSInteger section = 0; section < path.sectionCount; section += 2) {
    if (sections[section].hasEnclosure)
      continue;
    PathSample s = path.samples[section * per + per / 2];
    float mean = 0;
    for (NSInteger j = 0; j < per; j++)
      mean += path.samples[section * per + j].curvature;
    mean /= per;
    if (fabsf(mean) < TrackSectionsBendCurvature)
      continue;
    float side = mean > 0 ? -1 : 1;
    simd_float3 forward = simd_normalize(V(s.forward.x, 0, s.forward.z)),
                out = simd_cross(forward, V(0, 1, 0)) * side, up = V(0, 1, 0),
                base = s.position +
                       out * (s.halfWidth + TrackMeshBuilderShoulder + 1.6f),
                centre = base + up * 4.6f;
    uint32_t faces[2][7];
    for (int depth = 0; depth < 2; depth++)
      for (int k = 0; k < 7; k++) {
        float d = depth == 0 ? -.35f : .35f;
        faces[depth][k] = Vert(
            mesh, centre + forward * outline[k].x + up * outline[k].y + out * d,
            -out * (d < 0 ? 1 : -1), simd_make_float2(0, 0));
      }
    for (int f = 0; f < 2; f++) {
      [mesh quad:SlotArrow
               a:faces[f][0]
               b:faces[f][1]
               c:faces[f][5]
               d:faces[f][6]];
      [mesh triangle:SlotArrow a:faces[f][2] b:faces[f][3] c:faces[f][4]];
    }
    for (int k = 0; k < 7; k++) {
      int j = (k + 1) % 7;
      [mesh quad:SlotArrow
               a:faces[0][k]
               b:faces[0][j]
               c:faces[1][j]
               d:faces[1][k]];
    }
    simd_float3x3 basis = Basis(forward, up, simd_cross(forward, up));
    Box(mesh, SlotHull, base - up * 1.5f, basis, V(.7f, 4.1f, .5f),
        V(.8f, .8f, .8f), NO, nil);
  }
}
+ (NSArray<SCNNode *> *)buildGates:(TrackPath *)path
                               rng:(SplitMix64 *)rng
                              mesh:(MeshBuilder *)mesh {
  TrackTheme theme = path.definition.theme;
  NSMutableArray *signs = [NSMutableArray array];
  NSData *sd = TrackSectionsPlan(path);
  const TrackSection *sections = sd.bytes;
  NSInteger per = TrackPathSectionSamples, section = 0, index = 0;
  while (section < path.sectionCount - 3) {
    if (sections[section].hasEnclosure) {
      section++;
      continue;
    }
    PathSample s = path.samples[section * per + per / 2];
    simd_float3x3 frame = Basis(s.right, s.up, simd_cross(s.right, s.up));
    BOOL start = section == 0;
    NSInteger neon = (start || index % 2 == 1) ? SlotNeonB : SlotNeonA;
    float reach = s.halfWidth + TrackMeshBuilderShoulder + 1.2f,
          height = start ? 9.5f : 8, beam = start ? 2.4f : 1.4f;
    simd_float3 white = V(1.1f, 1.1f, 1.1f);
    for (int side = -1; side <= 1; side += 2)
      Box(mesh, SlotHull, s.position + s.right * (side * reach) - s.up * 1.2f,
          frame, V(1.4f, height + 1.2f, 2.4f), white, NO, nil);
    Box(mesh, SlotHull, s.position + s.up * height, frame,
        V(reach * 2 + 1.4f, beam, 2.8f), white, YES, nil);
    float xs[] = {-.6f, -.2f, .2f, .6f};
    for (int i = 0; i < 4; i++)
      Box(mesh, SlotLamp,
          s.position + s.right * (xs[i] * s.halfWidth) + s.up * (height - .25f),
          frame, V(1.6f, .25f, .8f), V(1, 1, 1), YES, nil);
    NSString *words[] = {@"MAX 600 KPH", @"CAUTION", @"GO"};
    BOOL numbered = start || index % 3 != 0;
    NSString *text = start ? @"START"
                     : numbered
                         ? [NSString stringWithFormat:@"%02ld", (long)index]
                         : words[(index / 3) % 3];
    simd_float3 amber = V(1, .68f, .12f),
                color = numbered
                            ? (neon == SlotNeonB ? theme.neonB : theme.neonA)
                            : amber;
    ProceduralTexturesLettering *letter = [ProceduralTextures sign:text
                                                             color:color
                                                            height:128];
    simd_float3 forward = simd_cross(s.up, s.right);
    float sh = beam * .8f,
          half = fminf(sh * letter.aspect, s.halfWidth * 1.6f) / 2;
    simd_float3 face =
        s.position + s.up * (height + beam / 2) - forward * 1.45f;
    [signs addObject:SignNode(letter.image, @[
             SignPair(face - s.right * half - s.up * sh / 2,
                      face + s.right * half - s.up * sh / 2),
             SignPair(face - s.right * half + s.up * sh / 2,
                      face + s.right * half + s.up * sh / 2)
           ])];
    if (!start && numbered) {
      NSInteger centre = section * per + per / 2;
      float length = 10, halfDeck = fminf(length * letter.aspect, 9) / 2;
      NSMutableArray *rows = [NSMutableArray array];
      for (int k = -9; k <= -4; k++) {
        PathSample d = [path sampleAt:centre + k];
        simd_float3 p = d.position + d.up * .05f;
        [rows
            addObject:SignPair(p - d.right * halfDeck, p + d.right * halfDeck)];
      }
      [signs addObject:SignNode(letter.image, rows)];
    }
    section += IntRange(rng, 9, 16);
    index++;
  }
  return signs;
}
@end
