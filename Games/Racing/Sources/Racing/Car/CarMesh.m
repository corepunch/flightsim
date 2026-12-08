#import "../Racing.h"
#import <math.h>

const float CarMeshAxleHeight = 0.42f;
const simd_float3 CarMeshTailColor = {1, 0.13f, 0.37f};
NSArray<NSNumber *> *CarMeshSlotAllCases(void) {
    return @[ @(CarMeshSlotPaint), @(CarMeshSlotAccent), @(CarMeshSlotMetal), @(CarMeshSlotGlass),
              @(CarMeshSlotGlow), @(CarMeshSlotStainless) ];
}
typedef struct {
    float x, y, z, padding;
} CarMeshBoxedPoint;
NSValue *CarMeshBoxPoint(simd_float3 v) {
    CarMeshBoxedPoint p = {v.x, v.y, v.z, 0};
    return [NSValue valueWithBytes:&p objCType:@encode(CarMeshBoxedPoint)];
}
simd_float3 CarMeshUnboxPoint(NSValue *v) {
    CarMeshBoxedPoint p;
    [v getValue:&p size:sizeof(p)];
    return (simd_float3){p.x, p.y, p.z};
}
#define Box3 CarMeshBoxPoint
#define Unbox3 CarMeshUnboxPoint
static simd_float3 RingCentre(NSArray<NSValue *> *ring) {
    simd_float3 c = {0, 0, 0};
    for (NSValue *v in ring) c += Unbox3(v);
    return c / (float)ring.count;
}
CarMeshFace CarMeshFaceMake(NSArray<NSValue *> *a, NSArray<NSValue *> *b, NSInteger i, NSInteger j) {
    simd_float3 ai = Unbox3(a[i]), aj = Unbox3(a[j]), bi = Unbox3(b[i]), bj = Unbox3(b[j]);
    simd_float3 centre = (ai + aj + bi + bj) / 4, inside = (RingCentre(a) + RingCentre(b)) / 2;
    simd_float3 normal = simd_normalize(simd_cross(bj - ai, bi - aj));
    if (simd_dot(normal, centre - inside) < 0) normal = -normal;
    return (CarMeshFace){centre, normal, simd_distance((ai + aj) / 2, (bi + bj) / 2),
                         (simd_distance(ai, aj) + simd_distance(bi, bj)) / 2};
}
CarMeshFace CarMeshFaceRoof(NSArray<NSValue *> *a, NSArray<NSValue *> *b) {
    return CarMeshFaceMake(a, b, 0, 1);
}
@implementation CarMeshMarkings
- (instancetype)initWithMaker:(NSString *)maker number:(NSInteger)number {
    if ((self = [super init])) {
        _maker = [maker copy];
        _number = number;
    }
    return self;
}
@end
@implementation CarModel
- (instancetype)initWithNode:(SCNNode *)node
                      wheels:(NSArray<SCNNode *> *)wheels
                       radii:(NSArray<NSNumber *> *)radii
             headlightMounts:(NSArray<NSValue *> *)mounts {
    if ((self = [super init])) {
        _node = node;
        _wheels = [wheels copy];
        _radii = [radii copy];
        _headlightMounts = [mounts copy];
    }
    return self;
}
@end
@interface CarMeshDecal : NSObject
@property(nonatomic, strong) UIImage *image;
@property(nonatomic, copy) NSArray<NSValue *> *corners;
@property(nonatomic) simd_float3 normal;
@end
@implementation CarMeshDecal
@end
@implementation CarMeshShell {
    NSMutableArray<CarMeshDecal *> *_decals;
}
- (instancetype)init {
    if ((self = [super init])) {
        _mesh = [[MeshBuilder alloc] initWithMaterialCount:CarMeshSlotCount colors:NO secondUV:NO];
        _decals = [NSMutableArray array];
    }
    return self;
}
- (SCNGeometry *)geometryMaterials:(NSArray<SCNMaterial *> *)materials {
    MeshBuilder *smooth = [_mesh copy];
    [smooth smoothNormalsCreaseCosine:0.8f];
    return [smooth geometryMaterials:materials skipping:[NSSet set]];
}
- (SCNNode *)nodeMaterials:(NSArray<SCNMaterial *> *)materials {
    SCNNode *node = [SCNNode nodeWithGeometry:[self geometryMaterials:materials]];
    for (CarMeshDecal *decal in _decals) {
        MeshBuilder *mesh = [[MeshBuilder alloc] initWithMaterialCount:1 colors:NO secondUV:NO];
        uint32_t ids[4];
        simd_float2 uv[] = {{0, 0}, {1, 0}, {1, 1}, {0, 1}};
        for (int i = 0; i < 4; i++)
            ids[i] = [mesh vertex:Unbox3(decal.corners[i])
                           normal:decal.normal
                               uv:uv[i]
                            color:(simd_float3){1, 1, 1}
                              uv2:(simd_float2){0, 0}];
        [mesh triangle:0 a:ids[0] b:ids[3] c:ids[2]];
        [mesh triangle:0 a:ids[0] b:ids[2] c:ids[1]];
        SCNMaterial *m = [SCNMaterial material];
        m.lightingModelName = SCNLightingModelPhysicallyBased;
        m.diffuse.contents = decal.image;
        m.diffuse.mipFilter = SCNFilterModeLinear;
        m.diffuse.maxAnisotropy = 8;
        m.metalness.contents = @0.5;
        m.roughness.contents = @0.34;
        m.clearCoat.contents = @1;
        m.clearCoatRoughness.contents = @0.18;
        m.writesToDepthBuffer = NO;
        SCNNode *child = [SCNNode nodeWithGeometry:[mesh geometryMaterials:@[ m ] skipping:[NSSet set]]];
        child.castsShadow = NO;
        [node addChildNode:child];
    }
    return node;
}
- (void)decal:(NSString *)text
        color:(simd_float3)color
        plate:(const simd_float3 *)plate
       centre:(simd_float3)centre
       normal:(simd_float3)normal
           up:(simd_float3)up
       height:(float)height
     maxWidth:(float)maxWidth {
    ProceduralTexturesLettering *lettering = [ProceduralTextures lettering:text color:color plate:plate];
    float h = fminf(height, maxWidth / lettering.aspect), w = h * lettering.aspect;
    simd_float3 n = simd_normalize(normal), right = simd_normalize(simd_cross(up, n)) * (w / 2),
                top = simd_cross(n, simd_normalize(right)) * (h / 2), c = centre + n * 0.006f;
    CarMeshDecal *d = [CarMeshDecal new];
    d.image = lettering.image;
    d.normal = n;
    d.corners =
        @[ Box3(c - right + top), Box3(c + right + top), Box3(c + right - top), Box3(c - right - top) ];
    [_decals addObject:d];
}
- (simd_float2)uv:(simd_float3)p normal:(simd_float3)n centre:(simd_float3)c {
    if (_plain) return ProceduralTexturesCarBlank;
    if (_mapping) return _mapping(p, n, c);
    simd_float3 q = p + _origin, m = simd_abs(n);
    if (m.x > 0.5f && m.x >= m.z) return (simd_float2){ProceduralTexturesCarFlank + q.y, q.z};
    return m.z > m.y ? (simd_float2){q.x, q.y} : (simd_float2){q.x, q.z};
}
- (void)tri:(CarMeshSlot)slot a:(simd_float3)a b:(simd_float3)b c:(simd_float3)c from:(simd_float3)o {
    simd_float3 n = simd_cross(b - a, c - a);
    float length = simd_length(n);
    if (length <= 1e-6f) return;
    n /= length;
    simd_float3 centre = (a + b + c) / 3;
    BOOL outward = simd_dot(n, centre - o) >= 0;
    if (!outward) n = -n;
    uint32_t i0 = [_mesh vertex:a
                         normal:n
                             uv:[self uv:a normal:n centre:centre]
                          color:(simd_float3){1, 1, 1}
                            uv2:(simd_float2){0, 0}],
             i1 = [_mesh vertex:b
                         normal:n
                             uv:[self uv:b normal:n centre:centre]
                          color:(simd_float3){1, 1, 1}
                            uv2:(simd_float2){0, 0}],
             i2 = [_mesh vertex:c
                         normal:n
                             uv:[self uv:c normal:n centre:centre]
                          color:(simd_float3){1, 1, 1}
                            uv2:(simd_float2){0, 0}];
    [_mesh triangle:slot a:i0 b:outward ? i1 : i2 c:outward ? i2 : i1];
}
- (void)quad:(CarMeshSlot)slot
           a:(simd_float3)a
           b:(simd_float3)b
           c:(simd_float3)c
           d:(simd_float3)d
        from:(simd_float3)o {
    [self tri:slot a:a b:b c:c from:o];
    [self tri:slot a:a b:c c:d from:o];
}
- (void)loft:(CarMeshSlot)slot rings:(NSArray<NSArray<NSValue *> *> *)rings endCap:(NSNumber *)endCap {
    if (rings.count < 2) return;
    for (NSUInteger i = 0; i + 1 < rings.count; i++) {
        NSArray *a = rings[i], *b = rings[i + 1];
        simd_float3 o = (RingCentre(a) + RingCentre(b)) / 2;
        for (NSUInteger k = 0; k < a.count; k++) {
            NSUInteger j = (k + 1) % a.count;
            [self quad:slot a:Unbox3(a[k]) b:Unbox3(a[j]) c:Unbox3(b[j]) d:Unbox3(b[k]) from:o];
        }
    }
    for (int side = 0; side < 2; side++) {
        NSUInteger index = side ? rings.count - 1 : 0, adjacent = side ? index - 1 : 1;
        NSArray *ring = rings[index];
        simd_float3 c = RingCentre(ring), inside = (c + RingCentre(rings[adjacent])) / 2;
        CarMeshSlot cap = side && endCap ? (CarMeshSlot)endCap.integerValue : slot;
        for (NSUInteger k = 0; k < ring.count; k++)
            [self tri:cap a:c b:Unbox3(ring[k]) c:Unbox3(ring[(k + 1) % ring.count]) from:inside];
    }
}
- (void)slab:(CarMeshSlot)slot
        rootA:(simd_float3)a
        rootB:(simd_float3)b
         tipA:(simd_float3)c
         tipB:(simd_float3)d
    thickness:(simd_float3)t {
    [self loft:slot
         rings:@[
             @[ Box3(a - t), Box3(b - t), Box3(b + t), Box3(a + t) ],
             @[ Box3(c - t * 0.6f), Box3(d - t * 0.6f), Box3(d + t * 0.6f), Box3(c + t * 0.6f) ]
         ]
        endCap:nil];
}
- (void)box:(CarMeshSlot)slot centre:(simd_float3)c size:(simd_float3)size {
    simd_float3 h = size / 2;
    NSMutableArray *rings = [NSMutableArray array];
    for (int i = 0; i < 2; i++) {
        float z = c.z + (i ? h.z : -h.z);
        [rings addObject:@[
            Box3((simd_float3){c.x - h.x, c.y - h.y, z}), Box3((simd_float3){c.x + h.x, c.y - h.y, z}),
            Box3((simd_float3){c.x + h.x, c.y + h.y, z}), Box3((simd_float3){c.x - h.x, c.y + h.y, z})
        ]];
    }
    [self loft:slot rings:rings endCap:nil];
}
@end
@implementation CarMesh
+ (CarModel *)build:(CarDesign *)design {
    CarLivery l = design.livery;
    return [GarageMesh build:design.build
                        glow:design.glow
                    markings:[[CarMeshMarkings alloc] initWithMaker:design.maker number:design.number]
                      livery:design.hasLivery ? &l : NULL];
}
+ (NSArray<NSValue *> *)sectionX:(float)x
                               z:(float)z
                       halfWidth:(float)w
                             top:(float)top
                          bottom:(float)bottom
                           chine:(float)chine
                            roof:(float)roof {
    float belt = bottom + (top - bottom) * chine, deck = w * fminf(roof, 0.88f), floor = w * 0.70f;
    NSMutableArray<NSValue *> *side = [NSMutableArray arrayWithObject:Box3((simd_float3){deck, top, z})];
    for (int i = 1; i < 5; i++) {
        float a = i * (float)M_PI / 10;
        [side addObject:Box3((simd_float3){deck + (w - deck) * sinf(a), belt + (top - belt) * cosf(a), z})];
    }
    [side addObject:Box3((simd_float3){w, belt, z})];
    for (int i = 1; i < 3; i++) {
        float a = i * (float)M_PI / 6;
        [side addObject:Box3((simd_float3){floor + (w - floor) * cosf(a), belt - (belt - bottom) * sinf(a),
                                           z})];
    }
    [side addObject:Box3((simd_float3){floor, bottom, z})];
    NSMutableArray *result = [NSMutableArray arrayWithObject:Box3((simd_float3){x - deck, top, z})];
    for (NSValue *v in side) {
        simd_float3 p = Unbox3(v);
        p.x += x;
        [result addObject:Box3(p)];
    }
    for (NSInteger i = (NSInteger)side.count - 1; i > 0; i--) {
        simd_float3 p = Unbox3(side[i]);
        p.x = x - p.x;
        [result addObject:Box3(p)];
    }
    return result;
}
+ (SCNNode *)makeFlames:(NSArray<NSValue *> *)exhausts glow:(simd_float3)glow {
    SCNNode *flames = [SCNNode node];
    flames.name = @"flames";
    SCNMaterial *plume = [SCNMaterial material];
    plume.lightingModelName = SCNLightingModelConstant;
    plume.diffuse.contents = UIColor.blackColor;
    plume.emission.contents = [self color:glow];
    plume.emission.intensity = 2.4;
    plume.blendMode = SCNBlendModeAdd;
    plume.writesToDepthBuffer = NO;
    plume.doubleSided = YES;
    for (NSValue *v in exhausts) {
        CarMeshExhaust e;
        [v getValue:&e size:sizeof(e)];
        SCNCone *cone = [SCNCone coneWithTopRadius:0 bottomRadius:e.radius * 0.72f height:1];
        cone.radialSegmentCount = 8;
        cone.firstMaterial = plume;
        SCNNode *flame = [SCNNode nodeWithGeometry:cone];
        flame.pivot = SCNMatrix4MakeTranslation(0, -0.5, 0);
        flame.eulerAngles = SCNVector3Make(M_PI_2, 0, 0);
        flame.simdPosition = e.position;
        flame.castsShadow = NO;
        [flames addChildNode:flame];
    }
    return flames;
}
+ (SCNNode *)makeTailLights:(NSArray<NSValue *> *)lamps {
    CarMeshShell *shell = [CarMeshShell new];
    for (NSValue *v in lamps) {
        CarMeshLamp l;
        [v getValue:&l size:sizeof(l)];
        [shell box:CarMeshSlotGlow centre:l.centre size:l.size];
    }
    SCNMaterial *lens = [SCNMaterial material];
    lens.lightingModelName = SCNLightingModelConstant;
    lens.diffuse.contents = UIColor.blackColor;
    lens.emission.contents = [self color:CarMeshTailColor];
    lens.emission.intensity = 1.8;
    SCNNode *node = [SCNNode nodeWithGeometry:[shell.mesh geometryMaterials:@[ lens, lens, lens, lens, lens ]
                                                                   skipping:[NSSet set]]];
    node.name = @"tail";
    node.castsShadow = NO;
    return node;
}
+ (void)setBrake:(float)amount on:(SCNNode *)car {
    SCNMaterial *lens = [car childNodeWithName:@"tail" recursively:NO].geometry.firstMaterial;
    if (lens) lens.emission.intensity = mix(1.8f, 6, smoothstep(0.02f, 0.2f, amount));
}
+ (void)setThrust:(float)amount on:(SCNNode *)car {
    SCNNode *flames = [car childNodeWithName:@"flames" recursively:NO];
    float length = 0.12f + 1.15f * amount, girth = 0.75f + 0.3f * fminf(amount, 1.6f);
    for (SCNNode *flame in flames.childNodes) flame.simdScale = (simd_float3){girth, length, girth};
}
+ (SCNMaterial *)rubberTreadAround:(NSNumber *)radius {
    SCNMaterial *m = [SCNMaterial material];
    m.lightingModelName = SCNLightingModelPhysicallyBased;
    m.diffuse.contents = [UIColor colorWithWhite:0.075 alpha:1];
    m.roughness.contents = @0.82;
    m.metalness.contents = @0;
    if (radius) {
        float blocks = roundf(2 * (float)M_PI * radius.floatValue / 0.13f);
        [ProceduralTextures.tyreTread overlayOn:m tile:(simd_float2){1 / blocks, 1}];
    }
    return m;
}
+ (SCNMaterial *)steel {
    SCNMaterial *m = [SCNMaterial material];
    m.lightingModelName = SCNLightingModelPhysicallyBased;
    m.diffuse.contents = [UIColor colorWithWhite:0.62 alpha:1];
    m.metalness.contents = @0.85;
    m.roughness.contents = @0.38;
    return m;
}
+ (SCNMaterial *)glassTint:(simd_float3)light {
    SCNMaterial *m = [SCNMaterial material];
    m.lightingModelName = SCNLightingModelPhysicallyBased;
    m.diffuse.contents =
        [self color:simd_mix((simd_float3){0.08, 0.12, 0.2}, light, (simd_float3){0.5, 0.5, 0.5})];
    m.multiply.contents = ProceduralTextures.canopy;
    m.multiply.mipFilter = SCNFilterModeLinear;
    m.metalness.contents = @0.25;
    m.roughness.contents = @0.14;
    m.clearCoat.contents = @1;
    m.clearCoatRoughness.contents = @0.08;
    return m;
}
+ (simd_float3)legible:(simd_float3)ink on:(simd_float3)surface {
    simd_float3 weights = {0.299, 0.587, 0.114};
    float a = simd_dot(ink, weights), b = simd_dot(surface, weights);
    if (fabsf(a - b) >= 0.25f) return ink;
    return b > 0.5f ? surface * 0.16f + (simd_float3){0.02, 0.03, 0.05} : (simd_float3){0.93, 0.95, 0.98};
}
+ (UIColor *)color:(simd_float3)c {
    return [UIColor colorWithRed:c.x green:c.y blue:c.z alpha:1];
}
+ (NSArray<SCNMaterial *> *)materialsPaint:(simd_float3)paint
                                    accent:(simd_float3)accent
                                     light:(simd_float3)light
                                  detailed:(BOOL)detailed
                                    livery:(const CarLivery *)livery {
    SCNMaterial * (^pbr)(simd_float3, CGFloat, CGFloat, BOOL, TextureSet *) =
        ^SCNMaterial *(simd_float3 c, CGFloat metal, CGFloat rough, BOOL coat, TextureSet *detail) {
            SCNMaterial *m = [SCNMaterial material];
            m.lightingModelName = SCNLightingModelPhysicallyBased;
            m.diffuse.contents = [self color:c];
            m.metalness.contents = @(metal);
            m.roughness.contents = @(rough);
            if (coat) {
                m.clearCoat.contents = @0.92;
                m.clearCoatRoughness.contents = @0.11;
            }
            if (detailed) [detail overlayOn:m tile:ProceduralTexturesCarTile];
            return m;
        };
    SCNMaterial *body = pbr(paint, 0.42, 0.23, YES, ProceduralTextures.carPanels);
    if (detailed && livery)
        body.diffuse.contents = [ProceduralTextures carLiveryPaint:paint
                                                          graphics:livery->color
                                                             style:livery->style];
    SCNMaterial *glow = [SCNMaterial material];
    glow.lightingModelName = SCNLightingModelConstant;
    glow.diffuse.contents = UIColor.blackColor;
    glow.emission.contents = [self color:light];
    glow.emission.intensity = 3;
    SCNMaterial *stainless = pbr((simd_float3){0.77f, 0.79f, 0.81f}, 1, 0.25, NO,
                                 ProceduralTextures.brushedSteel);
    return @[
        body, pbr(accent, 0.45, 0.26, YES, ProceduralTextures.carPanels),
        pbr((simd_float3){0.09, 0.1, 0.12}, 0.9, 0.45, NO, ProceduralTextures.carMetal),
        [self glassTint:light], glow, stainless
    ];
}
@end
