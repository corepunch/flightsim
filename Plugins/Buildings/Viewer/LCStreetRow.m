#import "LCStreetRow.h"
#import "LCBuilding.h"
#import "LCTextureCatalog.h"
#import "LCPalette.h"
#import "LCRandom.h"
#import "LCMeshBuilder.h"
#import "LCMath.h"

static const LCArchetype kTemplates[][5] = {
    { LCArchetypeTenement, LCArchetypeTenement, LCArchetypeTower, LCArchetypeTenement, LCArchetypeWarehouse },
    { LCArchetypeWarehouse, LCArchetypeTenement, LCArchetypeCivic, LCArchetypeTenement, LCArchetypeTenement },
    { LCArchetypeTenement, LCArchetypePub, LCArchetypeTenement, LCArchetypeOffice, LCArchetypeTenement },
    { LCArchetypeOffice, LCArchetypeTenement, LCArchetypeTenement, LCArchetypeTenement, LCArchetypeWarehouse },
    { LCArchetypeTenement, LCArchetypeTenement, LCArchetypeTenement, LCArchetypeCivic, LCArchetypePub },
    { LCArchetypeTower, LCArchetypeTenement, LCArchetypePub, LCArchetypeTenement, LCArchetypeWarehouse },
    { LCArchetypeTenement, LCArchetypeOffice, LCArchetypeChurch, LCArchetypeTenement, LCArchetypeTenement },
    { LCArchetypeWarehouse, LCArchetypePub, LCArchetypeTenement, LCArchetypeTower, LCArchetypeTenement },
    { LCArchetypeCivic, LCArchetypeTenement, LCArchetypeTenement, LCArchetypeOffice, LCArchetypeWarehouse },
    { LCArchetypeTenement, LCArchetypeTenement, LCArchetypePub, LCArchetypeCivic, LCArchetypeTenement },
};

@interface LCStreetRow ()
@property (nonatomic, readwrite, strong) SCNNode *root;
@property (nonatomic, readwrite) uint32_t seed;
@property (nonatomic, readwrite, copy) NSString *summary;
@property (nonatomic, readwrite) SCNVector3 lookTarget;
@end

@implementation LCStreetRow {
    float _focusX;
    float _span;
    float _crown;
}

+ (instancetype)rowWithSeed:(uint32_t)seed
                    catalog:(LCTextureCatalog *)catalog
                    palette:(LCPalette *)palette {
    return [[self alloc] initWithSeed:seed catalog:catalog palette:palette];
}

- (LCArchetype)resolve:(LCArchetype)archetype catalog:(LCTextureCatalog *)catalog {
    if (archetype == LCArchetypeChurch && ![catalog hasRole:LCTextureRoleChurch]) {
        archetype = LCArchetypeCivic;
    }
    if (archetype == LCArchetypeCivic &&
        ![catalog hasRole:LCTextureRoleCivic] &&
        ![catalog hasRole:LCTextureRoleOffice]) {
        return LCArchetypeTenement;
    }
    if (archetype == LCArchetypeWarehouse && ![catalog hasRole:LCTextureRoleIndustrial]) {
        return LCArchetypeTenement;
    }
    if (archetype == LCArchetypeTower &&
        ![catalog hasRole:LCTextureRoleStrip] &&
        ![catalog hasRole:LCTextureRoleOffice]) {
        return LCArchetypeTenement;
    }
    if (archetype == LCArchetypePub &&
        ![catalog hasRole:LCTextureRolePub] &&
        ![catalog hasRole:LCTextureRoleShop]) {
        return LCArchetypeTenement;
    }
    if (archetype == LCArchetypeOffice &&
        ![catalog hasRole:LCTextureRoleOffice] &&
        ![catalog hasRole:LCTextureRoleStrip]) {
        return LCArchetypeTenement;
    }
    return archetype;
}

- (int)tilesFrom:(float)a to:(float)b size:(float)size {
    int n = (int)lroundf(fabsf(b - a) / size);
    if (n < 1) n = 1;
    if (n > 80) n = 80;
    return n;
}

- (SCNNode *)boxWidth:(CGFloat)w height:(CGFloat)h length:(CGFloat)l
               center:(SCNVector3)center
             material:(SCNMaterial *)material {
    SCNBox *box = [SCNBox boxWithWidth:w height:h length:l chamferRadius:0];
    box.materials = @[material, material, material, material, material, material];
    SCNNode *node = [SCNNode nodeWithGeometry:box];
    node.position = center;
    return node;
}

- (instancetype)initWithSeed:(uint32_t)seed
                     catalog:(LCTextureCatalog *)catalog
                     palette:(LCPalette *)palette {
    self = [super init];
    if (self) {
        if (seed == 0) seed = 1;
        _seed = seed;
        LCRandom *rng = [[LCRandom alloc] initWithSeed:seed];
        int templateCount = (int)(sizeof(kTemplates) / sizeof(kTemplates[0]));
        int which = [rng iBetween:0 and:templateCount - 1];
        float gaps[4];
        int alley = [rng iBetween:0 and:3];
        for (int i = 0; i < 4; i++) {
            gaps[i] = (i == alley) ? [rng fBetween:2.5f and:4.2f] : [rng fBetween:0.5f and:1.15f];
        }

        NSMutableArray<LCBuilding *> *buildings = [NSMutableArray array];
        float widths[5];
        float total = 0;
        NSLog(@"seed %u  template %d", seed, which);
        for (int i = 0; i < 5; i++) {
            LCArchetype kind = [self resolve:kTemplates[which][i] catalog:catalog];
            BOOL exposed = (i == 4) || gaps[i] > 1.6f;
            BOOL escape = exposed && (kind == LCArchetypeTenement || kind == LCArchetypeCivic);
            LCBuilding *building = [LCBuilding buildingOfArchetype:kind
                                                          catalog:catalog
                                                          palette:palette
                                                           random:rng
                                                      fireEscape:escape];
            [buildings addObject:building];
            widths[i] = building.width;
            total += building.width;
            if (i < 4) total += gaps[i];
            NSLog(@"  %@", building.debugLine);
        }

        self.root = [SCNNode node];
        self.root.name = @"row";
        float cursor = -total * 0.5f;
        float minX = cursor;
        float maxCrown = 1;
        NSMutableArray<NSString *> *blurbs = [NSMutableArray array];
        for (int i = 0; i < 5; i++) {
            LCBuilding *building = buildings[i];
            float setback = [rng chance:0.72f] ? [rng fBetween:0 and:0.25f] : [rng fBetween:0.4f and:1.1f];
            building.node.position = lc_v(cursor + building.width * 0.5f, 0, -setback);
            [self.root addChildNode:building.node];
            if (building.crown > maxCrown) maxCrown = building.crown;
            [blurbs addObject:building.blurb];
            cursor += building.width;
            if (i < 4) cursor += gaps[i];
        }
        float maxX = cursor;
        _focusX = (minX + maxX) * 0.5f;
        _span = maxX - minX;
        _crown = maxCrown;
        self.summary = [blurbs componentsJoinedByString:@"    "];
        [self addStreetFrom:minX to:maxX palette:palette rng:rng];
    }
    return self;
}

- (void)addStreetFrom:(float)minX to:(float)maxX palette:(LCPalette *)palette rng:(LCRandom *)rng {
    LCMeshBuilder *mesh = [[LCMeshBuilder alloc] init];
    NSInteger mWalk = [mesh addMaterial:palette.sidewalk];
    NSInteger mEarth = [mesh addMaterial:palette.earth];
    NSInteger mCurb = [mesh addMaterial:palette.curb];
    NSInteger mYellow = [mesh addMaterial:palette.lineYellow];
    NSInteger mWhite = [mesh addMaterial:palette.lineWhite];

    // Big enough that the beauty camera cannot see the edge of the slab.
    float x0 = minX - 160.f;
    float x1 = maxX + 160.f;
    float zFar = -90.f;
    float zNear = 220.f;
    [mesh addFace:LCFaceTop minX:x0 maxX:x1 minY:-0.16f maxY:-0.16f minZ:zFar maxZ:zNear
           tilesU:[self tilesFrom:x0 to:x1 size:4.f]
           tilesV:[self tilesFrom:zFar to:zNear size:4.f]
         material:mEarth invertU:NO mirrorOdd:NO];

    float sx0 = minX - 6.f;
    float sx1 = maxX + 6.f;
    float sz0 = -44.f;
    float sz1 = 4.7f;
    [mesh addFace:LCFaceTop minX:sx0 maxX:sx1 minY:0 maxY:0 minZ:sz0 maxZ:sz1
           tilesU:[self tilesFrom:sx0 to:sx1 size:1.65f]
           tilesV:[self tilesFrom:sz0 to:sz1 size:1.65f]
         material:mWalk invertU:NO mirrorOdd:NO];

    [mesh addBoxMin:lc_v(sx0, -0.16f, 4.55f) max:lc_v(sx1, -0.06f, 5.2f) material:mCurb];

    float lineZ = 6.15f;
    float line0 = minX - 30.f;
    float line1 = maxX + 40.f;
    [mesh addBoxMin:lc_v(line0, -0.154f, lineZ - 0.05f)
                max:lc_v(line1, -0.142f, lineZ + 0.05f)
           material:mWhite];
    for (float x = line0; x < line1 - 2.f; x += 4.5f) {
        [mesh addBoxMin:lc_v(x, -0.154f, 10.4f) max:lc_v(x + 2.15f, -0.142f, 10.56f) material:mYellow];
    }
    float cross = maxX + 2.2f;
    for (int i = 0; i < 6; i++) {
        float x = cross + (float)i * 0.72f;
        [mesh addBoxMin:lc_v(x, -0.154f, 5.6f) max:lc_v(x + 0.38f, -0.142f, 9.6f) material:mWhite];
    }

    SCNNode *ground = [SCNNode nodeWithGeometry:[mesh geometry]];
    ground.name = @"street";
    [self.root addChildNode:ground];

    float spacing = 15.f;
    for (float x = minX + 2.f; x < maxX - 1.f; x += spacing) {
        [self addLampAtX:x z:3.15f palette:palette];
    }
    [self addBinAtX:minX + _span * 0.18f palette:palette];
    [self addBinAtX:minX + _span * 0.62f palette:palette];
    SCNNode *hydrant = [self boxWidth:0.32f height:0.58f length:0.28f
                              center:lc_v(minX + _span * 0.4f, 0.29f, 0.85f)
                            material:palette.hydrant];
    SCNNode *cap = [self boxWidth:0.22f height:0.1f length:0.2f
                           center:lc_v(minX + _span * 0.4f, 0.62f, 0.85f)
                         material:palette.iron];
    [self.root addChildNode:hydrant];
    [self.root addChildNode:cap];
    (void)rng;
}

- (void)addLampAtX:(float)x z:(float)z palette:(LCPalette *)palette {
    SCNNode *group = [SCNNode node];
    group.name = @"lamp";
    SCNNode *pole = [self boxWidth:0.12f height:4.5f length:0.12f
                            center:lc_v(0, 2.25f, 0)
                          material:palette.lampPole];
    SCNNode *arm = [self boxWidth:0.1f height:0.08f length:0.85f
                           center:lc_v(0, 4.42f, 0.36f)
                         material:palette.lampPole];
    SCNNode *head = [self boxWidth:0.28f height:0.12f length:0.42f
                            center:lc_v(0, 4.32f, 0.72f)
                          material:palette.lampHead];
    [group addChildNode:pole];
    [group addChildNode:arm];
    [group addChildNode:head];
    group.position = lc_v(x, 0, z);
    [self.root addChildNode:group];
}

- (void)addBinAtX:(float)x palette:(LCPalette *)palette {
    SCNNode *bin = [self boxWidth:0.72f height:1.05f length:0.62f
                           center:lc_v(x, 0.52f, 1.25f)
                         material:palette.bin];
    bin.name = @"bin";
    [self.root addChildNode:bin];
}

- (void)placeCamera:(SCNNode *)camera aspect:(CGFloat)aspect {
    if (aspect < 0.4f) aspect = 1.6f;
    float vfovDeg = 44.f;
    if (camera.camera && camera.camera.fieldOfView > 20.f) {
        vfovDeg = camera.camera.fieldOfView;
    }
    float vfov = vfovDeg * (float)M_PI / 180.f;
    float tanV = tanf(vfov * 0.5f);
    float tanH = tanf(vfov * 0.5f) * (float)aspect;

    // Park the curb near the bottom of the frame and keep the parapets
    // under the top. Distance only grows when a corner would clip.
    float minX = _focusX - _span * 0.5f - 1.4f;
    float maxX = _focusX + _span * 0.5f + 2.2f;
    const float yaw = 0.52f;
    const float eyeY = 4.6f;
    SCNVector3 curb = lc_v(_focusX, 0.f, 5.4f);
    SCNVector3 corners[4] = {
        lc_v(minX, 0.f, 2.4f),
        lc_v(maxX, 0.f, 2.6f),
        lc_v(minX, _crown + 0.8f, 0.4f),
        lc_v(maxX, _crown + 0.8f, -8.f),
    };

    float dist = 14.f;
    float pitch = 0.16f;
    for (; dist < 180.f; dist += 1.f) {
        SCNVector3 eye = lc_v(_focusX + sinf(yaw) * dist, eyeY, cosf(yaw) * dist);
        float bestPitch = 0.1f;
        float bestErr = 1e9f;
        for (float p = -0.02f; p < 0.62f; p += 0.012f) {
            SCNVector3 forward = lc_v(-sinf(yaw) * cosf(p), sinf(p), -cosf(yaw) * cosf(p));
            SCNVector3 right = lc_norm(lc_cross(forward, lc_v(0, 1, 0)));
            SCNVector3 up = lc_cross(right, forward);
            SCNVector3 rel = lc_sub(curb, eye);
            float depth = lc_dot(rel, forward);
            if (depth < 1.f) continue;
            float ny = lc_dot(rel, up) / (depth * tanV);
            float err = fabsf(ny + 0.80f);
            if (err < bestErr) {
                bestErr = err;
                bestPitch = p;
            }
        }
        pitch = bestPitch;
        SCNVector3 forward = lc_v(-sinf(yaw) * cosf(pitch), sinf(pitch), -cosf(yaw) * cosf(pitch));
        SCNVector3 right = lc_norm(lc_cross(forward, lc_v(0, 1, 0)));
        SCNVector3 up = lc_cross(right, forward);
        BOOL fits = bestErr < 0.08f;
        for (int i = 0; fits && i < 4; i++) {
            SCNVector3 rel = lc_sub(corners[i], eye);
            float depth = lc_dot(rel, forward);
            if (depth < 1.2f) {
                fits = NO;
                break;
            }
            float nx = lc_dot(rel, right) / (depth * tanH);
            float ny = lc_dot(rel, up) / (depth * tanV);
            if (fabsf(nx) > 0.93f || ny > 0.90f || ny < -1.05f) fits = NO;
        }
        if (fits) break;
    }

    SCNVector3 eye = lc_v(_focusX + sinf(yaw) * dist, eyeY, cosf(yaw) * dist);
    SCNVector3 forward = lc_v(-sinf(yaw) * cosf(pitch), sinf(pitch), -cosf(yaw) * cosf(pitch));
    float travel = fabs(forward.z) > 0.05 ? (float)((-1.6 - eye.z) / forward.z) : 30.f;
    if (travel < 4.f) travel = 30.f;
    SCNVector3 target = lc_v(eye.x + forward.x * travel, eye.y + forward.y * travel, eye.z + forward.z * travel);
    camera.position = eye;
    [camera lookAt:target];
    self.lookTarget = target;
}

@end
