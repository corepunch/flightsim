#import "BreachPickupArt.h"

static const CGFloat PaintSize = 64;

static CGContextRef PaintContext(void) {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, PaintSize, PaintSize, 8, 0, space,
                                                     (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    return context;
}

static SCNMaterial *Finish(SKColor *diffuse, SKColor *emission) {
    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = SCNLightingModelBlinn;
    material.diffuse.contents = diffuse;
    material.emission.contents = emission;
    return material;
}

static void SetPaint(SCNMaterial *material, CGContextRef context) {
    CGImageRef image = CGBitmapContextCreateImage(context);
    material.diffuse.contents = (__bridge_transfer id)image;
    material.diffuse.mipFilter = SCNFilterModeLinear;
    CGContextRelease(context);
}

static SCNMaterial *CoinFace(void) {
    SCNMaterial *face = Finish([SKColor colorWithRed:.94 green:.64 blue:.23 alpha:1],
                               [SKColor colorWithRed:.49 green:.27 blue:.06 alpha:1]);
    CGContextRef context = PaintContext();
    if (!context) return face;
    CGContextSetRGBFillColor(context, .72, .42, .11, 1);
    CGContextFillRect(context, CGRectMake(0, 0, PaintSize, PaintSize));
    CGContextSetRGBFillColor(context, .95, .68, .25, 1);
    CGContextFillEllipseInRect(context, CGRectMake(5, 5, 54, 54));
    CGContextSetRGBStrokeColor(context, .57, .30, .08, 1);
    CGContextSetLineWidth(context, 2);
    CGContextStrokeEllipseInRect(context, CGRectMake(8, 8, 48, 48));
    CGContextStrokeEllipseInRect(context, CGRectMake(11, 11, 42, 42));
    const CGPoint bolt[] = {{37,50}, {20,28}, {31,28}, {26,14}, {44,36}, {33,36}};
    CGContextSetRGBFillColor(context, .38, .20, .06, 1);
    CGContextAddLines(context, bolt, sizeof bolt / sizeof *bolt);
    CGContextClosePath(context);
    CGContextFillPath(context);
    SetPaint(face, context);
    return face;
}

static SCNMaterial *CarrierPaint(void) {
    SCNMaterial *armor = Finish([SKColor colorWithRed:.91 green:.25 blue:.24 alpha:1],
                                [SKColor colorWithRed:.28 green:.07 blue:.05 alpha:1]);
    CGContextRef context = PaintContext();
    if (!context) return armor;
    CGContextSetRGBFillColor(context, .74, .10, .14, 1);
    CGContextFillRect(context, CGRectMake(0, 0, PaintSize, PaintSize));
    CGContextSetRGBStrokeColor(context, 1, .83, .67, 1);
    CGContextSetLineWidth(context, 8);
    for (int corner = -1; corner <= 1; ++corner) {
        const CGFloat offset = corner * PaintSize;
        CGContextMoveToPoint(context, offset, 0);
        CGContextAddLineToPoint(context, offset + PaintSize, PaintSize);
        CGContextStrokePath(context);
    }
    SetPaint(armor, context);
    return armor;
}

static SCNGeometry *Heart(void) {
    CGPoint outline[] = {
        {0,-.34}, {.27,-.11}, {.39,.06}, {.39,.22}, {.31,.32}, {.17,.35}, {.07,.30}, {0,.22},
        {-.07,.30}, {-.17,.35}, {-.31,.32}, {-.39,.22}, {-.39,.06}, {-.27,-.11},
    };
#if TARGET_OS_OSX
    NSBezierPath *path = [NSBezierPath bezierPath];
    [path appendBezierPathWithPoints:outline count:sizeof outline / sizeof *outline];
#else
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:outline[0]];
    for (size_t i = 1; i < sizeof outline / sizeof *outline; ++i) [path addLineToPoint:outline[i]];
#endif
    [path closePath];
    SCNShape *heart = [SCNShape shapeWithPath:path extrusionDepth:.18];
    heart.chamferRadius = .045;
    heart.firstMaterial = Finish([SKColor colorWithRed:1 green:.19 blue:.28 alpha:1],
                                 [SKColor colorWithRed:.59 green:.06 blue:.15 alpha:1]);
    return heart;
}

@implementation BreachPickupArt {
    SCNGeometry *_meshes[BreachPickupKindCount];
}

- (instancetype)init {
    if ((self = [super init])) {
        SCNCylinder *coin = [SCNCylinder cylinderWithRadius:.38 height:.12];
        coin.radialSegmentCount = 24;
        SCNMaterial *rim = Finish([SKColor colorWithRed:.65 green:.40 blue:.15 alpha:1],
                                  [SKColor colorWithRed:.31 green:.17 blue:.05 alpha:1]);
        SCNMaterial *face = CoinFace();
        coin.materials = @[rim, face, face];
        SCNBox *ammo = [SCNBox boxWithWidth:.34 height:.34 length:.34 chamferRadius:.063];
        ammo.firstMaterial = Finish([SKColor colorWithRed:.98 green:.74 blue:.42 alpha:1],
                                    [SKColor colorWithRed:.52 green:.33 blue:.12 alpha:1]);
        _meshes[BreachCoin] = coin;
        _meshes[BreachRepair] = Heart();
        _meshes[BreachAmmo] = ammo;
        _repairArmor = CarrierPaint();
    }
    return self;
}

- (SCNNode *)nodeForKind:(BreachPickupKind)kind {
    SCNNode *root = [SCNNode node];
    SCNNode *model = [SCNNode nodeWithGeometry:_meshes[kind]];
    if (kind == BreachCoin) model.simdEulerAngles = (simd_float3){M_PI_2, 0, 0};
    [root addChildNode:model];
    return root;
}

- (void)pose:(SCNNode *)node pickup:(const BreachPickup *)pickup time:(float)time {
    const float bob = sinf(time * 4 + pickup->id) * .10f;
    const float lift = pickup->type == BreachRepair ? 1.16f : .52f;
    node.simdPosition = (simd_float3){pickup->x, lift + bob, pickup->z};
    node.simdEulerAngles = (simd_float3){.12f, time * 2.8f + pickup->id, 0};
}
@end
