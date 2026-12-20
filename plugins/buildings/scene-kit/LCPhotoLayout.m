#import "LCScene.h"

enum { ShopSigns = 6 };

static LCPlatePhoto MarqueeArt(uint32_t seed, NSInteger ordinal) {
    NSInteger row = LCFacadeMix(seed);
    return (LCPlatePhoto){ShopSigns, {316.f/2048, (((row>>16)+ordinal)%16*64+4.f)/1024}, {-312.f/2048, 56.f/1024}};
}

// Convert bottom-up catalogue marks to the wall's right-to-left metre frame.
static LCPlatePhoto Photo(NSInteger slot) { return (LCPlatePhoto){slot,{1,0},{-1,1}}; }

static void Record(NSMutableArray<LCBuildingWall *> *walls, LCPhotoLayout layout, LCBuildingSpec *spec,
                   LCTexture *texture, int slot, float x, float w, float y, float h, int row, float tile, int bay) {
    LCFacadeRect area = {0,w,y,y+h};
    NSArray *doors = y==0 ? spec.doors : nil, *signs = y==0 ? spec.marquees : nil;
    float z = y==0 ? layout.projection : 0;
    LCPanel garage = layout.garage;
    LCFacadeRect opening = {x-garage.r,x-garage.l,garage.b,garage.t};
    BOOL gate = y==0 && LCPanelValid(garage);
    NSMutableData *reserved = [NSMutableData data];
    for (LCDoorSpec *door in doors) {
        float center = x-door.x, radius = fmaxf(.25f,door.width/2);
        LCFacadeRect rect = {center-radius,center+radius,0,door.height};
        [reserved appendBytes:&rect length:sizeof(rect)];
    }
    if (gate) [reserved appendBytes:&opening length:sizeof(opening)];
    LCPlateOptions options = LCPlateDefaults(slot);
    options.lining = 2;
    options.row = row;
    options.tile = tile;
    options.replaceDoors = doors!=nil;
    options.replaceGarage = gate;
    BOOL whole = !doors && !gate && texture &&
        (texture.role == LCTextureRoleShop || texture.role == LCTextureRoleShutter || texture.role == LCTextureRoleService);
    LCPlate *plate = texture && !whole ? LCPhotoRecordPlate(texture,area,options,reserved) : [LCPlate new];
    if (!texture || whole) plate.photo = Photo(slot);
    const LCFacadeRect *cuts = reserved.bytes;
    for (NSUInteger i=0; i<doors.count; i++) {
        LCFacadeRect r = cuts[i];
        if (gate && LCPanelValid(LCOverlap((LCPanel){r.l,r.r,r.b,r.t},(LCPanel){opening.l,opening.r,opening.b,opening.t}))) continue;
        [plate insert:r depth:.34f photo:plate.hasDoorPrint ? plate.doorPrint : Photo(5) lining:2 area:area];
    }
    NSInteger ordinal = bay;
    for (LCMarqueeSpec *sign in signs) {
        float center = x-sign.x, radius = fmaxf(.4f,sign.width/2), top = h-.06f;
        float cap = fminf(fmaxf(0,sign.rise),layout.ground+layout.copies*layout.band+layout.parapet-top);
        LCFacadeRect rect = {fmaxf(0,center-radius),fminf(w,center+radius),top-.62f,top+cap};
        if (rect.r-rect.l<=.4f) continue;
        LCPlateSign board = {rect,fmaxf(.3f,sign.depth),MarqueeArt(layout.seed,ordinal++),3,cap};
        [plate.signs appendBytes:&board length:sizeof(board)];
    }
    if (gate) {
        LCPlateOpening cut = {.bay={.rect=opening,.depth=layout.depth},.through=YES};
        [plate.openings appendBytes:&cut length:sizeof(cut)];
    }
    [walls addObject:[[LCBuildingWall alloc] initFrom:(vector_float2){x,z} to:(vector_float2){x-w,z} base:y top:y+h plate:plate]];
}

// Keep the survey's crop and openings when placing each tile in the catalogue's local wall frame.
static void Elevation(NSMutableArray<LCBuildingWall *> *walls, NSMutableArray<SCNMaterial *> *materials,
                      LCTextureCatalog *catalog, LCRegionalBuilding *survey, NSInteger face,
                      vector_float2 start, vector_float2 end, NSRange floors) {
    vector_float2 along = simd_normalize(end-start);
    LCBuildingRun *run = survey.walls[face].runs.firstObject;
    for (LCPhotoTile *tile in LCPhotoElevationTiles(survey,run,floors)) {
        LCTexture *texture = [catalog textureNamed:tile.source.record.name] ?: [[LCTexture alloc] initWithRecord:tile.source.record];
        NSUInteger slot = [materials indexOfObjectIdenticalTo:texture.material];
        if (slot == NSNotFound) {
            slot = materials.count;
            [materials addObject:texture.material];
        }
        LCFacadeRect r = tile.area, local = {0,r.r-r.l,r.b,r.t};
        LCPlate *plate = LCPhotoElevationPlateInArea(tile,LCBuildingDetailClose,local,slot);
        [walls addObject:[[LCBuildingWall alloc] initFrom:start+along*r.l to:start+along*r.r
                                                     base:r.b top:r.t plate:plate]];
    }
}

SCNNode *LCScenePhotoLayout(LCPhotoLayout layout, LCBuildingSpec *spec, LCRegionalBuilding *survey,
                            LCTextureCatalog *catalog, LCTexture *podium, LCTexture *shaft,
                            LCTexture *side, LCPalette *palette) {
    float half = layout.width/2, height = layout.ground+layout.copies*layout.band;
    float lip = layout.ground==height || (!layout.ground && layout.copies==1) ? layout.projection : 0;
    vector_float2 corners[] = {{half,lip},{-half,lip},{-half,-layout.depth},{half,-layout.depth}};
    NSMutableArray *materials = [@[podium.material ?: palette.fallback,shaft.material ?: palette.fallback,
        side.material ?: palette.concrete,palette.canopy,palette.tar,palette.door] mutableCopy];
    if (spec.marquees.count) [materials addObject:LCSceneTexture(@"shop-signs.jpg",NO)];
    NSMutableArray *walls = [NSMutableArray array];
    float tile = side ? fmaxf(1,side.tileMeters) : 4;
    int firstReturn = survey ? 0 : 1;
    for (int i=firstReturn; i<=3; i++) {
        vector_float2 a = corners[i], b = corners[(i+1)%4];
        if (survey) {
            NSData *data = LCStreetTiles(survey,survey.walls[i]);
            const LCStreetTile *tiles = data.bytes;
            vector_float2 along = simd_normalize(b-a);
            for (NSUInteger j=0; j<data.length/sizeof(*tiles); j++) {
                LCStreetTile bay = tiles[j];
                NSDictionary *entry = LCArchitectureCatalog()[@"bays"][bay.slot-LCMeshBayStart()];
                LCTexture *texture = [catalog textureNamed:entry[@"name"]];
                LCPlate *plate = [LCPlate new];
                plate.photo = Photo(materials.count);
                [materials addObject:texture.material];
                [walls addObject:[[LCBuildingWall alloc] initFrom:a+along*bay.area.l to:a+along*bay.area.r
                    base:bay.area.b top:bay.area.t plate:plate]];
            }
            continue;
        }
        LCPlate *plate = [LCPlate new];
        plate.photo = (LCPlatePhoto){2,{1,0},{-simd_distance(a,b)/tile,height*(side ? side.aspect : 1)/tile}};
        [walls addObject:[[LCBuildingWall alloc] initFrom:a to:b base:0 top:height plate:plate]];
    }
    if (podium && layout.bays>0) {
        float w = layout.width/layout.bays;
        for (int i=0; i<layout.bays; i++)
            Record(walls,layout,spec,podium,0,half-i*w,w,0,layout.ground,(layout.firstRow+i)%podium.rows,
                   tile,i);
    }
    if (survey) {
        for (int i=0; i<4; i++) {
            Elevation(walls,materials,catalog,survey,i,corners[i],corners[(i+1)%4],NSMakeRange(1,survey.floors-1));
        }
    } else {
        for (int i=0; i<layout.copies; i++)
            Record(walls,layout,spec,shaft,1,half,layout.width,layout.ground+i*layout.band,layout.band,0,tile,i);
    }
    NSInteger floors = survey ? survey.floors : MAX(1,spec ? spec.floors : layout.copies+(layout.bays>0));
    NSInteger seed = survey ? survey.seed : (spec ? spec.seed : 1);
    LCRegionalBuilding *plan = [[LCRegionalBuilding alloc] initWithContour:[NSData dataWithBytes:corners length:sizeof(corners)]
        walls:walls height:height floors:floors ground:layout.ground>0 ? layout.ground : height/floors seed:seed];
    if (!plan) return nil;
    SCNNode *root = [SCNNode node];
    LCSceneInstallBuilding(LCBuildingGenerateAtDetail(@[plan],LCBuildingDetailClose),root,materials);
    return root;
}
