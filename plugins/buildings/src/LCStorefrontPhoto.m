#import "LCBuilding.h"

@interface LCStorefrontPhoto ()
@property(nonatomic, readwrite) NSString *name;
@property(nonatomic, readwrite) NSInteger slot;
@property(nonatomic, readwrite) float sourceAspect;
@property(nonatomic) vector_float4 glass;
@property(nonatomic) LCPlatePhoto print;
@property(nonatomic) float marqueeDepth;
@end
@implementation LCStorefrontPhoto
@end

NSArray<LCStorefrontPhoto *> *LCStorefronts(NSString *trade) {
    static NSDictionary *groups;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary<NSString *, NSMutableArray *> *index = [NSMutableDictionary dictionary];
        [LCArchitectureCatalog()[@"bays"] enumerateObjectsUsingBlock:^(NSDictionary *bay, NSUInteger i, BOOL *stop) {
            (void)stop;
            NSArray *size = bay[@"size"], *glass = bay[@"glass"];
            float w = [size[0] floatValue], h = [size[1] floatValue];
            if (!(w > 0 && h > 0)) [NSException raise:NSInvalidArgumentException format:@"Invalid street photo size for %@", bay[@"name"]];
            LCStorefrontPhoto *photo = [LCStorefrontPhoto new];
            photo.name = bay[@"name"];
            photo.slot = LCMeshBayStart() + i;
            photo.sourceAspect = w / h;
            if (glass) photo.glass = LC4([glass[0] floatValue] / w, [glass[1] floatValue] / h,
                                         [glass[2] floatValue] / w, [glass[3] floatValue] / h);
            for (NSDictionary *mark in bay[@"features"]) {
                if (![mark[@"kind"] isEqual:@"marquee"]) continue;
                float u = [mark[@"u1"] floatValue], v = [mark[@"v1"] floatValue];
                photo.print = (LCPlatePhoto){photo.slot, {u, 1-v}, {[mark[@"u0"] floatValue]-u, v-[mark[@"v0"] floatValue]}};
                photo.marqueeDepth = [mark[@"depth"] floatValue];
            }
            NSArray *keys = [bay[@"kind"] isEqual:@"shop"] ? [bay[@"trades"] arrayByAddingObject:@""] : @[bay[@"kind"]];
            for (NSString *key in keys) {
                if (!index[key]) index[key] = [NSMutableArray array];
                [index[key] addObject:photo];
            }
        }];
        for (NSString *kind in @[@"", @"service", @"shutter", @"entrance", @"lobby"]) {
            if (!index[kind].count) [NSException raise:NSInvalidArgumentException format:@"Missing street photos for %@", kind];
        }
        groups = [index copy];
    });
    return groups[trade.lowercaseString] ?: groups[@""];
}

LCStorefrontPhoto *LCStorefrontSelect(LCRegionalBuilding *plan, NSInteger index, NSString *trade) {
    if (!trade.length && (plan.use == LCBuildingUseHotel || plan.style == LCBuildingStyleVilla ||
                          plan.use == LCBuildingUseApartments)) trade = @"entrance";
    NSArray *photos = LCStorefronts(trade);
    NSUInteger step = plan.seed & 1 ? photos.count - 1 : 1;
    return photos[((plan.seed >> 1) + index * step) % photos.count];
}

static LCPlateSign LCStreetMarquee(LCStorefrontPhoto *photo, LCStreetTile tile) {
    LCFacadeRect r = tile.area;
    float width = LCFacadeRectWidth(r);
    // The board is the fascia of this photograph.
    if (!tile.window.measured || width < 1.8f || !photo.print.slot) return (LCPlateSign){0};
    LCPlatePhoto print = photo.print;
    float depth = photo.marqueeDepth > 0 ? photo.marqueeDepth : 1.1f;
    float padding = fminf(.22f, width*.045f);
    r.l += padding;
    r.r -= padding;
    r.t -= .1f;
    r.b = fmaxf(fmaxf(r.b+2.35f, tile.window.rect.t), r.t-fminf(.95f, width*.16f));
    if (r.t-r.b < .28f) return (LCPlateSign){0};
    return (LCPlateSign){r, depth, print, LCMeshGuardCap, .04f};
}

// Fit an integral number of complete photographs. Share any width adjustment
// across the row so the last shop never loses its door or sign.
static void LCStreetSpan(NSMutableData *tiles, LCRegionalBuilding *plan, float left, float right, NSString *trade) {
    float height = [plan floorBase:1] - plan.street, width = right - left;
    if (width <= 0 || height <= 0) return;
    NSUInteger first = tiles.length / sizeof(LCStreetTile);
    NSMutableArray<LCStorefrontPhoto *> *row = [NSMutableArray array];
    float natural = 0;
    while (natural < width) {
        LCStorefrontPhoto *photo = LCStorefrontSelect(plan, first + row.count, trade);
        float span = photo.sourceAspect * height;
        if (row.count && natural + span / 2 > width) break;
        [row addObject:photo];
        natural += span;
    }
    float x = left;
    for (NSUInteger i = 0; i < row.count; i++) {
        LCStorefrontPhoto *photo = row[i];
        float end = i + 1 == row.count ? right : x + width * photo.sourceAspect * height / natural;
        vector_float4 g = photo.glass;
        LCStreetTile tile = {.slot = photo.slot, .area = {x, end, plan.street, [plan floorBase:1]}};
        // Photos run right to left in wall space. Glass is only a hit region.
        if (g.z > g.x) tile.window = (LCWindowBay){.measured = YES, .rect = {
            end - (end-x)*g.z, end - (end-x)*g.x, tile.area.t-height*g.w, tile.area.t-height*g.y}};
        tile.marquee = LCStreetMarquee(photo, tile);
        [tiles appendBytes:&tile length:sizeof(tile)];
        x = end;
    }
}

NSData *LCStreetTiles(LCRegionalBuilding *plan, LCBuildingWall *wall) {
    NSMutableData *tiles = [NSMutableData data];
    NSArray<LCBuildingShop *> *shops = wall.mainFront ? plan.facade.shops : wall.shops;
    float left = 0;
    for (NSUInteger i = 0; i < MAX(1, shops.count); i++) {
        LCBuildingShop *shop = shops.count ? shops[i] : nil;
        float right = i + 1 == shops.count || !shop ? wall.width : shop.end * wall.width;
        NSString *trade = shop.name ?: @"";
        if (shop.kind == LCBuildingShopHotel) trade = @"lobby";
        if (!shop && (plan.use == LCBuildingUseGarage || plan.style == LCBuildingStyleFactory)) trade = @"shutter";
        if (!shop && plan.use == LCBuildingUseEnclosed &&
            (plan.style == LCBuildingStyleOffice || plan.style == LCBuildingStyleModern)) trade = @"entrance";
        for (LCBuildingOpening *opening in wall.front.openings) {
            BOOL service = opening.layout == LCBuildingOpeningService;
            if (!service && opening.layout != LCBuildingOpeningShutter && opening.layout != LCBuildingOpeningShopShutter) continue;
            if (opening.right <= left || opening.left >= right) continue;
            float a = fmaxf(left, opening.left), b = fminf(right, opening.right);
            if (a - left < 0.5f) a = left;
            if (right - b < 0.5f) b = right;
            LCStreetSpan(tiles, plan, left, a, trade);
            LCStreetSpan(tiles, plan, a, b, service ? @"service" : @"shutter");
            left = b;
        }
        LCStreetSpan(tiles, plan, left, right, trade);
        left = right;
    }
    return tiles;
}

void LCGroundFront(LCElevation e) {
    LCBlindPanel(e, LCBlindWallSlot(e.plan), 0, e.wall.width, e.wall.base, e.plan.street, 0);
    NSData *data = LCStreetTiles(e.plan, e.wall);
    const LCStreetTile *tiles = data.bytes;
    for (NSUInteger i = 0; i < data.length / sizeof(*tiles); i++) {
        LCStreetTile tile = tiles[i];
        LCFacadeRect r = tile.area;
        if (tile.marquee.depth > 0 && e.detail != LCBuildingDetailSkyline) LCPlateMarquee(e, tile.marquee);
        if (tile.window.measured && e.broken.count && e.detail != LCBuildingDetailSkyline &&
            e.broken[LCWindowBayKey(tile.window, e.wall)]) {
            LCPlate *plate = [LCPlate new];
            plate.photo = (LCPlatePhoto){tile.slot, {1,0}, {-1,1}};
            [plate insert:tile.window.rect depth:0 photo:LCPlateCrop(plate.photo, tile.window.rect, r) lining:NSNotFound area:r];
            LCPlateSurface(e, plate, r, e.street);
        } else {
            LCPanelMesh(e, e.shell, tile.slot, r.l, r.r, r.b, r.t, 0, LC2(-1,1), LC2(1,0), LCWHITE);
        }
    }
}
