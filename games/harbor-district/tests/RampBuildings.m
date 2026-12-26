#import "../../../plugins/buildings/scene-kit/LCScene.h"

// A local cottage in the production regional plan layout. No terrain assets
// or district cook are needed. Texture lookup uses the repository root.
enum { CottageWidth = 9, CottageDepth = 7 };
static const float CottageEave = 3.1f;

typedef struct __attribute__((packed)) {
    float start[2], end[2], bottom, top;
    uint8_t kind, light[4];
    float grade[2];
} CottageWall;

typedef struct __attribute__((packed)) {
    float core[2], lintel;
    uint8_t recess, canopy;
    float formerCanopyDepth;
    uint16_t openingCount;
    float doorLeft, doorRight, sill;
    uint8_t doorLayout, room, tile, formerDoorDepth;
} CottageFront;

typedef struct __attribute__((packed)) {
    float left, right;
    uint16_t count;
} CottageRun;

static LCRegionalBuilding *CottagePlan(void) {
    const float x = CottageWidth / 2.f, z = CottageDepth / 2.f, r = 1.65f;
    const struct __attribute__((packed)) {
        float bottom, top, street;
        uint32_t seed;
        uint8_t style, floors, wear, useAndRoof;
        uint16_t contours, sides;
        uint8_t roofFinish;
        uint16_t roofTriangles;
        uint8_t roofFlags;
        float roof[18][3];
        uint16_t corners;
        float outline[4][2];
    } plan = {
        .top = CottageEave, .seed = 43817,
        .style = LCBuildingStyleWeathered, .floors = 1, .wear = 1,
        .useAndRoof = LCBuildingUseCottage | 32, .contours = 1, .sides = 4,
        .roofFinish = LCBuildingRoofTile, .roofTriangles = 6,
        .roof = {
            {x,0,z}, {-x,0,z}, {-x,r,0}, {x,0,z}, {-x,r,0}, {x,r,0},
            {-x,0,-z}, {x,0,-z}, {x,r,0}, {-x,0,-z}, {x,r,0}, {-x,r,0},
            {-x,0,z}, {-x,0,-z}, {-x,r,0}, {x,0,-z}, {x,0,z}, {x,r,0}
        },
        .corners = 4, .outline = {{x,z},{-x,z},{-x,-z},{x,-z}},
    };
    const CottageFront front = {
        .lintel = 2.24f, .openingCount = 1,
        .doorLeft = 3.7f, .doorRight = 4.77f, .doorLayout = 17,
    };
    NSMutableData *record = [NSMutableData dataWithBytes:&plan length:sizeof(plan)];
    for (NSUInteger i = 0; i < 4; i++) {
        NSUInteger j = (i + 1) % 4;
        const CottageWall wall = {
            .start = {plan.outline[i][0], plan.outline[i][1]},
            .end = {plan.outline[j][0], plan.outline[j][1]}, .top = CottageEave,
            .kind = i == 0 ? 1 : 2, .light = {242, 242, 242, 255},
        };
        [record appendBytes:&wall length:sizeof(wall)];
        if (i == 0) [record appendBytes:&front length:sizeof(front)];
        const CottageRun run = {.right = i % 2 ? CottageDepth : CottageWidth};
        [record appendBytes:&run length:sizeof(run)];
    }

    LCMeshReader reader = {.data = record};
    LCRegionalBuilding *house = [[LCRegionalBuilding alloc] initWithReader:&reader];
    if (!house || reader.failed || reader.offset != record.length)
        [NSException raise:NSInternalInconsistencyException format:@"Invalid cottage probe plan"];
    return house;
}

static SCNMaterial *CottageMaterial(NSInteger slot, SCNMaterial *fallback) {
    NSArray *facades = LCFittedFacades();
    NSArray *panels = LCArchitectureCatalog()[@"panels"];
    NSInteger facade = slot - LCMeshFittedFacadeStart;
    NSInteger panel = slot - LCMeshPanelStart();
    NSString *file = nil;
    BOOL tiled = NO;
    float meters = 1.f;
    if (facade >= 0 && (NSUInteger)facade < facades.count) {
        file = [facades[facade][@"name"] stringByAppendingPathExtension:@"jpg"];
        tiled = YES;
    } else if (panel >= 0 && (NSUInteger)panel < panels.count) {
        NSDictionary *entry = panels[panel];
        file = [entry[@"name"] stringByAppendingPathExtension:@"jpg"];
        meters = [entry[@"finish"] isEqualToString:@"residential"] ? [entry[@"tileMeters"] floatValue] : 2.f;
        tiled = YES;
    } else if (slot == LCMeshEntrance) {
        file = @"doors.jpg";
    } else if (slot == LCMeshWindowRecess || slot == LCMeshPlasterTrim() ||
               slot == LCMeshCleanPlaster() || slot == LCMeshWeatheredPlaster()) {
        file = @"plastered_wall_02.jpg";
        tiled = YES;
    } else if (slot == 4 || slot == 7 || slot == 8 || slot == LCMeshGroundConcrete || slot == LCMeshStone) {
        file = @"concrete_floor_02.jpg";
        tiled = YES;
    } else if (slot == LCMeshGuardCap) {
        file = @"metal_plate_02.jpg";
        tiled = YES;
    }
    if (!file) return fallback;
    NSURL *url = LCBuildingTextureFile(file);
    if (![NSFileManager.defaultManager fileExistsAtPath:url.path] || meters <= 0.f)
        [NSException raise:NSInternalInconsistencyException format:@"Invalid cottage probe texture %@", url.path];

    SCNMaterial *material = LCSceneTexture(file, tiled);
    material.diffuse.contentsTransform = SCNMatrix4MakeScale(1.f / meters, 1.f / meters, 1.f);
    return material;
}

SCNNode *RampHouse(NSUInteger index) {
    @autoreleasepool {
        LCBuildingOutput *geometry = LCBuildingGenerateAtDetail(@[CottagePlan()], LCBuildingDetailClose);
        if (!geometry.shell.groups.count || !geometry.street.groups.count)
            [NSException raise:NSInternalInconsistencyException format:@"Incomplete cottage probe mesh"];

        extern NSArray *stock;
        if(stock){SCNNode *house=[SCNNode node];LCSceneInstallBuilding(geometry,house,stock);return house;}
        // Each cottage gets its own generated mesh and shares the same art.
        static NSArray<SCNMaterial *> *palette;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            SCNMaterial *fallback = [SCNMaterial material];
            fallback.lightingModelName = SCNLightingModelLambert;
            fallback.diffuse.contents = [NSColor colorWithWhite:.35 alpha:1];
            NSMutableArray<SCNMaterial *> *slots = [NSMutableArray array];
            for (NSInteger i = 0; i < LCMeshMaterialCount(); i++)
                [slots addObject:fallback];
            if (![NSProcessInfo.processInfo.environment[@"RAMP_PLAIN"] isEqualToString:@"1"]) {
                LCMesh *batches[] = {geometry.shell, geometry.upper, geometry.street};
                for (NSUInteger i = 0; i < sizeof(batches) / sizeof(*batches); i++) {
                    for (LCMeshGroup *group in batches[i].groups)
                        if (slots[group.slot] == fallback)
                            slots[group.slot] = CottageMaterial(group.slot, fallback);
                }
            }
            palette = slots.copy;
        });
        SCNNode *house = [SCNNode node];
        house.name = [NSString stringWithFormat:@"Cottage %lu", (unsigned long)index];
        LCSceneInstallBuilding(geometry, house, palette);
        return house;
    }
}
