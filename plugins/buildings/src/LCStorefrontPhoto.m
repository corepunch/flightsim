#import "LCBuilding.h"

@interface LCStorefrontPhoto ()
@property(nonatomic, readwrite) NSInteger slot;
@property(nonatomic, readwrite) float sourceAspect;
@property(nonatomic) LCFeatureMark glass;
@property(nonatomic) LCFeatureMark marquee;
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
            LCStorefrontPhoto *photo = [[LCStorefrontPhoto alloc] initWithEntry:bay directory:LCBuildingTextureDirectory().path];
            float w = photo.pixelSize.x, h = photo.pixelSize.y;
            if (!(w > 0 && h > 0)) [NSException raise:NSInvalidArgumentException format:@"Invalid street photo size for %@", photo.name];
            photo.slot = LCMeshBayStart() + i;
            photo.sourceAspect = w / h;
            NSArray *glass = bay[@"glass"];
            if (glass) photo.glass = (LCFeatureMark){[glass[0] floatValue]/w, 1-[glass[3] floatValue]/h,
                                                     [glass[2] floatValue]/w, 1-[glass[1] floatValue]/h, 0, LCFeatureWindow, 0, 0};
            for (int j = 0; j < photo.featureCount; j++) {
                LCFeatureMark mark = [photo featureAtIndex:j];
                if (mark.kind == LCFeatureMarquee) photo.marquee = mark;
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
    // A lobby belongs to a single bay. Neighbouring shops use the full collection.
    BOOL office = plan.use == LCBuildingUseEnclosed &&
        (plan.style == LCBuildingStyleOffice || plan.style == LCBuildingStyleModern);
    if (!index && !trade.length && (office || plan.use == LCBuildingUseHotel ||
        plan.style == LCBuildingStyleVilla || plan.use == LCBuildingUseApartments)) trade = @"entrance";
    NSArray *photos = LCStorefronts(trade);
    // Stride across the source sheets instead of walking a single sheet in order.
    NSUInteger step = trade.length ? 1 : 17 % photos.count;
    if (plan.seed & 1) step = photos.count - step;
    return photos[((plan.seed >> 1) + index * step) % photos.count];
}

// Current address plans carry actual doors, not the legacy facade-window
// layout codes 0-12. Preserve the existing legacy photo tiling for old maps.
static BOOL LCAddressWall(LCBuildingWall *wall) {
    if (!wall.front.openings.count) return NO;
    for (LCBuildingOpening *opening in wall.front.openings) if (opening.layout < 13) return NO;
    return YES;
}

static BOOL LCStreetShopWall(LCRegionalBuilding *plan, LCBuildingWall *wall) {
    if (!wall.streetFront || ![wall hasBase:plan] || plan.style == LCBuildingStyleFactory) return NO;
    if (wall.mainFront && !LCAddressWall(wall)) return YES;
    return plan.use == LCBuildingUseRetail || plan.use == LCBuildingUseHotel ||
           (wall.mainFront ? plan.facade.shops.count : wall.shops.count);
}

static LCBuildingWall *LCStreetNeighbor(LCRegionalBuilding *plan, LCBuildingWall *wall, BOOL atStart) {
    if (!LCStreetShopWall(plan, wall)) return nil;
    vector_float2 corner = atStart ? wall.start : wall.start + wall.along * wall.width;
    for (LCBuildingWall *other in plan.walls) {
        if (other == wall || !LCStreetShopWall(plan, other)) continue;
        vector_float2 joint = atStart ? other.start + other.along * other.width : other.start;
        if (simd_distance_squared(corner, joint) > 0.04f * 0.04f) continue;
        vector_float2 a = atStart ? other.along : wall.along;
        vector_float2 b = atStart ? wall.along : other.along;
        if (a.x*b.y - a.y*b.x > 0.20f) return other;
    }
    return nil;
}

float LCStreetProjection(LCRegionalBuilding *plan, LCBuildingWall *wall) {
    if (LCAddressWall(wall) || !LCStreetShopWall(plan, wall) || wall.front.recess != LCBuildingRecessFlush || wall.width < 2 ||
        LCStreetNeighbor(plan, wall, YES) || LCStreetNeighbor(plan, wall, NO)) return 0;
    for (LCBuildingOpening *opening in wall.front.openings) {
        if (opening.layout == LCBuildingOpeningService || opening.layout == LCBuildingOpeningShutter ||
            opening.layout == LCBuildingOpeningShopShutter || opening.layout == LCBuildingOpeningOpenPassage) return 0;
    }
    return .35f + .05f * (LCFacadeMix(plan.seed) % 7);
}

static LCStreetTile LCStreetPhotoTile(LCStorefrontPhoto *photo, LCFacadeRect area, BOOL publicFront) {
    LCStreetTile tile = {.slot = photo.slot, .area = area, .uvOrigin = {1,0}, .uvSize = {-1,1}};
    LCPlatePhoto image = {photo.slot, {1,0}, {-1,1}};
    if (photo.glass.u1 > photo.glass.u0)
        tile.window = (LCWindowBay){.measured = YES, .rect = LCPlateFeatureRect(photo.glass, image, area)};
    if (publicFront && photo.marquee.depth > 0)
        tile.marquee = LCPlateFeatureSign(photo.marquee, image, area, LCMeshMarqueeStart);
    return tile;
}

static NSString *LCStreetAccess(LCBuildingOpening *opening) {
    if (opening.layout == LCBuildingOpeningService) return @"service";
    if (opening.layout == LCBuildingOpeningShutter || opening.layout == LCBuildingOpeningShopShutter) return @"shutter";
    return nil;
}

// Fit an integral number of complete photographs. Share any width adjustment
// across the row so the last shop never loses its door or sign.
static void LCStreetSpan(NSMutableData *tiles, LCRegionalBuilding *plan, float left, float right, NSString *trade, LCBuildingWall *wall) {
    float height = [plan floorBase:1] - plan.street, width = right - left;
    if (width <= 0 || height <= 0) return;
    NSUInteger first = tiles.length / sizeof(LCStreetTile);
    // Separate surveyed frontages use independent rows beyond the corner shops.
    NSUInteger offset = wall.mainFront ? 0 : LCFacadeMix(1 + [plan.walls indexOfObjectIdenticalTo:wall]);
    BOOL publicFront = LCStreetShopWall(plan, wall);
    NSMutableArray<LCStorefrontPhoto *> *row = [NSMutableArray array];
    float natural = 0;
    while (natural < width) {
        NSString *selection = row.count && [trade isEqual:@"lobby"] ? @"" : trade;
        LCStorefrontPhoto *photo = LCStorefrontSelect(plan, offset + first + row.count, selection);
        float span = photo.sourceAspect * height;
        if (row.count && natural + span / 2 > width) break;
        [row addObject:photo];
        natural += span;
    }
    float x = left;
    for (NSUInteger i = 0; i < row.count; i++) {
        LCStorefrontPhoto *photo = row[i];
        float end = i + 1 == row.count ? right : x + width * photo.sourceAspect * height / natural;
        LCStreetTile tile = LCStreetPhotoTile(photo, (LCFacadeRect){x, end, plan.street, [plan floorBase:1]}, publicFront);
        [tiles appendBytes:&tile length:sizeof(tile)];
        x = end;
    }
}

// Use a single course of the building's measured window grid between entrances.
// One tile per pane keeps the UV crop and glass hit bounds together.
static void LCStreetWindows(NSMutableData *tiles, LCRegionalBuilding *plan, float left, float right) {
    if (right - left < .85f) return;
    NSInteger image = LCPlanFacadeImage(plan);
    NSDictionary *fit = LCFittedFacades()[image];
    vector_float2 grid = LC2([fit[@"columns"] floatValue], [fit[@"rows"] floatValue]);
    vector_float2 origin = LCFacadeOrigin(plan, image);
    float jamb = [fit[@"left"] floatValue], head = [fit[@"head"] floatValue], sill = [fit[@"sill"] floatValue];
    float width = right - left, height = plan.streetHeight;
    NSInteger count = MAX(1, lroundf(width / (height * .8f)));
    for (NSInteger i = 0; i < count; i++) {
        float l = left + width * i / count, r = i + 1 == count ? right : left + width * (i + 1) / count;
        LCStreetTile tile = {
            .slot = LCMeshFittedFacadeStart + image,
            .area = {l, r, plan.street, [plan floorBase:1]},
            .uvOrigin = (origin + LC2(1 - i, 0)) / grid, .uvSize = LC2(-1, 1) / grid,
            .window = {.measured = YES, .rect = {l + jamb*(r-l), r - jamb*(r-l),
                                                plan.street + height*(1-sill), plan.street + height*(1-head)}}
        };
        [tiles appendBytes:&tile length:sizeof(tile)];
    }
}

// The door sheet has four rows and columns, with an eight-pixel gutter per
// 256x512 source cell (city/buildings/doors.py).
static void LCStreetDoor(NSMutableData *tiles, LCRegionalBuilding *plan, LCBuildingWall *wall, LCBuildingOpening *opening, unsigned door) {
    float left = opening.left, right = opening.right;
    float bottom = fmaxf(wall.base, opening.sill), top = fminf([plan floorBase:1], wall.front.lintel);
    if (top <= bottom) return;
    vector_float2 gutter = LC2(8.f/256, 8.f/512);
    LCStreetTile entry = {
        .slot = LCMeshEntrance, .area = {left, right, bottom, top},
        .uvOrigin = (LC2(door % 4 + 1, door / 4) + gutter * LC2(-1, 1)) / 4,
        .uvSize = LC2(-1, 1) * (1 - 2 * gutter) / 4
    };
    [tiles appendBytes:&entry length:sizeof(entry)];
}

static void LCStreetReturn(NSMutableData *tiles, LCRegionalBuilding *plan, LCBuildingWall *wall) {
    if (![wall hasBase:plan]) return;
    float left = 0;
    for (LCBuildingOpening *opening in wall.front.openings) {
        NSString *trade = LCStreetAccess(opening);
        LCStreetWindows(tiles, plan, left, opening.left);
        if (trade) LCStreetSpan(tiles, plan, opening.left, opening.right, trade, wall);
        else if (opening.layout != LCBuildingOpeningOpenPassage) {
            unsigned door = opening.layout >= 16 && opening.layout < 32 ? opening.layout - 16 : 10;
            LCStreetDoor(tiles, plan, wall, opening, door);
        }
        left = opening.right;
    }
    LCStreetWindows(tiles, plan, left, wall.width);
}

// A surveyed door can straddle two tenant intervals. Split the photo spans
// around the whole opening first, then fit each tenant inside the gaps.
// This keeps the actual pedestrian threshold intact on either side of a shop.
static void LCStreetTenants(NSMutableData *tiles, LCRegionalBuilding *plan, LCBuildingWall *wall,
                            NSArray<LCBuildingShop *> *shops, float left, float right) {
    float previous = 0;
    for (NSUInteger i=0; i<MAX(1,shops.count); i++) {
        LCBuildingShop *shop = shops.count ? shops[i] : nil;
        float end = i+1==shops.count || !shop ? wall.width : shop.end*wall.width;
        float a = fmaxf(left,previous), b = fminf(right,end);
        NSString *trade = shop.kind==LCBuildingShopHotel ? @"lobby" : shop.name ?: @"";
        if (b-a>=1.4f) LCStreetSpan(tiles,plan,a,b,trade,wall);
        previous = end;
    }
}

static NSMutableData *LCStreetIndependentTiles(LCRegionalBuilding *plan, LCBuildingWall *wall) {
    NSMutableData *tiles = [NSMutableData data];
    if (!wall.streetFront || ((!wall.mainFront || LCAddressWall(wall)) && !LCStreetShopWall(plan,wall))) {
        LCStreetReturn(tiles, plan, wall);
        return tiles;
    }
    NSArray<LCBuildingShop *> *shops = wall.mainFront ? plan.facade.shops : wall.shops;
    float left = 0;
    if (LCAddressWall(wall)) {
        for (LCBuildingOpening *opening in wall.front.openings) {
            LCStreetTenants(tiles,plan,wall,shops,left,opening.left);
            NSString *access=LCStreetAccess(opening);
            if (access) LCStreetSpan(tiles,plan,opening.left,opening.right,access,wall);
            else if (opening.layout != LCBuildingOpeningOpenPassage) {
                unsigned texture=opening.layout>=16 && opening.layout<32 ? opening.layout-16 : 10;
                LCStreetDoor(tiles,plan,wall,opening,texture);
            }
            left=opening.right;
        }
        LCStreetTenants(tiles,plan,wall,shops,left,wall.width);
        return tiles;
    }
    // Legacy facade plans carry placeholder window layout codes and do not
    // define the positions of photographic storefront entrances.
    for (NSUInteger i = 0; i < MAX(1, shops.count); i++) {
        LCBuildingShop *shop = shops.count ? shops[i] : nil;
        float right = i + 1 == shops.count || !shop ? wall.width : shop.end * wall.width;
        NSString *trade = shop.name ?: @"";
        if (shop.kind == LCBuildingShopHotel) trade = @"lobby";
        if (!shop && (plan.use == LCBuildingUseGarage || plan.style == LCBuildingStyleFactory)) trade = @"shutter";
        for (LCBuildingOpening *opening in wall.front.openings) {
            NSString *access = LCStreetAccess(opening);
            if (!access || opening.right <= left || opening.left >= right) continue;
            float a = fmaxf(left, opening.left), b = fminf(right, opening.right);
            if (a - left < 0.5f) a = left;
            if (right - b < 0.5f) b = right;
            LCStreetSpan(tiles, plan, left, a, trade, wall);
            LCStreetSpan(tiles, plan, a, b, access, wall);
            left = b;
        }
        LCStreetSpan(tiles, plan, left, right, trade, wall);
        left = right;
    }
    return tiles;
}

static LCBuildingShop *LCStreetCornerShop(LCRegionalBuilding *plan, LCBuildingWall *wall, BOOL atStart) {
    NSArray<LCBuildingShop *> *shops = wall.mainFront ? plan.facade.shops : wall.shops;
    return atStart ? shops.firstObject : shops.lastObject;
}

static LCStreetTile LCStreetFitCornerTile(LCStreetTile original, LCFacadeRect area) {
    float scale = LCFacadeRectWidth(area) / LCFacadeRectWidth(original.area);
    LCStreetTile tile = original;
    tile.area = area;
    if (tile.window.measured) {
        tile.window.rect.l = area.l + (tile.window.rect.l - original.area.l)*scale;
        tile.window.rect.r = area.l + (tile.window.rect.r - original.area.l)*scale;
    }
    if (tile.marquee.depth > 0) {
        tile.marquee.rect.l = area.l + (tile.marquee.rect.l - original.area.l)*scale;
        tile.marquee.rect.r = area.l + (tile.marquee.rect.r - original.area.l)*scale;
    }
    return tile;
}

NSData *LCStreetTiles(LCRegionalBuilding *plan, LCBuildingWall *wall) {
    NSMutableData *tiles = LCStreetIndependentTiles(plan, wall);
    for (int end = 0; end < 2 && tiles.length; end++) {
        BOOL atStart = end == 0;
        LCBuildingWall *owner = LCStreetNeighbor(plan, wall, atStart);
        if (!owner) continue;
        LCBuildingShop *local = LCStreetCornerShop(plan, wall, atStart);
        LCBuildingShop *shared = LCStreetCornerShop(plan, owner, !atStart);
        BOOL keep = !!local.name.length != !!shared.name.length ? local.name.length > 0 :
                    wall.mainFront != owner.mainFront ? wall.mainFront :
                    [plan.walls indexOfObjectIdenticalTo:wall] < [plan.walls indexOfObjectIdenticalTo:owner];
        NSData *ownerTiles = LCStreetIndependentTiles(plan, owner);
        if (!ownerTiles.length) continue;
        const LCStreetTile *sources = ownerTiles.bytes;
        LCStreetTile source = sources[atStart ? ownerTiles.length/sizeof(*sources)-1 : 0];
        NSUInteger i = atStart ? 0 : tiles.length/sizeof(source)-1;
        LCStreetTile original = ((const LCStreetTile *)tiles.bytes)[i];
        if (!source.window.measured || !original.window.measured) continue;

        // The intersection of the two outer sign planes is depth * tan(turn/2)
        // beyond the wall. Keep the photographed area intact on both faces.
        float cosine = simd_dot(wall.along, owner.along);
        float miter = sqrtf((1 - cosine) / (1 + cosine));
        if (keep) {
            ((LCStreetTile *)tiles.mutableBytes)[i].marquee.miter[end] = original.marquee.depth * miter;
            continue;
        }
        source.marquee.miter[end] = source.marquee.depth * miter;

        // Match the survey's shop room depth. A short return belongs entirely
        // to the corner shop. Only split a bay if both businesses can fit.
        LCFacadeRect area = original.area;
        LCStreetTile replacements[2];
        NSUInteger count = 1;
        BOOL separate = local.name.length && [local.name caseInsensitiveCompare:shared.name] != NSOrderedSame;
        const float roomDepth = 2.65f;
        // A newly exposed, unassigned side has no tenancy boundaries. Reserve
        // the original shop width first, then fit the row beyond it.
        if (!wall.mainFront && !wall.shops.count && !wall.front.openings.count &&
            !LCStreetNeighbor(plan, wall, !atStart)) {
            float span = LCFacadeRectWidth(source.area);
            if (wall.width - span < roomDepth) span = wall.width;
            area.l = atStart ? 0 : wall.width - span;
            area.r = atStart ? span : wall.width;
            LCStreetTile corner = LCStreetFitCornerTile(source, area);
            tiles.length = 0;
            if (!atStart) LCStreetSpan(tiles, plan, 0, area.l, @"", wall);
            [tiles appendBytes:&corner length:sizeof(corner)];
            if (atStart) LCStreetSpan(tiles, plan, area.r, wall.width, @"", wall);
            continue;
        }
        if (separate && LCFacadeRectWidth(area) >= 2*roomDepth) {
            float span = LCClamp(LCFacadeRectWidth(source.area), roomDepth, LCFacadeRectWidth(area)*0.5f);
            if (atStart) area.r = area.l + span;
            else area.l = area.r - span;
            LCFacadeRect remaining = original.area;
            if (atStart) remaining.l = area.r;
            else remaining.r = area.l;
            replacements[atStart ? 1 : 0] = LCStreetFitCornerTile(original, remaining);
            count = 2;
        }
        replacements[atStart || count == 1 ? 0 : 1] = LCStreetFitCornerTile(source, area);
        [tiles replaceBytesInRange:NSMakeRange(i*sizeof(source), sizeof(source))
                        withBytes:replacements length:count*sizeof(source)];
    }
    return tiles;
}

typedef struct {
    double u0, v0, u1, v1, depth;
} LCStreetReliefRegion;

static void LCStreetReliefRequire(BOOL ok, NSString *field) {
    if (!ok) [NSException raise:NSInvalidArgumentException format:@"Invalid storefront relief: %@", field];
}

static BOOL LCStreetReliefKeys(id object, NSArray *keys) {
    return [object isKindOfClass:NSDictionary.class] &&
        [[NSSet setWithArray:[object allKeys]] isEqualToSet:[NSSet setWithArray:keys]];
}

static BOOL LCStreetReliefNumber(id value) {
    return [value isKindOfClass:NSNumber.class] &&
        CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID() && isfinite([value doubleValue]);
}

// Load and validate the authored data once. Values are copied into immutable
// native region buffers indexed by material slot, not interpreted while drawing.
static NSArray<NSData *> *LCStreetReliefProfiles(void) {
    static NSArray<NSData *> *profiles;
    static NSException *failure;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        @try {
            NSURL *url = LCBuildingTextureFile(@"storefront-relief.json");
            if (![NSFileManager.defaultManager fileExistsAtPath:url.path]) {
                // A standalone reference texture directory may omit this extension.
                profiles = @[];
                return;
            }
            NSData *bytes = [NSData dataWithContentsOfURL:url];
            id document = bytes ? [NSJSONSerialization JSONObjectWithData:bytes options:0 error:NULL] : nil;
            LCStreetReliefRequire(LCStreetReliefKeys(document,@[@"version",@"coordinates",@"depthUnit",@"profiles"]),@"document keys");
            id version = document[@"version"];
            LCStreetReliefRequire(LCStreetReliefNumber(version) && [version doubleValue] == 1,@"version");
            LCStreetReliefRequire([document[@"coordinates"] isEqual:@"photo-uv-bottom-left"],@"coordinates");
            LCStreetReliefRequire([document[@"depthUnit"] isEqual:@"metres"],@"depthUnit");
            NSArray *bays = LCArchitectureCatalog()[@"bays"];
            NSArray *names = [bays valueForKey:@"name"];
            LCStreetReliefRequire([NSSet setWithArray:names].count == names.count,@"duplicate catalogue photo names");
            NSDictionary *catalog = document[@"profiles"];
            LCStreetReliefRequire(LCStreetReliefKeys(catalog,names),@"profiles must match all catalogue photo names");
            NSMutableArray<NSData *> *indexed = [NSMutableArray arrayWithCapacity:bays.count];
            for (NSString *name in names) {
                NSArray *regions = catalog[name];
                LCStreetReliefRequire([regions isKindOfClass:NSArray.class] && regions.count,name);
                NSMutableData *regionData = [NSMutableData data];
                for (NSDictionary *entry in regions) {
                    NSString *field = [NSString stringWithFormat:@"%@[%lu]",name,
                        (unsigned long)(regionData.length/sizeof(LCStreetReliefRegion))];
                    LCStreetReliefRequire(LCStreetReliefKeys(entry,@[@"uv",@"depth"]),[field stringByAppendingString:@" keys"]);
                    NSArray *uv = entry[@"uv"];
                    id depth = entry[@"depth"];
                    LCStreetReliefRequire([uv isKindOfClass:NSArray.class] && uv.count == 4 && LCStreetReliefNumber(depth),[field stringByAppendingString:@" UV or depth type"]);
                    for (id value in uv) LCStreetReliefRequire(LCStreetReliefNumber(value),[field stringByAppendingString:@" finite numeric UV"]);
                    double l=[uv[0] doubleValue], b=[uv[1] doubleValue], r=[uv[2] doubleValue], t=[uv[3] doubleValue];
                    double d=[depth doubleValue];
                    LCStreetReliefRequire(0 < l && l < r && r < 1 && 0 < b && b < t && t < 1 &&
                        .03 <= fabs(d) && fabs(d) <= .25,[field stringByAppendingString:@" coordinate or depth bounds"]);
                    LCStreetReliefRegion region = {l,b,r,t,d};
                    // Prevent distinct decimal coordinates collapsing at native precision.
                    LCStreetReliefRequire(0 < (float)l && (float)l < (float)r && (float)r < 1 &&
                        0 < (float)b && (float)b < (float)t && (float)t < 1,[field stringByAppendingString:@" native coordinate precision"]);
                    const LCStreetReliefRegion *previous = regionData.bytes;
                    for (NSUInteger i=0; i<regionData.length/sizeof(*previous); i++) {
                        LCStreetReliefRegion a = previous[i];
                        LCStreetReliefRequire(fmin(a.u1,region.u1) <= fmax(a.u0,region.u0) ||
                            fmin(a.v1,region.v1) <= fmax(a.v0,region.v0),[field stringByAppendingFormat:@" overlaps region %lu",(unsigned long)i]);
                    }
                    [regionData appendBytes:&region length:sizeof(region)];
                }
                [indexed addObject:[regionData copy]];
            }
            profiles = [indexed copy];
        } @catch (NSException *exception) {
            failure = exception;
        }
    });
    if (failure) @throw failure;
    return profiles;
}

static NSData *LCStreetRelief(NSInteger slot) {
    NSArray<NSData *> *profiles = LCStreetReliefProfiles();
    NSInteger index = slot - LCMeshBayStart();
    return index >= 0 && (NSUInteger)index < profiles.count ? profiles[index] : nil;
}

static BOOL LCStreetReliefSurface(LCElevation e, LCStreetTile tile) {
    NSData *regions = LCStreetRelief(tile.slot);
    if (!LCClose(e) || !regions.length) return NO;
    LCPlate *plate = [LCPlate new];
    plate.photo = (LCPlatePhoto){tile.slot, tile.uvOrigin, tile.uvSize};
    const LCStreetReliefRegion *entries = regions.bytes;
    for (NSUInteger i=0; i<regions.length/sizeof(*entries); ++i) {
        LCStreetReliefRegion region = entries[i];
        LCFeatureMark mark = {.u0=region.u0,.v0=region.v0,.u1=region.u1,.v1=region.v1};
        LCFacadeRect box = LCPlateFeatureRect(mark, plate.photo, tile.area);
        // Keep photographed detail in its own tile; never extend through a
        // surveyed entrance or beyond the wall at a corner.
        if (LCFacadeRectWidth(box) < .04f || LCFacadeRectHeight(box) < .04f) continue;
        [plate insert:box depth:region.depth photo:LCPlateCrop(plate.photo, box, tile.area)
                 lining:NSNotFound area:tile.area];
    }
    LCPlateSurface(e, plate, tile.area, e.shell);
    return YES;
}

void LCGroundFront(LCElevation e) {
    float depth = LCStreetProjection(e.plan, e.wall);
    NSInteger side = LCBlindWallSlot(e.plan);
    // Finish projected panels in their own plane so the marquee and curb
    // shade the street photo without casting contact shadows on upper floors.
    __attribute__((objc_precise_lifetime)) LCWallContacts *contacts = nil;
    if (depth > 0) {
        float head = [e.plan floorBase:1];
        LCEmitSide(e, e.shell, side, 0, e.wall.base, head, 0, -depth, LCUNIT);
        LCEmitSide(e, e.shell, side, e.wall.width, e.wall.base, head, -depth, 0, LCUNIT);
        LCSlab(e, e.shell, side, 0, e.wall.width, head, -depth, 0, LCUNIT);
        e.projection = depth;
        if (e.contacts) e.contacts = contacts = [LCWallContacts new];
    }
    NSData *data = LCStreetTiles(e.plan, e.wall);
    const LCStreetTile *tiles = data.bytes;
    float left = 0;
    for (NSUInteger i = 0; i < data.length / sizeof(*tiles); i++) {
        LCStreetTile tile = tiles[i];
        LCFacadeRect r = tile.area;
        float head = [e.plan floorBase:1];
        LCBlindPanel(e, side, left, r.l, e.wall.base, head, 0);
        LCBlindPanel(e, side, r.l, r.r, e.wall.base, r.b, 0);
        LCBlindPanel(e, side, r.l, r.r, r.t, head, 0);
        left = r.r;
        if (tile.marquee.depth > 0 && e.detail != LCBuildingDetailSkyline) LCPlateMarquee(e, tile.marquee);
        if (tile.window.measured && e.broken.count && e.detail != LCBuildingDetailSkyline &&
            e.broken[LCWindowBayKey(tile.window, e.wall)]) {
            LCPlate *plate = [LCPlate new];
            plate.photo = (LCPlatePhoto){tile.slot, tile.uvOrigin, tile.uvSize};
            [plate insert:tile.window.rect depth:0 photo:LCPlateCrop(plate.photo, tile.window.rect, r) lining:NSNotFound area:r];
            LCPlateSurface(e, plate, r, e.street);
        } else if (!LCStreetReliefSurface(e, tile)) {
            float recess = tile.slot == LCMeshEntrance && LCClose(e) ? .14f : 0;
            if (recess) LCLining(e, (LCFacadeCut){r,recess,NO}, e.shell, side, 0, .45f, nil);
            LCPanelMesh(e, e.shell, tile.slot, r.l, r.r, r.b, r.t, recess, tile.uvSize, tile.uvOrigin, LCWHITE);
        }
    }
    LCBlindPanel(e, side, left, e.wall.width, e.wall.base, [e.plan floorBase:1], 0);
    if (contacts) LCFinishWall(e);
}
