#import "Checks.h"

typedef struct { float x, y, z, nx, ny, nz, u, v; } HBuildingVertex;
static const LCBuildingDetail HBuildingLevels[] = { LCBuildingDetailClose, LCBuildingDetailFlat, LCBuildingDetailSkyline };

#define HPlanFloats(...) [data appendBytes:(float[]){__VA_ARGS__} length:sizeof((float[]){__VA_ARGS__})]
#define HPlanBytes(...) [data appendBytes:(uint8_t[]){__VA_ARGS__} length:sizeof((uint8_t[]){__VA_ARGS__})]

static LCRegionalBuilding *HReadTestPlan(NSData *data) {
    LCMeshReader reader = { .data = data };
    LCRegionalBuilding *plan = [[LCRegionalBuilding alloc] initWithReader:&reader];
    HCheck(plan != nil && !reader.failed && reader.offset == data.length);
    return plan;
}

static LCMeshGroup *HBuildingGroup(LCMesh *mesh, NSInteger slot) {
    for (LCMeshGroup *group in mesh.groups) if (group.slot == slot) return group;
    return nil;
}

static NSData *HBuildingVertices(LCMesh *mesh, NSInteger slot) {
    const HBuildingVertex *points = mesh.vertices.bytes;
    NSData *indices = HBuildingGroup(mesh, slot).indices;
    const uint32_t *ids = indices.bytes;
    NSMutableData *vertices = [NSMutableData dataWithCapacity:indices.length * sizeof(*points) / sizeof(*ids)];
    for (NSUInteger i = 0; i < indices.length / sizeof(*ids); i++) {
        [vertices appendBytes:&points[ids[i]] length:sizeof(*points)];
    }
    return vertices;
}

static LCRegionalBuilding *HStreetPrintPlan(int trim, int sign, int hood, BOOL shutter) {
    NSMutableData *data = [NSMutableData data];
    HPlanFloats(-1,4,0);
    HPlanBytes(0,0,0,0, 1,1,shutter ? 1 : 0,1, 1,0,1,0, 4,0);
    HPlanFloats(0,0,6,0,6,5,0,5);
    HPlanFloats(0,0,6,0,-1,4);
    HPlanBytes(3,255,255,255,255);
    HPlanBytes(trim,sign < 0 ? 255 : 1,sign < 0 ? 255 : sign);
    HPlanFloats(0,0,2.45f);
    HPlanBytes(0,hood);
    HPlanFloats(hood ? 0.64f : 0);
    HPlanBytes(shutter ? 3 : 1,0);
    if (shutter) {
        HPlanFloats(0.25f,2,0.3f);
        HPlanBytes(3,0,0,80);
        HPlanFloats(2.2f,3.3f,0.1f);
        HPlanBytes(16,0,0,80);
        HPlanFloats(3.5f,5.75f,0.15f);
        HPlanBytes(LCBuildingOpeningShopShutter,0,0,80);
    } else {
        HPlanFloats(1,4,sign < 0 ? 0.9f : 0.3f);
        HPlanBytes(sign < 0 ? 0 : 3,0,0,80);
    }
    HPlanFloats(0,6);
    HPlanBytes(0,0);
    return HReadTestPlan(data);
}

typedef NS_ENUM(NSUInteger, HMarqueeExample) { HCinema, HTheatre, HDeli, HHotel, HMarket, HBluePlate };

static LCRegionalBuilding *HMarqueePlan(HMarqueeExample example, BOOL mirrored, uint8_t sideKind, float depth) {
    float width = example == HHotel ? 24 : example == HDeli ? 7 : 16;
    NSData *trade = [(@[@"Cinema", @"Theatre", @"Deli", @"Hotel", @"Market", @"Diner"])[example] dataUsingEncoding:NSUTF8StringEncoding];
    LCBuildingShopKind kind = example == HHotel ? LCBuildingShopHotel :
        example <= HTheatre ? LCBuildingShopServices : LCBuildingShopRetail;
    LCBuildingUse use = example == HHotel ? LCBuildingUseHotel : LCBuildingUseRetail;
    LCBuildingStyle style = example == HMarket ? LCBuildingStyleWeathered : LCBuildingStyleHistoric;
    NSMutableData *data = [NSMutableData data];
    HPlanFloats(-0.2f,16,0);
    NSUInteger seed = example == HTheatre ? 2 : 1;
    if (example == HBluePlate) {
        NSArray<LCStorefrontPhoto *> *diners = LCStorefronts(@"diner");
        for (NSUInteger i = 0; i < diners.count; i++)
            if ([diners[i].name isEqualToString:@"blueplate"]) seed = i * 2;
    }
    HPlanBytes(seed,0,0,0,style,4,0,use|64,1,0,2,0);
    HPlanBytes(0,212,212,212,0,1,kind,(uint8_t)trade.length);
    HPlanFloats(1);
    [data appendData:trade];
    HPlanBytes(4,0);
    HPlanFloats(0,0,width,0,width,depth,0,depth);
    HPlanFloats(0,0,width,0,-0.2f,16);
    HPlanBytes(1,255,255,255,255);
    HPlanFloats(0,0,2.52f);
    HPlanBytes(0,0);
    HPlanFloats(0);
    NSUInteger pairs = width / 6;
    float pitch = (width - 2.2f) / (2 * pairs);
    HPlanBytes((uint8_t)(2*pairs+1),0);
    for (NSUInteger i = 0; i <= 2 * pairs; i++) {
        BOOL door = i == pairs;
        float x = MIN(i,pairs)*pitch + (i > pairs ? 2.2f + (i-pairs-1)*pitch : 0);
        HPlanFloats(x+0.12f,x+(door ? 2.2f : pitch)-0.12f,door ? 0.1f : 0.32f);
        HPlanBytes(door ? (example == HHotel ? LCBuildingOpeningRevolving : 13) : 3,(uint8_t)i,(uint8_t)i,55);
    }
    NSUInteger count = width / 3;
    HPlanFloats(0,width);
    HPlanBytes((uint8_t)count,0);
    for (NSUInteger i = 0; i < count; i++) HPlanBytes(210);
    if (mirrored) HPlanFloats(0,depth,0,0,-0.2f,16);
    else HPlanFloats(width,0,width,depth,-0.2f,16);
    HPlanBytes(sideKind,255,255,255,255);
    if (sideKind == 9) {
        HPlanBytes(1,LCBuildingShopDining,4);
        HPlanFloats(1);
        [data appendBytes:"Cafe" length:4];
    }
    if (sideKind != 2) {
        HPlanFloats(0,0,2.52f);
        HPlanBytes(0,0);
        HPlanFloats(0);
        HPlanBytes(sideKind == 8 ? 1 : 0,0);
        if (sideKind == 8) {
            HPlanFloats(5,7,0);
            HPlanBytes(LCBuildingOpeningService,0,0,0);
        }
    }
    HPlanFloats(0,depth);
    NSUInteger sideBays = MAX(1,(NSUInteger)(depth / 3));
    HPlanBytes((uint8_t)sideBays,0);
    for (NSUInteger i=0; i<sideBays; ++i) {
        HPlanBytes(160);
        if (sideKind == 2) HPlanBytes(160);
    }
    return HReadTestPlan(data);
}

typedef struct {
    int profile;
    BOOL blank, shadedCorner;
    LCBuildingRoofFinish finish;
    BOOL pitched;
    float core;
    uint8_t wear;
    uint8_t opening;
    uint8_t bays;
    float openingWidth;
    __unsafe_unretained NSString *trade;
    LCBuildingShopKind kind;
    uint8_t unnamedTenants;
    __unsafe_unretained NSArray<NSNumber *> *row;
} HWallPlanOptions;

static LCRegionalBuilding *HConfiguredWallPlan(LCBuildingStyle style, LCBuildingUse use, uint8_t floors,
                                                uint8_t seed, uint8_t highSeed, float width,
                                                float facingRoof, HWallPlanOptions options) {
    NSMutableData *data = [NSMutableData data];
    HPlanFloats(-1,floors*4,0);
    const int flags = (options.finish ? 32 : 0) | ((options.profile || options.trade || options.unnamedTenants) ? 64 : 0);
    HPlanBytes(seed,highSeed,0,0,style,floors,options.wear,use|flags,1,0,1,0);
    if (options.finish) {
        HPlanBytes(options.finish,options.pitched ? 2 : 0,0,0);
        if (options.pitched) HPlanFloats(0,0,0,12,0,0,12,2.4f,5,0,0,0,12,2.4f,5,0,2.4f,5);
    }
    if (flags & 64) {
        HPlanBytes(options.profile,212,212,212,0,options.trade ? 1 : options.unnamedTenants);
        if (options.trade) {
            NSData *name = [options.trade dataUsingEncoding:NSUTF8StringEncoding];
            HPlanBytes(options.kind,(uint8_t)name.length);
            HPlanFloats(1);
            [data appendData:name];
        } else for (NSUInteger i = 1; i <= options.unnamedTenants; i++) {
            HPlanBytes(LCBuildingShopRetail,0);
            HPlanFloats((float)i/options.unnamedTenants);
        }
    }
    HPlanBytes(4,0);
    HPlanFloats(0,0,width,0,width,5,0,5);
    HPlanFloats(0,0,width,0,-1,floors*4);
    HPlanBytes((options.blank ? 0 : 1) | (facingRoof ? 128 : 0),options.shadedCorner ? 128 : 255,255,255,255);
    if (facingRoof) HPlanFloats(facingRoof);
    if (LCDetachedUse(use)) HPlanFloats(0,0);
    if (options.blank) return HReadTestPlan(data);
    HPlanFloats(options.core > 0 ? 6-options.core/2 : 0, options.core > 0 ? 6+options.core/2 : 0, 2.4f);
    HPlanBytes(0,0);
    HPlanFloats(0);
    if (options.row) {
        HPlanBytes((uint8_t)options.row.count,0);
        float pitch = width/MAX(1,options.row.count);
        for (NSUInteger i = 0; i < options.row.count; i++) {
            HPlanFloats(i*pitch+0.1f,(i+1)*pitch-0.1f,0.3f);
            HPlanBytes(options.row[i].unsignedCharValue,0,0,80);
        }
    } else {
        HPlanBytes(1,0);
        HPlanFloats(2,2+(options.openingWidth ? options.openingWidth : 2),0.3f);
        HPlanBytes(options.opening ? options.opening : 3,0,0,80);
    }
    HPlanFloats(0,width);
    NSUInteger bays = options.bays ? options.bays : 2;
    HPlanBytes((uint8_t)bays,0);
    for (NSUInteger i = 0; i < bays; i++) HPlanBytes(212);
    return HReadTestPlan(data);
}

static LCRegionalBuilding *HWallPlan(LCBuildingStyle style, LCBuildingUse use,
                                      uint8_t floors, uint8_t seed, uint8_t highSeed, float width, float roof) {
    return HConfiguredWallPlan(style, use, floors, seed, highSeed, width, roof, (HWallPlanOptions){0});
}

static float HWallVisibility(LCMesh *mesh, LCRegionalBuilding *plan, simd_float2 point) {
    const HBuildingVertex *p = mesh.vertices.bytes;
    const simd_float4 *colors = mesh.colors.bytes;
    for (LCMeshGroup *group in mesh.groups) {
        if (!LCMeshIsStorefront(group.slot) && !LCMeshIsElevation(group.slot) && group.slot != LCBlindWallSlot(plan)) continue;
        const uint32_t *ids = group.indices.bytes;
        for (NSUInteger i = 0; i < group.indices.length / sizeof(*ids); i += 3) {
            simd_float3 v[3];
            for (NSUInteger j = 0; j < 3; j++) {
                uint32_t index = ids[i+j];
                simd_float4 c = colors[index];
                HCheck(c.x == c.y && c.y == c.z && c.w == 1);
                v[j] = (simd_float3){p[index].x,c.x,p[index].y};
            }
            float light;
            if (LCMeshTriangleHeight((LCMeshTriangle){v[0],v[1],v[2]}, point, &light)) return light;
        }
    }
    HCheck(NO);
    return NAN;
}

static void HAppendBuildingCorners(NSMutableData *data, LCMesh *mesh, NSInteger slot) {
    NSData *indices = HBuildingGroup(mesh,slot).indices;
    const uint32_t *ids = indices.bytes;
    const HBuildingVertex *v = mesh.vertices.bytes;
    const vector_float4 *c = mesh.colors.bytes;
    HCheck(indices.length % (3*sizeof(*ids)) == 0);
    for (NSUInteger i=0; i<indices.length/sizeof(*ids); ++i) {
        HCheck(ids[i] < mesh.vertices.length/sizeof(*v) && ids[i] < mesh.colors.length/sizeof(*c));
        [data appendBytes:v+ids[i] length:sizeof(*v)];
        [data appendBytes:c+ids[i] length:sizeof(*c)];
    }
}

static void HCheckCombinedMesh(LCMesh *combined, LCMesh *near, LCMesh *far) {
    // Different levels can share corners. Compare every indexed triangle in
    // material order, including normals, UVs and the full lighting record.
    HCheck((combined != nil) == (near != nil || far != nil));
    HCheck(combined.vertices.length <= near.vertices.length + far.vertices.length);
    NSMutableIndexSet *slots = [NSMutableIndexSet indexSet];
    for (LCMeshGroup *group in near.groups) [slots addIndex:group.slot];
    for (LCMeshGroup *group in far.groups) [slots addIndex:group.slot];
    HCheck(combined.groups.count == slots.count);
    for (LCMeshGroup *group in combined.groups) {
        HCheck(group.slot == slots.firstIndex);
        [slots removeIndex:group.slot];
        NSMutableData *expected = [NSMutableData data], *actual = [NSMutableData data];
        HAppendBuildingCorners(expected,near,group.slot);
        HAppendBuildingCorners(expected,far,group.slot);
        HAppendBuildingCorners(actual,combined,group.slot);
        HCheck([actual isEqual:expected]);
    }
}

static NSArray<LCPhotoTile *> *HWallTiles(LCRegionalBuilding *plan, NSRange floors) {
    return LCPhotoElevationTiles(plan, plan.walls.firstObject.runs.firstObject, floors);
}

static simd_float2 HPhotoWorldUV(LCPhotoTile *tile, HBuildingVertex v) {
    LCFacadeRect face = tile.area;
    return (simd_float2){face.l+(tile.anchor-v.u)/tile.coverage*LCFacadeRectWidth(face),
        face.t-(v.v-tile.verticalOrigin)/tile.vertical*LCFacadeRectHeight(face)};
}

static void HCheckPhotoSample(HBuildingVertex v, NSArray<LCPhotoTile *> *tiles) {
    float least = INFINITY;
    LCPhotoTile *tile = nil;
    for (LCPhotoTile *candidate in tiles) {
        LCFacadeRect face = candidate.area;
        simd_float2 sample = HPhotoWorldUV(candidate, v);
        float outside = fmaxf(0,fmaxf(fmaxf(face.l-v.x,v.x-face.r),fmaxf(face.b-v.y,v.y-face.t)));
        float error = outside*1000 + fabsf(sample.x-v.x) + fabsf(sample.y-v.y);
        if (error < least) { least = error; tile = candidate; }
    }
    HCheck(tile != nil);
    simd_float2 sample = HPhotoWorldUV(tile, v);
    simd_float2 delta = (simd_float2){v.x,v.y}-sample, normal = {v.nx,v.ny};
    float travel = simd_dot(delta,normal);
    HCheck(simd_length(delta-normal*travel) < 0.0001f);
    HCheck(travel >= -0.0001f && travel <= fmaxf(0,v.z)+0.0001f);
    LCFacadeRect face = tile.area;
    if (v.nz == 0 && v.z > 0) {
        simd_float2 scale = {LCFacadeRectWidth(face)/tile.coverage,LCFacadeRectHeight(face)/tile.vertical};
        float edge = fminf(fminf(fabsf(sample.x-face.l),fabsf(sample.x-face.r)),
                           fminf(fabsf(sample.y-face.b),fabsf(sample.y-face.t)));
        HCheck((edge < 0.001f || travel > 0) && simd_length(delta/scale) <= 2.0f/512+0.00001f);
    }
    HCheck(v.u >= -0.0001f && v.u <= 1.0001f && v.v >= tile.verticalOrigin-0.0001f && v.v <= tile.verticalOrigin+tile.vertical+0.0001f);
}

static NSUInteger HCheckPhotoMesh(LCMesh *mesh, NSSet<NSNumber *> *slots, NSArray<LCPhotoTile *> *tiles, NSData *openings, BOOL shell) {
    float minU = 2, maxU = -1, minV = 2, maxV = -1;
    NSUInteger count = 0;
    const HBuildingVertex *p = mesh.vertices.bytes;
    for (LCMeshGroup *group in mesh.groups) {
        if (shell) HCheck(!LCMeshIsFittedFacade(group.slot));
        if (![slots containsObject:@(group.slot)]) continue;
        const uint32_t *ids = group.indices.bytes;
        for (NSUInteger i = 0; i < group.indices.length/sizeof(*ids); i++, count++) {
            HBuildingVertex v = p[ids[i]];
            HCheckPhotoSample(v, tiles);
            if (!openings || (v.nz == 0 && v.z == 0)) HCheck(v.z == 0);
            else {
                const LCPlateOpening *cuts = openings.bytes;
                BOOL matched = NO;
                for (NSUInteger j = 0; j < openings.length/sizeof(*cuts); j++) {
                    LCWindowBay bay = cuts[j].bay;
                    // Emitted positions pass through a wall transform; at 30 m
                    // one Float ULP can be almost two micrometres.
                    if (v.z == bay.depth && fminf(fabsf(v.x-bay.rect.l),fabsf(v.x-bay.rect.r)) < 0.00001f &&
                        fminf(fabsf(v.y-bay.rect.t),fabsf(v.y-bay.rect.b)) < 0.00001f) { matched = YES; break; }
                }
                HCheck(matched);
            }
            minU = fminf(minU,v.u); maxU = fmaxf(maxU,v.u);
            minV = fminf(minV,v.v); maxV = fmaxf(maxV,v.v);
        }
    }
    HCheck(count > 0);
    if (shell) {
        float low = INFINITY, high = -INFINITY, vLow = INFINITY, vHigh = -INFINITY;
        for (LCPhotoTile *tile in tiles) {
            low = fminf(low,tile.anchor-tile.coverage);
            high = fmaxf(high,tile.anchor);
            vLow = fminf(vLow,tile.verticalOrigin);
            vHigh = fmaxf(vHigh,tile.verticalOrigin+tile.vertical);
        }
        HCheck(fabsf(minU-low) < 0.002f && fabsf(maxU-high) < 0.002f);
        HCheck(fabsf(minV-vLow) < 0.002f && fabsf(maxV-vHigh) < 0.002f);
    }
    return count;
}

static void HCheckMeasuredOpening(LCRegionalBuilding *plan, LCWindowBay opening) {
    LCWindowBay matched;
    LCFacadeRect box = opening.rect;
    LCBuildingWall *wall = plan.walls.firstObject;
    HCheck(LCBuildingWallWindow(wall, LCFacadeRectCenter(box), plan, &matched));
    HCheck([LCFacadeRectKey(box) isEqual:LCFacadeRectKey(matched.rect)]);
    HCheck(!LCBuildingWallWindow(wall, (simd_float2){box.l-0.01f,LCFacadeRectCenter(box).y}, plan, &matched));
}

static void HCheckBalconies(LCMesh *mesh, NSData *balconies, NSData *openings) {
    const LCPlateBalcony *doors = balconies.bytes;
    const LCPlateOpening *cuts = openings.bytes;
    NSUInteger count = balconies.length/sizeof(*doors);
    HCheck(mesh.groups.count == (count ? 1 : 0));
    if (!count) return;
    NSMutableSet<NSData *> *corners = [NSMutableSet set];
    const HBuildingVertex *p = mesh.vertices.bytes;
    // Each mark owns one wall-backed box with a single concrete finish.
    LCMeshGroup *group = mesh.groups.firstObject;
    HCheck(group.slot == 0 && mesh.vertices.length == 20*count*sizeof(*p));
    const uint32_t *ids = group.indices.bytes;
    HCheck(group.indices.length == 30*count*sizeof(*ids));
    for (NSUInteger i = 0; i < group.indices.length/sizeof(*ids); i += 3) {
        HCheck(ids[i] < 20*count && ids[i+1] < 20*count && ids[i+2] < 20*count);
        HBuildingVertex a = p[ids[i]], b = p[ids[i+1]], c = p[ids[i+2]];
        simd_float3 ab = {b.x-a.x,b.y-a.y,b.z-a.z}, ac = {c.x-a.x,c.y-a.y,c.z-a.z};
        HCheck(simd_dot(simd_cross(ab,ac), (simd_float3){a.nx,a.ny,a.nz}) > 0 && a.z <= 0);
        HCheck(fabsf((b.u-a.u)*(c.v-a.v)-(b.v-a.v)*(c.u-a.u)) > 0);
        if (a.ny == 1) {
            for (NSUInteger j = 0; j < 3; j++) {
                HBuildingVertex v = p[ids[i+j]];
                [corners addObject:[NSData dataWithBytes:(float[]){v.x,v.y,v.z == 0 ? 0 : v.z} length:3*sizeof(float)]];
            }
        }
    }
    for (NSUInteger i = 0; i < count; i++) {
        LCFacadeRect door = doors[i].door;
        float xs[] = {door.l,door.r};
        for (NSUInteger j = 0; j < 2; j++) {
            HCheck([corners containsObject:[NSData dataWithBytes:(float[]){xs[j],door.b,0} length:3*sizeof(float)]]);
            HCheck([corners containsObject:[NSData dataWithBytes:(float[]){xs[j],door.b,-doors[i].depth} length:3*sizeof(float)]]);
        }
        for (NSUInteger j = 0; j < openings.length/sizeof(*cuts); j++) {
            LCFacadeRect cut = cuts[j].bay.rect;
            HCheck(!LCPanelValid(LCOverlap((LCPanel){door.l,door.r,door.b,door.t}, (LCPanel){cut.l,cut.r,cut.b,cut.t})));
        }
    }
}

static NSSet<NSNumber *> *HCheckBuildingPlate(LCRegionalBuilding *plan, BOOL damage) {
    LCBuildingWall *wall = plan.walls.firstObject;
    NSRange floors = NSMakeRange(1,plan.floors-1);
    NSArray<LCPhotoTile *> *tiles = HWallTiles(plan, floors);
    HCheck(tiles.count > 0);
    NSMutableSet<NSNumber *> *slots = [NSMutableSet set];
    NSMutableData *openings = [NSMutableData data], *balconies = [NSMutableData data];
    LCPhotoTile *representative=tiles.firstObject;
    NSMutableDictionary<NSNumber *,NSNumber *> *rowArea=[NSMutableDictionary dictionary];
    NSMutableDictionary<NSNumber *,NSMutableArray *> *floorTiles=[NSMutableDictionary dictionary];
    float head=NAN,sill=NAN,glazing=NAN;
    for(LCPhotoTile *tile in tiles) {
        [slots addObject:@(tile.source.slot)];
        HCheck(tile.source.slot==representative.source.slot && tile.floorStrip==representative.floorStrip);
        HCheck(tile.coverage>0 && tile.vertical>0);
        if(!tile.masonry){
            HCheck(tile.coverage<=tile.anchor+.0001f && tile.anchor<=1.0001f);
            HCheck(tile.verticalOrigin>=0 && tile.verticalOrigin+tile.vertical<=1.001f);
        }
        NSInteger floor=[plan floorIndexAt:(tile.area.b+tile.area.t)*.5f];
        float bottom=[plan floorBase:floor],top=[plan floorBase:floor+1];
        HCheck(tile.area.b>=bottom-.001f && tile.area.t<=top+.001f);
        NSDictionary *strip=tile.source.record.floorStrips[tile.floorStrip];
        NSArray *pixels=strip[@"pixels"]; float ph=[pixels[3] floatValue]-[pixels[1] floatValue];
        vector_float2 photo=tile.source.record.pixelSize;
        float metresPerPixel=plan.storey/ph;
        if(!tile.masonry){
            HCheck(fabsf(tile.coverage*photo.x*metresPerPixel-LCFacadeRectWidth(tile.area))<.001f);
            HCheck(fabsf(tile.vertical*photo.y*metresPerPixel-LCFacadeRectHeight(tile.area))<.001f);
            HCheck(fabsf(tile.area.b-bottom)<.001f && fabsf(tile.area.t-top)<.001f);
            HCheck(fabsf(tile.verticalOrigin-[pixels[1] floatValue]/photo.y)<.00001f);
            float lo=(tile.anchor-tile.coverage)*photo.x,hi=tile.anchor*photo.x;
            BOOL start=NO,end=NO;
            for(NSNumber *b in strip[@"baysPx"]) {start|=fabsf(lo-b.floatValue)<.001f;end|=fabsf(hi-b.floatValue)<.001f;}
            HCheck(start&&end);
        } else {
            NSArray *sw=strip[@"masonryPx"];
            float swW=[sw[2] floatValue]-[sw[0] floatValue],swH=[sw[3] floatValue]-[sw[1] floatValue];
            HCheck(fabsf(tile.coverage*swW*metresPerPixel-LCFacadeRectWidth(tile.area))<.001f);
            HCheck(fabsf(tile.vertical*swH*metresPerPixel-LCFacadeRectHeight(tile.area))<.001f);
            HCheck(tile.anchor==1 && tile.verticalOrigin==0);
        }
        LCPlate *plate=LCPhotoElevationPlate(tile,LCBuildingDetailClose);
        HCheck(!tile.masonry || (plate.openings.length==0 && plate.balconies.length==0));
        [openings appendData:plate.openings]; [balconies appendData:plate.balconies];
        const LCPlateOpening *cuts=plate.openings.bytes;
        for(NSUInteger i=0;i<plate.openings.length/sizeof(*cuts);i++){
            LCFacadeRect rect=cuts[i].bay.rect;
            if(isnan(head)){head=rect.t-bottom;sill=rect.b-bottom;glazing=LCFacadeRectWidth(rect);}
            HCheck(fabsf(rect.t-bottom-head)<.001f && fabsf(rect.b-bottom-sill)<.001f);
            HCheck(fabsf(glazing-LCFacadeRectWidth(rect))<.001f);
        }
        if(!floorTiles[@(floor)]) floorTiles[@(floor)]=[NSMutableArray array];
        // All pieces on a floor must conserve area without overlap. This also
        // covers the deliberately partial last sample at every pier boundary.
        for(LCPhotoTile *other in floorTiles[@(floor)]){
            float dx=fminf(tile.area.r,other.area.r)-fmaxf(tile.area.l,other.area.l);
            float dy=fminf(tile.area.t,other.area.t)-fmaxf(tile.area.b,other.area.b);
            HCheck(dx<.0001f || dy<.0001f);
        }
        [floorTiles[@(floor)] addObject:tile];
        rowArea[@(floor)]=@([rowArea[@(floor)] doubleValue]+LCFacadeRectWidth(tile.area)*LCFacadeRectHeight(tile.area));
    }
    HCheck(slots.count==1 && rowArea.count==floors.length);
    NSMutableArray *photographed=[NSMutableArray array],*piers=[NSMutableArray array];
    for(LCPhotoTile *tile in tiles) [(tile.masonry?piers:photographed) addObject:tile];
    for(NSNumber *key in rowArea){
        float h=[plan floorBase:key.integerValue+1]-[plan floorBase:key.integerValue];
        HCheck(fabs([rowArea[key] doubleValue]-wall.width*h)<.02);
    }
    const LCPlateOpening *cuts = openings.bytes;
    NSUInteger cutCount = openings.length/sizeof(*cuts);
    HCheck(cutCount > 0);
    for (NSUInteger i = 0; i < cutCount; i++) HCheckMeasuredOpening(plan, cuts[i].bay);


    for (NSUInteger i = 0; i < 3; i++) {
        LCBuildingDetail detail = HBuildingLevels[i];
        LCBuildingOutput *mesh = LCBuildingGenerateAtDetail(@[plan], detail);
        HCheckBalconies(mesh.balconies, balconies, openings);
        NSUInteger count = HCheckPhotoMesh(mesh.shell, slots, photographed, nil, YES);
        if (detail != LCBuildingDetailClose) {
            HCheck(count == 6*photographed.count);
            for (NSNumber *slot in slots) HCheck(!HBuildingGroup(mesh.upper,slot.integerValue));
            LCMeshGroup *swatch=HBuildingGroup(mesh.shell,representative.source.masonrySlot);
            HCheck(swatch.indices.length==piers.count*6*sizeof(uint32_t));
        }
        else {
            HCheck(count > 6);
            HCheck(HCheckPhotoMesh(mesh.upper, slots, photographed, openings, NO) == cutCount*5*6);
        }
        if (!damage || i == 2) continue;
        LCWindowBay bay = cuts[0].bay;
        NSData *panes = LCWindowBayPanes(bay);
        HCheck(panes.length >= sizeof(LCFacadeRect));
        LCFacadeRect hit = ((const LCFacadeRect *)panes.bytes)[0];
        LCBuildingDamage *broken = @{LCWindowBayKey(bay,wall):[NSSet setWithObject:LCFacadeRectKey(hit)]};
        LCMesh *upper = LCBuildingGenerate(@[plan], @[@(detail)], broken, @[]).upper;
        __block NSUInteger bars = 0;
        LCWindowBayBars(bay, ^(LCFacadeRect rect, BOOL vertical) { bars++; });
        // Only the damaged bay needs a cut in the otherwise flat print.
        NSUInteger backs = (i == 0 ? cutCount-1 : 0)+panes.length/sizeof(hit)-1;
        HCheck(HBuildingGroup(upper, LCMeshWindowRecess) != nil);
        NSUInteger samples = 0;
        const HBuildingVertex *vertices = upper.vertices.bytes;
        for (LCMeshGroup *group in upper.groups) if ([slots containsObject:@(group.slot)]) {
            const uint32_t *ids = group.indices.bytes;
            for (NSUInteger j = 0; j < group.indices.length/sizeof(*ids); j++, samples++) HCheckPhotoSample(vertices[ids[j]],photographed);
        }
        HCheck(samples == 6*(backs+bars+(i == 0 ? 4*cutCount : 0)));
    }
    return slots;
}

static void HCheckFlatPhotoCuts(void) {
    for (int shaded = 0; shaded < 2; shaded++) {
        LCRegionalBuilding *plan = HConfiguredWallPlan(LCBuildingStyleModern, LCBuildingUseHotel, 3, 1, 0, 12, 0,
                                                       (HWallPlanOptions){.shadedCorner = shaded});
        LCBuildingWall *wall = plan.walls.firstObject;
        LCFacadeRect area = {0, 12, 4, 8}, rect = {2, 4, 5, 7};
        LCPlate *plate = [LCPlate new];
        NSInteger slot = HWallTiles(plan, NSMakeRange(1,2)).firstObject.source.slot;
        plate.photo = (LCPlatePhoto){slot, {1, 0}, {-1, 1}};
        LCPlatePhoto crop = LCPlateCrop(plate.photo,rect,area);
        for (int shifted = 0; shifted < 2; shifted++) {
            plate.openings.length = 0;
            crop.origin.x -= shifted*.05f;
            [plate insert:rect depth:.2f photo:crop lining:NSNotFound area:area];
            LCMeshBatch *shell = [LCMeshBatch new], *upper = [LCMeshBatch new];
            LCElevation e = {.plan=plan,.wall=wall,.shell=shell,.upper=upper,.detail=LCBuildingDetailFlat};
            LCUpperPhotoSurface(e,plate,area);
            BOOL split = shaded || shifted;
            HCheck(HBuildingGroup(shell.mesh,slot).indices.length == (split ? 24 : 6)*sizeof(uint32_t));
            HCheck(HBuildingGroup(upper.mesh,slot).indices.length == (split ? 6 : 0)*sizeof(uint32_t));
            HCheck(plate.openings.length == sizeof(LCPlateOpening));
        }
    }
}

static void HCheckPhotoElevations(void) {
    NSMutableSet<NSNumber *> *slots = [NSMutableSet set];
    for (NSNumber *floors in @[@5,@6,@7,@9,@13]) for (uint8_t seed = 1; seed <= 4; seed++) {
        LCRegionalBuilding *plan = HWallPlan(LCBuildingStyleHistoric, LCBuildingUseHotel, floors.intValue, seed, 0, 20, 0);
        [slots unionSet:HCheckBuildingPlate(plan, NO)];
    }
    LCRegionalBuilding *office = HWallPlan(LCBuildingStyleOffice, LCBuildingUseEnclosed, 6, 1, 0, 24, 0);
    [slots unionSet:HCheckBuildingPlate(office, NO)];
    for (uint8_t seed = 0; seed <= 16; seed++) {
        LCRegionalBuilding *plan = seed == 16 ? HWallPlan(LCBuildingStyleOffice, LCBuildingUseEnclosed, 6, 1, 0, 160, 0) :
            HWallPlan(LCBuildingStyleHistoric, LCBuildingUseHotel, 6, seed, 0, 160, 0);
        NSMutableSet<NSNumber *> *wide = [NSMutableSet set];
        for (LCPhotoTile *tile in HWallTiles(plan, NSMakeRange(1,5))) [wide addObject:@(tile.source.slot)];
        if (seed == 16) HCheck(wide.count == LCPhotoElevationChoices(plan, plan.walls.firstObject.runs.firstObject, NSMakeRange(1,5)).count);
        [slots unionSet:wide];
    }
    NSMutableSet<NSNumber *> *expected = [NSMutableSet set];
    for(LCPhotoSource *source in LCPhotoElevationCatalog()) [expected addObject:@(source.slot)];
    // The calibrated hotel alias is deliberately never offered to the random
    // historic/office portfolio. Exercise its dedicated authored style, not a
    // hard-coded addition to the coverage set. Prove real visible panels and
    // measured cut geometry at all three LODs before accounting for its slot.
    LCRegionalBuilding *landmark=HWallPlan(LCBuildingStyleGrandHotel,LCBuildingUseHotel,8,1,0,57,0);
    NSArray<LCPhotoTile *> *hotelTiles=HWallTiles(landmark,NSMakeRange(1,7));
    HCheck(hotelTiles.count>0);
    LCPhotoSource *hotelSource=hotelTiles.firstObject.source;
    HCheck(hotelSource.landmarkOnly&&[hotelSource.record.name isEqual:@"limestone-facade"]);
    NSUInteger hotelCuts=0;
    for(LCPhotoTile *tile in hotelTiles) {
        HCheck(tile.source==hotelSource);
        LCPlate *plate=LCPhotoElevationPlate(tile,LCBuildingDetailClose);
        if(!tile.masonry) hotelCuts+=plate.openings.length/sizeof(LCPlateOpening);
    }
    HCheck(hotelCuts>0);
    for(NSUInteger i=0;i<3;i++) {
        LCBuildingOutput *geometry=LCBuildingGenerateAtDetail(@[landmark],HBuildingLevels[i]);
        HCheck(HBuildingGroup(geometry.shell,hotelSource.slot).indices.length || HBuildingGroup(geometry.upper,hotelSource.slot).indices.length);
    }
    [slots addObject:@(hotelSource.slot)];
    // Reach each actual family with its own floor/width eligibility. Do not
    // mistake an arbitrary four seed examples for material coverage.
    for(NSInteger seed=0;seed<256 && ![slots isEqualToSet:expected];seed++) {
        for(NSNumber *kind in @[@(LCBuildingStyleHistoric),@(LCBuildingStyleOffice)]) {
            // Cover every measured donor height; 7-storey frontages are
            // not eligible for the short facade fixtures or the narrow towers.
            for(NSNumber *h in @[@2,@3,@4,@5,@6,@7,@8,@9,@10,@11,@12,@13]) {
                LCRegionalBuilding *plan=HWallPlan(kind.intValue,LCBuildingUseEnclosed,h.intValue,(uint8_t)seed,0,h.intValue>8?12:55,0);
                LCBuildingRun *run=plan.walls.firstObject.runs.firstObject;
                NSArray *almost=LCPhotoElevationChoices(plan,run,NSMakeRange(1,h.intValue-1));
                HCheck([almost isEqual:LCPhotoElevationChoices(plan,run,NSMakeRange(1,1))]);
                for(LCPhotoSource *source in almost){HCheck(!source.landmarkOnly);[slots addObject:@(source.slot)];}
            }
        }
    }
    if (![slots isEqualToSet:expected]) {
        NSMutableSet *missing=[expected mutableCopy];[missing minusSet:slots];
        NSMutableSet *extra=[slots mutableCopy];[extra minusSet:expected];
        NSLog(@"Facade coverage mismatch: missing %@; extra %@",missing,extra);
    }
    HCheck([slots isEqualToSet:expected]);
    for (NSNumber *use in @[@(LCBuildingUseEnclosed),@(LCBuildingUseHotel)]) {
        LCRegionalBuilding *plan = HConfiguredWallPlan(LCBuildingStyleModern, use.intValue, 5, 1, 0, 12, 0,
                                                      (HWallPlanOptions){.bays = 6});
        NSArray<NSDictionary *> *panels = LCArchitectureCatalog()[@"panels"];
        HCheck([panels[LCBlindWallSlot(plan)-LCMeshPanelStart()][@"finish"] isEqual:@"mineral"]);
        HCheckBuildingPlate(plan, YES);
    }
}

static void HCheckFacingRoofs(void) {
    for (NSUInteger height = 0; height < 2; height++) {
        float roof = height ? 13.5f : 12;
        NSUInteger painted = 0;
        for (uint8_t seed = 0; seed < 12; seed++) {
            LCRegionalBuilding *plan = HWallPlan(LCBuildingStyleStucco, LCBuildingUseRetail, 6, seed, 0, 12, roof);
            LCBuildingWall *wall = plan.walls.firstObject;
            NSRange band = [wall roofBand:plan];
            HCheck(band.location == (height ? 3 : 2) && band.length == 2);
            NSUInteger end = NSMaxRange(band);
            NSRange ranges[] = {NSMakeRange(1,band.location-1), NSMakeRange(end,plan.floors-end)};
            for (NSUInteger i = 0; i < 2; i++) {
                for (LCPhotoTile *tile in HWallTiles(plan, ranges[i])) {
                    LCPlate *plate = LCPhotoElevationPlate(tile, LCBuildingDetailClose);
                    const LCPlateOpening *openings = plate.openings.bytes;
                    for (NSUInteger j = 0; j < plate.openings.length/sizeof(*openings); j++) {
                        LCWindowBay bay;
                        LCFacadeRect box = openings[j].bay.rect;
                        HCheck(LCBuildingWallWindow(wall, LCFacadeRectCenter(box), plan, &bay));
                        HCheck([LCFacadeRectKey(box) isEqual:LCFacadeRectKey(bay.rect)]);
                    }
                }
            }
            LCWindowBay bay;
            HCheck(!LCBuildingWallWindow(wall, (simd_float2){3,14}, plan, &bay));
            LCBuildingMural art;
            if (!LCBuildingWallMural(wall, plan, &art)) continue;
            painted++;
            float top = [plan floorBase:end];
            HCheck(art.bottom > roof && art.bottom+art.height < top);
            HCheck(art.left > 0 && art.left+art.width < wall.width && art.width >= 4.f &&
                   art.width <= 8.f && art.height > 0 && art.index >= 0 && art.index < 16);
            HCheck(LCBlindWallSlot(plan) == LCMeshWeatheredPlaster());
            for (NSUInteger i = 0; i < 3; i++) {
                LCBuildingOutput *output = LCBuildingGenerateAtDetail(@[plan], HBuildingLevels[i]);
                BOOL storefront = NO;
                for (LCMeshGroup *group in output.shell.groups) storefront |= LCMeshIsStorefront(group.slot);
                for (LCMeshGroup *group in output.street.groups) storefront |= LCMeshIsStorefront(group.slot);
                HCheck(storefront && HBuildingGroup(output.shell, LCBlindWallSlot(plan)) != nil);
                NSData *corners = HBuildingVertices(output.shell, LCMeshStreetArtPageSlot(LCStreetArtPageForIndex(art.index),NO));
                const HBuildingVertex *p = corners.bytes;
                HCheck(corners.length == 6*sizeof(*p) && p[0].u > p[2].u);
                for (NSUInteger j = 0; j < 6; j++) HCheck(p[j].z < 0 && p[j].y > roof && p[j].y < top);
            }
        }
        HCheck(painted > 0 && painted < 12);
    }
}

static void HCheckMuralPolicies(void) {
    NSUInteger rough=0,modern=0,fullWidth=0,minWidth=0;
    NSMutableIndexSet *tags=[NSMutableIndexSet indexSet];
    HWallPlanOptions blank={.blank=YES};
    for (uint16_t seed=0;seed<128;++seed) {
        LCBuildingMural art;
        LCRegionalBuilding *weathered=HConfiguredWallPlan(LCBuildingStyleFactory,LCBuildingUseEnclosed,3,seed,0,9,0,blank);
        if (LCBuildingWallMural(weathered.walls.firstObject,weathered,&art)) {
            ++rough;[tags addIndex:art.index];
            HCheck(art.index>=0 && art.index<20 && art.left>=.28f && art.left+art.width<9);
            HCheck(art.bottom>weathered.street && art.bottom-weathered.street<=.98f && art.width>art.height);
            HCheck(art.width>=4.f && art.width<=8.f);
            fullWidth += art.width==8.f;
            minWidth += art.width==4.f;
            float initialBottom=art.bottom, initialWidth=art.width;
            weathered.siteGround=^float(simd_float2 pt){return 1.1f+.08f*pt.x;};
            HCheck(LCBuildingWallMural(weathered.walls.firstObject,weathered,&art));
            HCheck(art.bottom>initialBottom && art.width<=initialWidth && art.bottom>=1.35f+.08f*(art.left+art.width)-.001f);
            weathered.siteGround=nil;
            LCBuildingOutput *output=LCBuildingGenerateAtDetail(@[weathered],LCBuildingDetailClose);
            NSData *corners=HBuildingVertices(output.shell,LCMeshStreetArtPageSlot(LCStreetArtPageForIndex(art.index),NO));
            HCheck(corners.length==6*sizeof(HBuildingVertex));
        }
        LCRegionalBuilding *office=HConfiguredWallPlan(LCBuildingStyleModern,LCBuildingUseEnclosed,3,seed,0,9,0,blank);
        if (LCBuildingWallMural(office.walls.firstObject,office,&art)) ++modern;
        LCRegionalBuilding *occupied=HWallPlan(LCBuildingStyleFactory,LCBuildingUseRetail,3,seed,0,9,0);
        HCheck(!LCBuildingWallMural(occupied.walls.firstObject,occupied,&art));
        LCRegionalBuilding *garage=HConfiguredWallPlan(LCBuildingStyleFactory,LCBuildingUseGarage,3,seed,0,9,0,blank);
        HCheck(!LCBuildingWallMural(garage.walls.firstObject,garage,&art));
        LCRegionalBuilding *villa=HConfiguredWallPlan(LCBuildingStyleVilla,LCBuildingUseVilla,2,seed,0,9,0,blank);
        HCheck(!LCBuildingWallMural(villa.walls.firstObject,villa,&art));
    }
    LCRegionalBuilding *narrow=HConfiguredWallPlan(LCBuildingStyleFactory,LCBuildingUseEnclosed,3,7,0,4.55f,0,blank);
    LCBuildingMural reject;
    HCheck(!LCBuildingWallMural(narrow.walls.firstObject,narrow,&reject));
    HCheck(rough>modern && modern>0 && tags.count>=16 && [tags containsIndex:16] && [tags containsIndex:17] &&
           [tags containsIndex:18] && [tags containsIndex:19] && fullWidth>0 && minWidth>0);
}

static void HCheckRoofFittings(void) {
    HWallPlanOptions roofs[] = {
        {.finish = LCBuildingRoofZinc, .pitched = YES},
        {.finish = LCBuildingRoofGlass, .pitched = YES},
        {.finish = LCBuildingRoofZinc},
    };
    for (NSUInteger roof = 0; roof < 3; roof++) {
        LCRegionalBuilding *plan = HConfiguredWallPlan(LCBuildingStyleStucco, LCBuildingUseEnclosed, 2, 1, 0, 12, 0, roofs[roof]);
        for (NSUInteger i = 0; i < 3; i++) {
            LCMesh *shell = LCBuildingGenerateAtDetail(@[plan], HBuildingLevels[i]).shell;
            const HBuildingVertex *vertices = shell.vertices.bytes;
            NSMutableSet<NSNumber *> *bays = [NSMutableSet set];
            BOOL ridge = NO;
            for (LCMeshGroup *group in shell.groups) {
                if (!LCMeshIsFittedFacade(group.slot)) continue;
                const uint32_t *ids = group.indices.bytes;
                for (NSUInteger j = 0; j < group.indices.length/sizeof(*ids); j++) {
                    HBuildingVertex p = vertices[ids[j]];
                    if (p.y > plan.top) [bays addObject:@((NSInteger)(p.x/6))];
                }
            }
            for (NSUInteger j = 0; j < shell.vertices.length/sizeof(*vertices); j++) ridge |= vertices[j].y > plan.high.y;
            BOOL visible = i != 2 && roof == 0;
            HCheck(visible ? [bays isEqualToSet:[NSSet setWithArray:(@[@0,@1])]] : bays.count == 0);
            HCheck(ridge == visible);
            HCheck((plan.parapetHeight > 0) == !roofs[roof].pitched);
            if (!roofs[roof].pitched) {
                NSData *cap = HBuildingVertices(shell,LCMeshGuardCap);
                const HBuildingVertex *v = cap.bytes;
                HCheck(cap.length == 30 * sizeof(*v));
                BOOL lip = NO, soffit = NO;
                for (NSUInteger j = 0; j < cap.length/sizeof(*v); j++) {
                    HCheck(v[j].y > plan.top && v[j].y <= plan.high.y);
                    lip |= v[j].nz == -1 && v[j].z < 0 && v[j].y == plan.high.y;
                    soffit |= v[j].ny == -1;
                }
                HCheck(lip && soffit);
            }
        }
    }
    for (NSUInteger i = 0; i < 2; i++) {
        HWallPlanOptions options = {.core = i ? 3.3f : 2.14f};
        LCRegionalBuilding *plan = HConfiguredWallPlan(LCBuildingStyleModern, LCBuildingUseHotel, 9, i*8, 0, 12, 0, options);
        LCBuildingWall *wall = plan.walls.firstObject;
        HCheck(wall.runs.count == 1 && wall.runs.firstObject.count == 2);
        NSSet<NSNumber *> *slots = HCheckBuildingPlate(plan, NO);
        for (NSUInteger level = 0; level < 3; level++) {
            LCBuildingOutput *output = LCBuildingGenerateAtDetail(@[plan], HBuildingLevels[level]);
            NSInteger photo = LCStorefrontSelect(plan, 0, @"").slot;
            HCheck(HBuildingGroup(output.shell, photo) || HBuildingGroup(output.street, photo));
            NSMutableSet<NSNumber *> *used = [NSMutableSet set];
            for (LCMeshGroup *group in output.shell.groups) {
                HCheck(group.slot < 12 || group.slot > 27);
                if (LCMeshIsElevation(group.slot)) [used addObject:@(group.slot)];
            }
            HCheck([used isEqualToSet:slots]);
        }
    }
}

static NSArray<NSNumber *> *HFacadeNames(NSArray<NSString *> *names) {
    NSMutableArray<NSNumber *> *images = [NSMutableArray arrayWithCapacity:names.count];
    for (NSString *name in names) [images addObject:@(LCFacadeNamed(name))];
    return images;
}

static NSUInteger HFacadeSeed(NSInteger image, NSInteger skyline, NSInteger floors) {
    NSArray<NSNumber *> *row = LCFacadeRow(skyline, floors);
    for (NSUInteger seed = 0; seed < 8192; seed++) {
        if (row[LCFacadeMix(seed)%row.count].integerValue == image) return seed;
    }
    HCheck(NO);
    return 0;
}

static void HCheckFacadeFit(LCRegionalBuilding *plan, NSInteger photo) {
    HCheck(LCPlanFacadeImage(plan) == photo);
    HCheck(LCMeshIsFittedFacade(LCMeshFittedFacadeStart+photo));
    HCheck(LCMeshIsFittedWindow(LCMeshFittedWindowStart()+photo));
    HCheckBuildingPlate(plan, NO);
}

static void HCheckFacadeSelection(void) {
    NSArray<NSDictionary *> *facades = LCFittedFacades();
    NSMutableSet<NSNumber *> *used = [NSMutableSet set];
    for (LCBuildingStyle style = LCBuildingStyleTenement; style <= LCBuildingStyleHistoric; style++) {
        NSInteger skyline = 12+style;
        NSArray<NSNumber *> *options = LCFacadeRow(skyline, 2);
        HCheck(options.count >= 3 && [NSSet setWithArray:options].count == options.count);
        for (NSNumber *image in options) {
            NSDictionary *fit = facades[image.integerValue];
            float left = [fit[@"left"] floatValue], head = [fit[@"head"] floatValue], sill = [fit[@"sill"] floatValue];
            HCheck(left >= 0.03f && left < 1-left && head > 0 && head < sill && sill < 1);
            HCheck([fit[@"columns"] intValue] >= 2 && [fit[@"rows"] intValue] >= 4);
            NSUInteger seed = HFacadeSeed(image.integerValue, skyline, 2);
            HCheckFacadeFit(HWallPlan(style, LCBuildingUseEnclosed, 2, seed & 255, seed >> 8, 12, 0), image.integerValue);
            [used addObject:image];
        }
    }
    NSArray<NSNumber *> *towers = HFacadeNames(@[@"ivory",@"blinds",@"ribbon",@"dock",@"buff",@"limestone",
        @"jade",@"inlay",@"alabaster",@"azure",@"granite",@"shaft"]);
    NSArray<NSNumber *> *hotelPhotos = [towers arrayByAddingObjectsFromArray:HFacadeNames(@[@"cream",@"claret"])];
    NSSet<NSNumber *> *apartmentChoices = [NSSet setWithArray:LCFacadeChoices(LCMeshApartmentSkyline,0)];
    HCheck(![apartmentChoices intersectsSet:[NSSet setWithArray:hotelPhotos]]);
    NSArray<NSString *> *families = @[@"rich",@"mid",@"rich",@"rich",@"mid",@"rich",@"rich",@"mid",@"rich",@"rich",@"rich",@"photo",@"mid",@"mid"];
    NSMutableArray<LCRegionalBuilding *> *buildings = [NSMutableArray array];
    NSArray<LCStorefrontPhoto *> *entrances = LCStorefronts(@"entrance");
    for (NSNumber *count in @[@7,@8,@24]) {
        NSUInteger floors = count.unsignedIntegerValue;
        NSArray<NSNumber *> *photos = floors < 8 ? hotelPhotos : towers;
        HCheck([LCFacadeChoices(LCMeshHotelSkyline, floors) isEqual:photos]);
        for (NSUInteger i = 0; i < photos.count; i++) {
            NSInteger photo = photos[i].integerValue;
            NSUInteger seed = HFacadeSeed(photo, LCMeshHotelSkyline, floors);
            LCBuildingStyle style = i%2 ? LCBuildingStyleHistoric : LCBuildingStyleModern;
            LCRegionalBuilding *plan = HConfiguredWallPlan(style, LCBuildingUseHotel, floors, seed & 255, seed >> 8, 12, 0,
                                                          (HWallPlanOptions){.wear = 1});
            HCheck([facades[photo][@"family"] isEqual:families[i]]);
            LCStorefrontPhoto *entry=LCStorefrontSelect(plan,0,@"");
            HCheck(([entrances containsObject:entry] || [LCStorefronts(@"neutral entrance") containsObject:entry]) &&
                   ![entry.name isEqual:@"lobby"]);
            HCheckFacadeFit(plan, photo);
            [buildings addObject:plan];
            [used addObject:@(photo)];
        }
    }
    NSArray<NSNumber *> *prefix = HFacadeNames(@[@"gallery",@"loggia",@"terrace",@"balcony",@"pebble",@"slate",@"court"]);
    NSArray<NSNumber *> *choices = LCFacadeChoices(LCMeshApartmentSkyline,0);
    HCheck(choices.count >= prefix.count && [[choices subarrayWithRange:NSMakeRange(0,prefix.count)] isEqual:prefix]);
    for (NSNumber *image in LCFacadeRow(LCMeshApartmentSkyline,2)) {
        NSUInteger seed = HFacadeSeed(image.integerValue, LCMeshApartmentSkyline, 2);
        LCRegionalBuilding *plan = HConfiguredWallPlan(LCBuildingStyleWeathered, LCBuildingUseApartments, 2, seed & 255, seed >> 8, 12, 0,
                                                      (HWallPlanOptions){.wear = 1});
        HCheckFacadeFit(plan, image.integerValue);
        [buildings addObject:plan];
        [used addObject:image];
    }
    HCheck(used.count == facades.count);
    LCRegionalBuilding *sound = HWallPlan(LCBuildingStyleWeathered, LCBuildingUseApartments, 2, 1, 0, 12, 0);
    LCRegionalBuilding *unclassified = HConfiguredWallPlan(LCBuildingStyleWeathered, LCBuildingUseEnclosed, 2, 1, 0, 12, 0,
                                                          (HWallPlanOptions){.wear = 1});
    HCheck(LCPlanBaseSkyline(sound) != LCMeshApartmentSkyline && LCPlanBaseSkyline(unclassified) == LCPlanBaseSkyline(sound));
    LCRegionalBuilding *hotel = HWallPlan(LCBuildingStyleModern, LCBuildingUseHotel, 2, 1, 0, 12, 0);
    LCRegionalBuilding *namedHotel = HConfiguredWallPlan(LCBuildingStyleHistoric, LCBuildingUseHotel, 2, 1, 0, 12, 0,
        (HWallPlanOptions){.finish = LCBuildingRoofZinc, .trade = @"HOTEL", .kind = LCBuildingShopHotel});
    [buildings addObjectsFromArray:@[hotel,namedHotel]];
    for (LCRegionalBuilding *plan in buildings) {
        float first = [plan floorBase:1];
        NSInteger source = HWallTiles(plan, NSMakeRange(1,plan.floors-1)).firstObject.source.slot;
        for (NSUInteger i = 0; i < 2; i++) {
            LCBuildingOutput *geometry = LCBuildingGenerateAtDetail(@[plan], HBuildingLevels[i]);
            LCMesh *upper = geometry.upper;
            HCheck(HBuildingGroup(i == 0 ? upper : geometry.shell, source) != nil);
            const HBuildingVertex *p = upper.vertices.bytes;
            // A fascia touching the top of its photo ends exactly at the floor seam.
            for (NSUInteger j = 0; j < upper.vertices.length/sizeof(*p); j++) HCheck(p[j].y <= first || p[j].z >= 0);
        }
    }
    LCRegionalBuilding *historic = HWallPlan(LCBuildingStyleHistoric, LCBuildingUseRetail, 2, 1, 0, 12, 0);
    LCRegionalBuilding *cafe = HConfiguredWallPlan(LCBuildingStyleHistoric, LCBuildingUseRetail, 2, 1, 0, 12, 0,
        (HWallPlanOptions){.trade = @"", .kind = LCBuildingShopDining});
    HCheck(LCPlanBaseSkyline(historic) == LCMeshHistoricBrickSkyline && LCPlanBaseSkyline(cafe) == LCPlanBaseSkyline(historic));
    HCheck(LCPlanBaseSkyline(namedHotel) == LCMeshHotelSkyline && namedHotel.roofDetails.finish == LCBuildingRoofZinc);
    HCheck(namedHotel.facade.shops.firstObject.kind == LCBuildingShopHotel && cafe.facade.shops.firstObject.kind == LCBuildingShopDining);
    HCheck(LCPlanFacadeImage(namedHotel) != LCPlanFacadeImage(cafe));
    for (LCRegionalBuilding *plan in @[historic,cafe,namedHotel]) HCheckFacadeFit(plan, LCPlanFacadeImage(plan));

    [used removeAllObjects];
    NSArray<NSNumber *> *block = LCFacadeRow(12+LCBuildingStyleStucco, 6);
    for (uint32_t parcel = 0; parcel < 12; parcel++) {
        uint32_t seed = (((400+parcel*22)*32*73856093u) ^ (180u*32*19349663u)) & 0x7fffffffu;
        [used addObject:block[LCFacadeMix(seed)%block.count]];
    }
    HCheck(used.count >= 5);

    NSSet *lodging=[NSSet setWithArray:LCStorefronts(@"hotel lobby")];
    HCheck(lodging.count==4 && ![lodging intersectsSet:[NSSet setWithArray:LCStorefronts(@"bank")]]);
    for (NSString *trade in @[@"hotel:court",@"hotel:arcade",@"hotel:marble",@"hotel:canopy"])
        HCheck(LCStorefronts(trade).count==1 && [lodging containsObject:LCStorefrontSelect(namedHotel,0,trade)]);
    HCheck([lodging containsObject:LCStorefrontSelect(namedHotel,0,@"lobby")]);
    for (NSUInteger seed=0;seed<256;seed++) {
        LCRegionalBuilding *p=HWallPlan(LCBuildingStyleTenement,LCBuildingUseRetail,2,seed,0,12,0);
        HCheck(![LCStorefrontSelect(p,0,@"").name isEqual:@"lobby"]);
        HCheck(![LCStorefrontSelect(p,0,@"entrance").name isEqual:@"lobby"]);
        HCheck([LCStorefronts(@"bank") containsObject:LCStorefrontSelect(p,0,@"bank")]);
    }
    for (NSString *trade in @[@"Pharmacy",@"Books",@"Video"]) {
        NSArray<LCStorefrontPhoto *> *photos = LCStorefronts(trade.lowercaseString);
        HCheck(photos.count >= 2);
        for (NSUInteger i = 0; i < photos.count; i++) {
            LCRegionalBuilding *plan = HConfiguredWallPlan(LCBuildingStyleTenement, LCBuildingUseRetail, 2, i*2, 0, 12, 0,
                                                         (HWallPlanOptions){.trade = trade, .kind = LCBuildingShopRetail});
            HCheck(LCStorefrontSelect(plan,0,trade) == photos[i]);
            for (NSUInteger j = 0; j < 3; j++) {
                LCBuildingOutput *output = LCBuildingGenerateAtDetail(@[plan], HBuildingLevels[j]);
                HCheck(HBuildingGroup(output.shell, photos[i].slot) != nil);
            }
        }
    }
}

// Compare all four physical edges independently against the source photo.
static void HCheckPhotoSign(LCPlateSign sign, LCFacadeRect area, LCFeatureMark mark) {
    float w = LCFacadeRectWidth(area), h = LCFacadeRectHeight(area);
    HCheck(sign.depth == mark.depth && sign.edgeRGB == mark.edgeRGB);
    HCheck(sign.paint == LCMeshMarqueeStart + mark.finish);
    HCheck(fabsf(sign.rect.l - (area.r - w*mark.u1)) < .0001f);
    HCheck(fabsf(sign.rect.r - (area.r - w*mark.u0)) < .0001f);
    HCheck(fabsf(sign.rect.b - (area.b + h*mark.v0)) < .0001f);
    HCheck(fabsf(sign.rect.t - (area.b + h*mark.v1)) < .0001f);
    HCheck(simd_distance(sign.print.origin,LC2(mark.u1,1-mark.v1)) < .0001f);
    HCheck(simd_distance(sign.print.size,LC2(mark.u0-mark.u1,mark.v1-mark.v0)) < .0001f);
}

static void HCheckStreetSign(LCStreetTile tile) {
    NSDictionary *entry = LCArchitectureCatalog()[@"bays"][tile.slot-LCMeshBayStart()];
    LCFeatureMark mark = {0};
    for (NSDictionary *feature in entry[@"features"]) {
        if (![feature[@"kind"] isEqual:@"marquee"]) continue;
        mark = (LCFeatureMark){[feature[@"u0"] floatValue],[feature[@"v0"] floatValue],
                               [feature[@"u1"] floatValue],[feature[@"v1"] floatValue],
                               [feature[@"depth"] floatValue],LCFeatureMarquee,
                               (int)[@[@"smooth",@"ribbed",@"weathered"] indexOfObject:feature[@"finish"]],
                               [feature[@"edgeRGB"] unsignedIntValue]};
    }
    HCheck(tile.marquee.depth == mark.depth);
    if (mark.depth) {
        HCheck(tile.marquee.print.slot == tile.slot);
        HCheckPhotoSign(tile.marquee,tile.area,mark);
    }
}

static void HCheckPhotoMappings(void) {
    for (LCPhotoRecord *record in [LCPhotoRecord recordsInDirectory:LCBuildingTextureDirectory().path]) {
        for (int i = 0; i < 2; i++) {
            LCFacadeRect area = {3, i ? 4.6f : 12, 1, i ? 4 : 7};
            LCPlate *plate = LCPhotoRecordPlate(record,area,LCPlateDefaults(5),nil);
            NSUInteger signs = 0;
            for (int j = 0; j < record.featureCount; j++) {
                LCFeatureMark mark = [record featureAtIndex:j];
                if (mark.kind != LCFeatureMarquee) continue;
                HCheck(plate.signs.length >= (signs+1)*sizeof(LCPlateSign));
                HCheckPhotoSign(((const LCPlateSign *)plate.signs.bytes)[signs++],area,mark);
            }
            HCheck(plate.signs.length == signs*sizeof(LCPlateSign));
        }
    }
}

// All detail levels must carry each whole photo across the same wall span.
// Inspect the actual triangles, including subdivisions for contact shading.
static void HCheckStreetPhotos(LCRegionalBuilding *plan, LCBuildingWall *wall) {
    NSData *data = LCStreetTiles(plan,wall);
    const LCStreetTile *tiles = data.bytes;
    NSUInteger count = data.length/sizeof(*tiles);
    float depth = LCStreetProjection(plan,wall), outer = depth;
    NSUInteger boards[LCMarqueeFinishCount] = {0};
    HCheck(count && tiles[0].area.l == 0 && tiles[count-1].area.r == wall.width);
    for (NSUInteger i = 0; i < count; i++) {
        LCStreetTile tile = tiles[i];
        HCheck(LCMeshIsStorefront(tile.slot) && tile.area.r > tile.area.l);
        HCheck(!i || tile.area.l == tiles[i-1].area.r);
        HCheck(tile.area.b == plan.street && tile.area.t == [plan floorBase:1]);
        if (tile.marquee.depth > 0) {
            HCheckStreetSign(tile);
            boards[tile.marquee.paint-LCMeshMarqueeStart]++;
            outer = fmaxf(outer,depth+tile.marquee.depth);
        }
        LCWindowBay hit;
        if (tile.window.measured) {
            HCheck(LCBuildingWallWindow(wall,LCFacadeRectCenter(tile.window.rect),plan,&hit));
            HCheck(!memcmp(&hit.rect,&tile.window.rect,sizeof(hit.rect)) && hit.depth == 0);
        }
        HCheck(!LCBuildingWallWindow(wall,LC2(LCFacadeRectCenter(tile.area).x,tile.area.t-.001f),plan,&hit));
    }
    for (NSUInteger level = 0; level < 3; level++) {
        LCMeshBatch *shell = [LCMeshBatch new], *extra = [LCMeshBatch new];
        LCWallContacts *contacts = level == 2 ? nil : [LCWallContacts new];
        LCElevation e = {.plan=plan,.wall=wall,.shell=shell,.street=extra,.upper=extra,
                         .contacts=contacts,.detail=HBuildingLevels[level]};
        LCGroundFront(e);
        LCFinishWall(e);
        LCMesh *signs = extra.mesh;
        if (level == 2 || outer == depth) HCheck(!signs);
        else {
            const HBuildingVertex *v = signs.vertices.bytes;
            // A corner replaces its metal end cap with a front strip up to the miter.
            for (int finish = 0; finish < LCMarqueeFinishCount; finish++) {
                NSData *metal = HBuildingGroup(signs, LCMeshMarqueeStart + finish).indices;
                HCheck(metal.length == boards[finish] * 4 * 6 * sizeof(uint32_t));
                const uint32_t *ids = metal.bytes;
                for (NSUInteger j = 0; j < metal.length/sizeof(*ids); j += 3) {
                    HBuildingVertex a = v[ids[j]], b = v[ids[j+1]], c = v[ids[j+2]];
                    HCheck(fabsf((b.u-a.u)*(c.v-a.v) - (b.v-a.v)*(c.u-a.u)) > 0);
                }
            }
            float extent = 0;
            for (NSUInteger j = 0; j < signs.vertices.length/sizeof(*v); j++) {
                simd_float2 delta = LC2(v[j].x,v[j].z)-wall.start;
                extent = fmaxf(extent,simd_dot(delta,LC2(wall.along.y,-wall.along.x)));
            }
            HCheck(fabsf(extent-outer)<.0001f);
        }
        LCMesh *mesh = shell.mesh;
        const HBuildingVertex *vertices = mesh.vertices.bytes;
        float area = 0;
        for (LCMeshGroup *group in mesh.groups) {
            const uint32_t *ids = group.indices.bytes;
            for (NSUInteger j = 0; j < group.indices.length/sizeof(*ids); j+=3) {
                simd_float2 p[3];
                BOOL face = YES;
                for (int k = 0; k < 3; k++) {
                    HBuildingVertex v = vertices[ids[j+k]];
                    simd_float2 delta = LC2(v.x,v.z)-wall.start;
                    float distance = simd_dot(delta,LC2(wall.along.y,-wall.along.x));
                    if (!LCMeshIsStorefront(group.slot)) {
                        HCheck(group.slot == LCBlindWallSlot(plan) && distance >= -.0001f && distance <= depth+.0001f);
                        HCheck(v.y <= plan.street || depth > 0);
                        continue;
                    }
                    BOOL front = v.nx == wall.along.y && v.nz == -wall.along.x && v.ny == 0;
                    HCheck(v.u >= -.0001f && v.u <= 1.0001f && v.v >= -.0001f && v.v <= 1.0001f);
                    if (HBuildingLevels[level] != LCBuildingDetailClose) HCheck(front && fabsf(distance-depth) < .0001f);
                    if (!front) { face = NO; continue; }
                    HCheck(fabsf(distance-depth) <= .25f);
                    p[k] = LC2(simd_dot(delta,wall.along),v.y);
                    BOOL matched = NO;
                    for (NSUInteger n = 0; n < count; n++) {
                        LCFacadeRect r = tiles[n].area;
                        if (tiles[n].slot != group.slot) continue;
                        simd_float2 uv = LC2((r.r-p[k].x)/LCFacadeRectWidth(r),(r.t-v.y)/LCFacadeRectHeight(r));
                        matched |= simd_distance(uv,LC2(v.u,v.v)) < .0001f;
                    }
                    HCheck(matched && v.u >= -.0001f && v.u <= 1.0001f && v.v >= -.0001f && v.v <= 1.0001f);
                }
                if (!LCMeshIsStorefront(group.slot) || !face) continue;
                simd_float2 a = p[1]-p[0], b = p[2]-p[0];
                float triangle = (a.y*b.x-a.x*b.y)/2;
                HCheck(triangle > 0);
                area += triangle;
            }
        }
        HCheck(fabsf(area-wall.width*([plan floorBase:1]-plan.street)) < .002f);
    }
}

static void HCheckCornerStores(void) {
    for (NSNumber *mirrored in @[@NO,@YES]) {
        BOOL reverse = mirrored.boolValue;
        LCRegionalBuilding *plan = HMarqueePlan(HMarket,reverse,9,14);
        LCBuildingWall *main = plan.walls[0], *side = plan.walls[1];
        HCheck(main.streetFront && side.streetFront && side.shops.count == 1);
        NSData *mainTiles = LCStreetTiles(plan,main), *sideTiles = LCStreetTiles(plan,side);
        const LCStreetTile *a = mainTiles.bytes, *b = sideTiles.bytes;
        NSUInteger aCount = mainTiles.length/sizeof(*a), bCount = sideTiles.length/sizeof(*b);
        HCheck(aCount && bCount > 1);
        LCStreetTile owner = a[reverse ? 0 : aCount-1], corner = b[reverse ? bCount-1 : 0];
        HCheck(owner.slot == corner.slot && owner.window.measured && corner.window.measured);
        HCheck(owner.marquee.depth > 0 && owner.marquee.print.slot == corner.marquee.print.slot);
        HCheck(owner.marquee.miter[reverse ? 0 : 1] == owner.marquee.depth);
        HCheck(corner.marquee.miter[reverse ? 1 : 0] == owner.marquee.depth);
        HCheck(owner.marquee.paint == corner.marquee.paint && owner.marquee.edgeRGB == corner.marquee.edgeRGB);
        HCheck(simd_equal(owner.marquee.print.origin,corner.marquee.print.origin));
        HCheck(!LCStreetProjection(plan,main) && !LCStreetProjection(plan,side));
        BOOL cafe = NO;
        for (NSUInteger i = 0; i < bCount; i++) {
            HCheck(!i || b[i].area.l == b[i-1].area.r);
            for (LCStorefrontPhoto *photo in LCStorefronts(@"cafe")) cafe |= photo.slot == b[i].slot;
        }
        HCheck(cafe);
        HCheckStreetPhotos(plan,main);
        HCheckStreetPhotos(plan,side);

        LCRegionalBuilding *shortLot = HMarqueePlan(HMarket,reverse,9,3.2f);
        NSData *shortSide = LCStreetTiles(shortLot,shortLot.walls[1]);
        HCheck(shortSide.length == sizeof(LCStreetTile));
        LCStreetTile only = *(const LCStreetTile *)shortSide.bytes;
        HCheck(only.slot == owner.slot && simd_equal(only.marquee.print.origin,owner.marquee.print.origin));
        HCheckStreetPhotos(shortLot,shortLot.walls[1]);
    }
    LCRegionalBuilding *plan = HMarqueePlan(HMarket,NO,8,14);
    LCBuildingWall *side = plan.walls[1];
    HCheck(side.front && !side.streetFront);
    NSData *tiles = LCStreetTiles(plan,side);
    const LCStreetTile *row = tiles.bytes;
    NSUInteger count = tiles.length/sizeof(*row), index = 0;
    while (index < count && row[index].window.measured) index++;
    HCheck(index > 0 && index + 1 < count && row[index+1].window.measured);
    LCStreetTile door = row[index];
    HCheck(door.area.l == 5 && door.area.r == 7 && !door.window.measured);
    HCheck([LCArchitectureCatalog()[@"bays"][door.slot-LCMeshBayStart()][@"kind"] isEqual:@"service"]);
}

static void HCheckBluePlateRelief(void) {
    LCRegionalBuilding *plan = HMarqueePlan(HBluePlate, NO, 2, 14);
    LCBuildingWall *wall = plan.walls[0];
    NSInteger slot = -1;
    for (LCStorefrontPhoto *photo in LCStorefronts(@"diner"))
        if ([photo.name isEqualToString:@"blueplate"]) slot = photo.slot;
    HCheck(slot >= 0);
    float base = LCStreetProjection(plan, wall);
    for (NSUInteger level = 0; level < 3; level++) {
        LCMeshBatch *shell = [LCMeshBatch new], *extra = [LCMeshBatch new];
        LCElevation e = {.plan=plan,.wall=wall,.shell=shell,.street=extra,.upper=extra,.detail=HBuildingLevels[level]};
        LCGroundFront(e);
        NSData *geometry = HBuildingVertices(shell.mesh, slot);
        HCheck(geometry.length);
        const HBuildingVertex *v = geometry.bytes;
        BOOL pane = NO, door = NO, sill = NO;
        NSUInteger reveals = 0;
        for (NSUInteger j = 0; j < geometry.length/sizeof(*v); j++) {
            float depth = base - simd_dot(LC2(v[j].x,v[j].z)-wall.start,LC2(wall.along.y,-wall.along.x));
            BOOL front = v[j].nx == wall.along.y && v[j].nz == -wall.along.x && v[j].ny == 0;
            if (!front) { reveals++; continue; }
            pane |= fabsf(depth-.12f)<.0001f;
            door |= fabsf(depth-.17f)<.0001f;
            sill |= fabsf(depth+.075f)<.0001f;
            if (level != 0) HCheck(fabsf(depth)<.0001f);
        }
        if (level == 0) HCheck(pane && door && sill && reveals >= 120);
        else HCheck(reveals == 0);
    }
}

static void HCheckStorefronts(void) {
    HCheckBluePlateRelief();
    // Keep the 84 original material IDs and the 78 generic choices in
    // exactly their historical order. New individual photographs are scoped
    // to their declared trades; generic plus shutter/service is no longer
    // intended to cover those new category-only materials.
    NSArray *bays = LCArchitectureCatalog()[@"bays"];
    NSArray *legacy = [@"market,bakery,retail,books,boutique,lobby,loading,service,diner,pharmacy,bookshop,videos,pizza,burgers,takeout,chicken,bodega,produce,deli,bread,laundromat,barber,salon,cleaners,tavern,donuts,taqueria,icecream,drugstore,newsstand,records,videoclub,hardware,tvrepair,thrift,flowers,liquor,usedbooks,exchange,pawn,volt,willow,bookloft,echo,lupo,lantern,citynews,deluxe,ruby,kite,paper,mias,happycone,sidestreet,aster,ricos,jacks,bite,freshmart,basket,copyquick,uniontap,breadbox,careplus,hollis,arcade,fulton,bennys,wexlers,blueplate,subcity,pats,soap,boxed,radio,lane,vacant,owl,cuts,lock,roller,bluebay,greenbay,rusted" componentsSeparatedByString:@","];
    HCheck(legacy.count == 84 && bays.count >= legacy.count);
    for (NSUInteger i=0; i<legacy.count; i++) {
        HCheck([bays[i][@"name"] isEqual:legacy[i]] && ![bays[i][@"tradeOnly"] boolValue]);
    }
    NSMutableIndexSet *slots = [NSMutableIndexSet indexSet];
    NSArray *generic = LCStorefronts(@"");
    HCheck(generic.count == 78);
    NSUInteger shopIndex=0;
    for (NSUInteger i=0; i<legacy.count; i++) {
        if (![bays[i][@"kind"] isEqual:@"shop"]) continue;
        HCheck(shopIndex < generic.count);
        LCStorefrontPhoto *photo = generic[shopIndex++];
        HCheck(photo.slot == LCMeshBayStart()+i && [photo.name isEqual:legacy[i]]);
    }
    HCheck(shopIndex == generic.count);
    for (NSString *kind in @[@"",@"shutter",@"service"]) {
        for (LCStorefrontPhoto *photo in LCStorefronts(kind)) {
            HCheck(photo.sourceAspect > 0 && ![slots containsIndex:photo.slot]);
            [slots addIndex:photo.slot];
        }
    }
    HCheck([slots isEqualToIndexSet:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(LCMeshBayStart(),legacy.count)]]);
    for (NSUInteger i=legacy.count;i<bays.count;i++) {
        NSDictionary *record=bays[i];
        NSInteger slot=LCMeshBayStart()+i;
        HCheck([record[@"kind"] isEqual:@"shop"] && [record[@"tradeOnly"] boolValue] && [record[@"trades"] count]>0);
        HCheck(![slots containsIndex:slot]);
        for (NSString *trade in record[@"trades"]) {
            NSUInteger matching=0;
            for (LCStorefrontPhoto *photo in LCStorefronts(trade)) if (photo.slot==slot) {
                HCheck(photo.sourceAspect>0 && [photo.name isEqual:record[@"name"]]);
                matching++;
            }
            HCheck(matching==1);
        }
        [slots addIndex:slot];
    }
    HCheck([slots isEqualToIndexSet:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(LCMeshBayStart(),LCMeshPanelStart()-LCMeshBayStart())]]);
    for (NSUInteger example = HCinema; example <= HMarket; example++) {
        LCRegionalBuilding *plan = HMarqueePlan(example,example == HDeli,2,14);
        HCheckStreetPhotos(plan,plan.walls[0]);
        LCBuildingWall *side = plan.walls[1];
        HCheck(!side.streetFront);
        NSData *ground = LCStreetTiles(plan,side);
        const LCStreetTile *row = ground.bytes;
        NSUInteger count = ground.length/sizeof(*row);
        HCheck(count && row[0].window.measured && row[count-1].window.measured);
        HCheck(row[0].area.l == 0 && row[count-1].area.r == side.width);
        for (NSUInteger j=0;j<count;j++) HCheck(row[j].slot != LCMeshEntrance);
        NSRange floors = [side exposure:plan floor:1];
        NSUInteger windows = 0;
        for (LCPhotoTile *tile in LCPhotoElevationTiles(plan,side.runs.firstObject,floors)) {
            LCPlate *plate = LCPhotoElevationPlate(tile,LCBuildingDetailClose);
            const LCPlateOpening *openings = plate.openings.bytes;
            for (NSUInteger j = 0; j < plate.openings.length/sizeof(*openings); j++) {
                LCWindowBay hit;
                LCFacadeRect box = openings[j].bay.rect;
                HCheck(LCBuildingWallWindow(side,LCFacadeRectCenter(box),plan,&hit));
                HCheck([LCFacadeRectKey(box) isEqual:LCFacadeRectKey(hit.rect)]);
                windows++;
            }
        }
        HCheck(windows > 0);
        LCWindowBay hit;
        // The middle of an unassigned return is no longer a fabricated door.
        HCheck(LCBuildingWallWindow(side,LCFacadeRectCenter(row[count/2].window.rect),plan,&hit));
        for (NSUInteger i = 0; i < 3; i++) {
            LCBuildingOutput *geometry = LCBuildingGenerateAtDetail(@[plan],HBuildingLevels[i]);
            HCheck(!geometry.street);
            HCheck(HBuildingGroup(geometry.shell,row[0].slot));
            const HBuildingVertex *vertices = geometry.shell.vertices.bytes;
            BOOL sidePhoto = NO;
            for (LCMeshGroup *group in geometry.shell.groups) {
                if (!LCMeshIsElevation(group.slot) && !LCMeshIsStorefront(group.slot)) continue;
                const uint32_t *ids = group.indices.bytes;
                for (NSUInteger j = 0; j < group.indices.length/sizeof(*ids); j++) {
                    HBuildingVertex v = vertices[ids[j]];
                    if (fabsf(v.nx) < .99f) continue;
                    if (LCMeshIsStorefront(group.slot) && HBuildingLevels[i] == LCBuildingDetailClose) {
                        // Side-facing reveals of a main street photo are not
                        // photos assigned to this non-street return.
                        HCheck(fabsf(simd_dot(LC2(v.x,v.z)-side.start,LC2(side.along.y,-side.along.x))) > .0001f);
                        continue;
                    }
                    HCheck(LCMeshIsElevation(group.slot) && v.y >= [plan floorBase:1]);
                    sidePhoto = YES;
                }
            }
            HCheck(sidePhoto);
        }
    }
    LCRegionalBuilding *narrow = HMarqueePlan(HMarket,NO,2,2.3f);
    NSData *ground = LCStreetTiles(narrow,narrow.walls[1]);
    const LCStreetTile *row = ground.bytes;
    HCheck(ground.length == sizeof(*row) && row[0].window.measured && row[0].area.r == narrow.walls[1].width);
    LCWindowBay hit;
    HCheck(LCBuildingWallWindow(narrow.walls[1],LCFacadeRectCenter(row[0].window.rect),narrow,&hit));
    LCMesh *shell = LCBuildingGenerateAtDetail(@[narrow],LCBuildingDetailClose).shell;
    NSData *cap = HBuildingVertices(shell,LCMeshGuardCap);
    const HBuildingVertex *v = cap.bytes;
    BOOL frontEdge = NO, sideEdge = NO;
    for (NSUInteger j = 0; j < cap.length/sizeof(*v); j++) {
        if (v[j].x <= narrow.walls[0].width || v[j].z >= 0 || v[j].y != narrow.high.y) continue;
        HCheck(fabsf(v[j].x - narrow.walls[0].width + v[j].z) < .001f);
        frontEdge |= v[j].nz == -1;
        sideEdge |= v[j].nx == 1;
    }
    HCheck(frontEdge && sideEdge);
    for (NSNumber *sign in @[@-1,@10,@16,@79]) {
        LCRegionalBuilding *plan = HStreetPrintPlan(40,sign.intValue,40,NO);
        HCheckStreetPhotos(plan,plan.walls.firstObject);
        for (NSUInteger i = 0; i < 3; i++) {
            LCBuildingOutput *output = LCBuildingGenerateAtDetail(@[plan],HBuildingLevels[i]);
            HCheck(!output.street);
            if (i == 2) HCheck(!output.upper);
        }
    }
    for (NSNumber *style in @[@(LCBuildingStyleModern),@(LCBuildingStyleOffice)]) {
        LCRegionalBuilding *block = HWallPlan(style.integerValue,LCBuildingUseEnclosed,6,42,0,45,0);
        LCBuildingWall *front = block.walls.firstObject;
        HCheck(LCStreetProjection(block,front)>0);
        NSData *data = LCStreetTiles(block,front);
        const LCStreetTile *tiles = data.bytes;
        NSMutableIndexSet *photos = [NSMutableIndexSet indexSet];
        NSUInteger signs = 0;
        for (NSUInteger i=0; i<data.length/sizeof(*tiles); i++) {
            [photos addIndex:tiles[i].slot];
            signs += tiles[i].marquee.depth > 0;
        }
        HCheck(photos.count>=4 && signs>=2);
        HCheckStreetPhotos(block,front);
    }
    LCRegionalBuilding *closed = HStreetPrintPlan(40,10,0,YES);
    HCheck(!LCStreetProjection(closed,closed.walls.firstObject));
    HCheckStreetPhotos(closed,closed.walls.firstObject);
    for (NSNumber *layout in @[@30,@32,@(LCBuildingOpeningShopShutter)]) {
        __attribute__((objc_precise_lifetime)) NSArray *row = @[@3,@12,layout];
        LCRegionalBuilding *plan = HConfiguredWallPlan(LCBuildingStyleModern,LCBuildingUseRetail,2,4,0,12,0,
            (HWallPlanOptions){.row=row});
        HCheckStreetPhotos(plan,plan.walls.firstObject);
        NSData *data = LCStreetTiles(plan,plan.walls.firstObject);
        const LCStreetTile *tiles = data.bytes;
        LCStreetTile door = tiles[data.length/sizeof(*tiles)-1];
        NSDictionary *record = LCArchitectureCatalog()[@"bays"][door.slot-LCMeshBayStart()];
        HCheck([record[@"kind"] isEqual:layout.intValue == 30 ? @"service" : @"shutter"]);
        HCheck(!door.window.measured);
    }
    // Fresh surveys have no fabricated openings on unmarked walls.
    __attribute__((objc_precise_lifetime)) NSArray *empty = @[];
    for (NSNumber *width in @[@3.5,@11,@41]) {
        LCRegionalBuilding *plan = HConfiguredWallPlan(LCBuildingStyleHistoric,LCBuildingUseRetail,3,7,0,width.floatValue,0,
            (HWallPlanOptions){.unnamedTenants = width.floatValue > 10 ? 3 : 1, .row=empty});
        HCheck(plan.walls.firstObject.front.openings.count == 0);
        HCheckStreetPhotos(plan,plan.walls.firstObject);
    }
}

static void HCheckWallProfiles(void) {
    for (int profile = 1; profile <= 2; profile++) {
        HWallPlanOptions options = {.profile = profile};
        LCRegionalBuilding *surveyed = HConfiguredWallPlan(LCBuildingStyleOffice, LCBuildingUseEnclosed, 2, 1, 0, 12, 0, options);
        options.blank = YES;
        LCRegionalBuilding *blank = HConfiguredWallPlan(LCBuildingStyleOffice, LCBuildingUseEnclosed, 2, 1, 0, 12, 0, options);
        NSInteger photo = HWallTiles(surveyed, NSMakeRange(1,1)).firstObject.source.slot;
        NSInteger finish = LCBlindWallSlot(blank);
        if (profile == 1) {
            HCheck(finish >= LCMeshPanelStart() && finish < LCMeshMaterialCount());
            NSArray<NSDictionary *> *panels = LCArchitectureCatalog()[@"panels"];
            HCheck([panels[finish-LCMeshPanelStart()][@"finish"] isEqual:@"metal"]);
        } else HCheck(finish == LCMeshBrick);
        HCheck(LCBlindWallSlot(surveyed) == finish);
        for (NSUInteger i = 0; i < 3; i++) {
            LCBuildingOutput *geometry = LCBuildingGenerateAtDetail(@[surveyed], HBuildingLevels[i]);
            HCheck(HBuildingGroup(geometry.shell, photo) != nil);
            HCheck((HBuildingGroup(geometry.upper, photo) != nil) == (i == 0));
            LCMesh *blind = LCBuildingGenerateAtDetail(@[blank], HBuildingLevels[i]).shell;
            NSData *mesh = HBuildingVertices(blind, finish);
            const HBuildingVertex *p = mesh.bytes;
            float low = INFINITY, high = -INFINITY;
            for (NSUInteger j = 0; j < mesh.length/sizeof(*p); j++) {
                HCheck(fabsf(p[j].u-p[j].x) < 0.001f && fabsf(p[j].v+p[j].y-blank.top) < 0.001f);
                low = fminf(low,p[j].u); high = fmaxf(high,p[j].u);
            }
            HCheck(low == 0 && high == 12);
            for (LCMeshGroup *group in blind.groups) {
                HCheck(!LCMeshIsStorefront(group.slot) && !LCMeshIsFittedFacade(group.slot) &&
                       !LCMeshIsElevation(group.slot) && group.slot != 14);
            }
        }
    }
}

static void HCheckAuthoredAddress(void) {
    // A real entry crosses the boundary between two tenant photo intervals.
    LCRegionalBuilding *mixed = HConfiguredWallPlan(LCBuildingStyleStucco,LCBuildingUseRetail,4,17,0,6,0,
        (HWallPlanOptions){.opening=17,.openingWidth=1.8f,.unnamedTenants=2});
    LCBuildingWall *front = mixed.walls.firstObject;
    NSData *straddle = LCStreetTiles(mixed,front);
    const LCStreetTile *pieces = straddle.bytes;
    NSUInteger entries = 0;
    for (NSUInteger i=0;i<straddle.length/sizeof(*pieces);i++) {
        if (pieces[i].slot == LCMeshEntrance) {
            entries++;
            HCheck(fabsf(pieces[i].area.l-2)<.001f && fabsf(pieces[i].area.r-3.8f)<.001f);
        }
        if (i) HCheck(pieces[i-1].area.r<=pieces[i].area.l+.001f);
    }
    HCheck(entries==1);
    for (NSNumber *use in @[@(LCBuildingUseApartments),@(LCBuildingUseEnclosed),@(LCBuildingUseRetail)]) {
        LCRegionalBuilding *plan = HConfiguredWallPlan(LCBuildingStyleStucco,use.integerValue,4,17,0,15,0,
            (HWallPlanOptions){.opening=17,.openingWidth=1.1f});
        LCBuildingWall *wall = plan.walls.firstObject;
        LCBuildingOpening *opening = wall.front.openings.firstObject;
        const NSData *data = LCStreetTiles(plan,wall);
        const LCStreetTile *tiles = data.bytes;
        NSUInteger doors=0, windows=0;
        for (NSUInteger i=0;i<data.length/sizeof(*tiles);i++) {
            LCStreetTile tile=tiles[i];
            if (tile.slot == LCMeshEntrance) {
                doors++;
                HCheck(fabsf(tile.area.l-opening.left)<.001f && fabsf(tile.area.r-opening.right)<.001f);
                HCheck(fabsf(tile.area.b-opening.sill)<.001f && fabsf(tile.area.t-wall.front.lintel)<.001f);
            }
            windows += tile.window.measured;
        }
        HCheck(doors==1 && windows && LCStreetProjection(plan,wall)==0);
        for (NSUInteger level=0;level<3;level++) {
            LCBuildingOutput *geometry=LCBuildingGenerateAtDetail(@[plan],HBuildingLevels[level]);
            HCheck(HBuildingGroup(geometry.shell,LCMeshEntrance));
        }
    }
}

static void HCheckWallContacts(void) {
    LCBuildingOutput *empty = LCBuildingGenerateAtDetail(@[], LCBuildingDetailClose);
    HCheck(!empty.shell && !empty.upper && !empty.street);
    LCRegionalBuilding *example = HWallPlan(LCBuildingStyleOffice, LCBuildingUseEnclosed, 2, 1, 0, 12, 0);
    LCRegionalBuilding *tall = HWallPlan(LCBuildingStyleOffice, LCBuildingUseEnclosed, 2, 1, 255, 12, 0);
    LCRegionalBuilding *shop = HWallPlan(LCBuildingStyleTenement, LCBuildingUseRetail, 5, 1, 128, 12, 0);
    HCheck(tall.streetHeight > shop.streetHeight && shop.streetHeight > example.streetHeight);
    for (LCRegionalBuilding *plan in @[tall,shop]) {
        HCheckBuildingPlate(plan, NO);
        float first = [plan floorBase:1];
        HCheck(plan.storey >= 2.69f && fabsf(first+(plan.floors-1)*plan.storey-plan.top) < 0.001f);
        HCheck([plan floorIndexAt:first-0.01f] == 0 && [plan floorIndexAt:first] == 1);
        NSArray<LCPhotoTile *> *tiles = LCPhotoElevationTiles(plan, plan.walls.firstObject.runs.firstObject,
                                                           NSMakeRange(1,plan.floors-1));
        HCheck(tiles.count > 0);
        NSInteger slot = tiles.firstObject.source.slot;
        for (NSUInteger i = 0; i < 3; i++) {
            LCMesh *shell = LCBuildingGenerateAtDetail(@[plan], HBuildingLevels[i]).shell;
            NSData *stream = HBuildingVertices(shell, slot);
            const HBuildingVertex *vertices = stream.bytes;
            float bottom = INFINITY, top = -INFINITY;
            for (NSUInteger j = 0; j < stream.length / sizeof(*vertices); j++) {
                bottom = fminf(bottom, vertices[j].y);
                top = fmaxf(top, vertices[j].y);
            }
            HCheck(bottom == first && top == plan.top);
        }
    }
    LCBuildingOutput *mixed = LCBuildingGenerate(@[example,example], @[@(LCBuildingDetailClose),@(LCBuildingDetailSkyline)], @{}, @[]);
    LCBuildingOutput *near = LCBuildingGenerateAtDetail(@[example], LCBuildingDetailClose);
    LCBuildingOutput *far = LCBuildingGenerateAtDetail(@[example], LCBuildingDetailSkyline);
    HCheckCombinedMesh(mixed.shell, near.shell, far.shell);
    HCheckCombinedMesh(mixed.upper, near.upper, far.upper);
    HCheckCombinedMesh(mixed.street, near.street, far.street);
    HCheckCombinedMesh(mixed.balconies, near.balconies, far.balconies);

    LCRegionalBuilding *plan = HWallPlan(LCBuildingStyleStucco, LCBuildingUseEnclosed, 2, 1, 0, 12, 0);
    HCheckBuildingPlate(plan, NO);
    HCheckBuildingPlate(HWallPlan(LCBuildingStyleModern, LCBuildingUseHotel, 2, 1, 0, 12, 0), NO);
    for (NSUInteger i = 0; i < 3; i++) {
        LCMesh *mesh = LCBuildingGenerateAtDetail(@[plan], HBuildingLevels[i]).shell;
        HCheck(HWallVisibility(mesh, plan, (simd_float2){3,7.8f}) > 0.95f);
        HCheck(HWallVisibility(mesh, plan, (simd_float2){3,1.65f}) > 0.95f);
        if (!i) {
            NSData *tiles = LCStreetTiles(plan,plan.walls.firstObject);
            LCPlateSign sign = ((const LCStreetTile *)tiles.bytes)[0].marquee;
            HCheck(sign.depth > 0);
            HCheck(HWallVisibility(mesh, plan, LC2(LCFacadeRectCenter(sign.rect).x,sign.rect.b-.02f)) < .95f);
            HCheck(HWallVisibility(mesh, plan, (simd_float2){9,1.65f}) > 0.95f);
            HCheck(HWallVisibility(mesh, plan, (simd_float2){9,0.05f}) < 0.75f);
            HCheck(HWallVisibility(mesh, plan, (simd_float2){9,0.85f}) > 0.95f);
        }
    }
}

static NSSet<NSNumber *> *HElevationSlots(LCMesh *mesh) {
    NSMutableSet<NSNumber *> *slots = [NSMutableSet set];
    for (LCMeshGroup *group in mesh.groups) if (LCMeshIsElevation(group.slot)) [slots addObject:@(group.slot)];
    return slots;
}

static NSUInteger HBuildingIndexBytes(LCMesh *mesh) {
    NSUInteger bytes = 0;
    for (LCMeshGroup *group in mesh.groups) bytes += group.indices.length;
    return bytes;
}

void HCheckGeometry(void) {
    HCheck(!LCBuildingUseValid(5) && LCBuildingUseValid(6) && LCBuildingUseHotel == 6);
    HCheckWallContacts();
    HCheckAuthoredAddress();
    HCheckPhotoElevations();
    HCheckFlatPhotoCuts();
    HCheckFacingRoofs();
    HCheckMuralPolicies();
    HCheckRoofFittings();
    HCheckWallProfiles();
    HCheckFacadeSelection();
    HCheckPhotoMappings();
    HCheckStorefronts();
    HCheckCornerStores();
    // Reversing direction around a turn keeps the same geometry.
    const float approach[] = {250,140,60,48,60,95,170,210};
    const LCBuildingDetail expected[] = {LCBuildingDetailSkyline, LCBuildingDetailFlat, LCBuildingDetailFlat,
        LCBuildingDetailClose, LCBuildingDetailClose, LCBuildingDetailFlat, LCBuildingDetailFlat, LCBuildingDetailSkyline};
    LCBuildingDetail detail = LCBuildingDetailSkyline;
    for (NSUInteger i = 0; i < sizeof(approach)/sizeof(*approach); i++) {
        detail = LCBuildingDetailLevel(detail, approach[i]);
        HCheck(detail == expected[i]);
    }
    puts("PASS: wall contacts, whole street photographs and detail transitions.");
}

static BOOL HStreetCroppedPhoto(LCStreetTile tile) {
    return LCMeshIsStorefront(tile.slot) && (fabsf(tile.uvSize.x+1)>.0001f || fabsf(tile.uvSize.y-1)>.0001f);
}

static BOOL HStreetDoorTile(LCStreetTile tile,LCRegionalBuilding *plan,LCBuildingWall *wall,LCBuildingOpening *entry) {
    BOOL cropped = HStreetCroppedPhoto(tile) && plan.floors==1 && plan.use==LCBuildingUseRetail &&
                   !tile.window.measured && !tile.marquee.depth && fabsf(tile.area.t-wall.front.lintel)<.001f;
    return (tile.slot==LCMeshEntrance || cropped) && fabsf(tile.area.l-entry.left)<.001f &&
           fabsf(tile.area.r-entry.right)<.001f && fabsf(tile.area.b-entry.sill)<.001f;
}

static void HCheckVillaMeshes(LCCityMap *map) {
    NSUInteger family[3]={},total[3]={},peak[3]={},houses=0;
    HCheck(LCMeshCleanPlaster()==LCMeshWeatheredPlaster()+1 && LCMeshPlasterTrim()==LCMeshCleanPlaster()+1 && LCMeshElevationStart()==LCMeshPlasterTrim()+1);
    for(NSInteger tile=0;tile<LCSurveyGridCount(map.grid);tile++) @autoreleasepool {
        for(LCRegionalBuilding *plan in [map.architecture plansForKey:tile error:NULL]) {
            if(plan.use!=LCBuildingUseVilla)continue;
            houses++;family[LCHouseVillaFamily(plan)]++;
            NSInteger finish=LCHouseWallSlot(plan);
            HCheck(finish==LCMeshCleanPlaster() || (finish>=LCMeshPanelStart() && finish<LCMeshWeatheredPlaster()));
            for(int detail=0;detail<3;detail++) {
                LCBuildingOutput *mesh=LCBuildingGenerateAtDetail(@[plan],(LCBuildingDetail)detail);
                LCMesh *parts[]={mesh.shell,mesh.upper,mesh.street,mesh.balconies};NSUInteger triangles=0;BOOL hasFinish=NO;
                for(int part=0;part<4;part++)for(LCMeshGroup *group in parts[part].groups) {
                    HCheck(group.slot>=0 && group.slot<LCMeshMaterialCount() && group.indices.length%12==0);
                    hasFinish|=group.slot==finish;triangles+=group.indices.length/12;
                }
                HCheck(hasFinish && triangles>0);
                peak[detail]=MAX(peak[detail],triangles);total[detail]+=triangles;
            }
        }
    }
    HCheck(houses>=100 && family[0]>10 && family[1]>10 && family[2]>10);
    HCheck(peak[0]<1000 && peak[1]<2500 && peak[2]<5000);
    printf("PASS: %lu actual villas, three consistent families %lu/%lu/%lu; skyline/flat/close tris %lu/%lu/%lu, per-home peaks %lu/%lu/%lu.\n",(unsigned long)houses,(unsigned long)family[0],(unsigned long)family[1],(unsigned long)family[2],(unsigned long)total[0],(unsigned long)total[1],(unsigned long)total[2],(unsigned long)peak[0],(unsigned long)peak[1],(unsigned long)peak[2]);
}

static float HLandmarkSurfaceArea(LCMesh *mesh, NSInteger slot) {
    NSData *vertices=HBuildingVertices(mesh,slot);
    const HBuildingVertex *v=vertices.bytes;
    HCheck(vertices.length%(3*sizeof(*v))==0);
    float area=0;
    for(NSUInteger i=0;i<vertices.length/sizeof(*v);i+=3) {
        simd_float3 a={v[i].x,v[i].y,v[i].z},b={v[i+1].x,v[i+1].y,v[i+1].z},c={v[i+2].x,v[i+2].y,v[i+2].z};
        area+=.5f*simd_length(simd_cross(b-a,c-a));
    }
    return area;
}

// Check the actual cooked landmark records at every native detail level,
// including the new fixed church glazing and existing measured photo windows.
static BOOL HLandmarkMesh(LCRegionalBuilding *plan, float *crest) {
    BOOL upper=NO;
    float clockTrim[3]={0};
    NSUInteger gothicTriangles[3]={0};
    for (NSUInteger i=0;i<sizeof(HBuildingLevels)/sizeof(*HBuildingLevels);i++) {
        @autoreleasepool {
            LCBuildingOutput *geometry=LCBuildingGenerateAtDetail(@[plan],HBuildingLevels[i]);
            NSInteger finish=LCBlindWallSlot(plan);
            HCheck(geometry.shell);
            if(!HBuildingGroup(geometry.shell,finish)) {
                // Sub-four-metre complete photographic lantern panels have
                // no reserved blind corner strips by the authored margin
                // policy. Each actual full-width measured run must instead
                // produce its own calibrated visible finish, at every LOD.
                // This is not an allowance for missing solid/civic geometry.
                HCheck(LCBuildingLandmarkMargins(plan.style) && !LCBuildingLandmarkSolid(plan.style) && plan.floors==1);
                for(LCBuildingWall *wall in plan.walls) {
                    HCheck(wall.width<4.f && !wall.front && wall.runs.count==1);
                    LCBuildingRun *run=wall.runs.firstObject;
                    HCheck(run.count && fabsf(run.left)<.003f && fabsf(run.right-wall.width)<.003f);
                    NSRange range=[wall exposure:plan floor:0];HCheck(range.location==0 && range.length==1);
                    NSArray<LCPhotoTile *> *tiles=LCPhotoElevationTiles(plan,run,range);HCheck(tiles.count);
                    for(LCPhotoTile *tile in tiles) {
                        NSInteger slot=tile.masonry?tile.source.masonrySlot:tile.source.slot;
                        HCheck(LCMeshIsElevation(tile.source.slot));
                        HCheck(HBuildingGroup(geometry.shell,slot).indices.length || HBuildingGroup(geometry.upper,slot).indices.length);
                    }
                }
            }
            // Fixed civic/industrial/harbour components intentionally
            // have no fictional opening/premise in their raised volume.
            if(LCBuildingLandmarkSolid(plan.style)) {
                for(LCBuildingWall *wall in plan.walls) HCheck(!wall.front && !wall.runs.count);
                HCheck(!geometry.street || !geometry.street.groups.count);
                HCheck(!geometry.upper || !geometry.upper.groups.count);
                if(plan.style==LCBuildingStyleCivicClock) {
                    HCheck(HBuildingGroup(geometry.shell,LCMeshLandmarkClock()).indices.length==plan.walls.count*6*sizeof(uint32_t));
                    clockTrim[HBuildingLevels[i]]=HLandmarkSurfaceArea(geometry.shell,LCMeshPlasterTrim());
                }
                if(plan.style==LCBuildingStyleMaritimeLantern) {
                    HCheck(HBuildingGroup(geometry.shell,5).indices.length==plan.walls.count*3*6*sizeof(uint32_t));
                    float glass=0;
                    for(LCBuildingWall *wall in plan.walls) {
                        // Two 25 mm jamb lips and two 70 mm solid mullions.
                        glass+=(wall.width-2*fminf(.20f,wall.width*.16f)-.19f)*(wall.top-wall.base)*.63f;
                    }
                    HCheck(fabsf(HLandmarkSurfaceArea(geometry.shell,5)-glass)<.01f);
                }
            }
            const HBuildingVertex *v=geometry.shell.vertices.bytes;
            NSUInteger n=geometry.shell.vertices.length/sizeof(*v);
            HCheck(n>0);
            float high=-INFINITY;
            for(NSUInteger j=0;j<n;j++) {
                HCheck(isfinite(v[j].x) && isfinite(v[j].y) && isfinite(v[j].z) &&
                       isfinite(v[j].nx) && isfinite(v[j].ny) && isfinite(v[j].nz) &&
                       isfinite(v[j].u) && isfinite(v[j].v));
                high=fmaxf(high,v[j].y);
            }
            HCheck(high>=plan.top-.02f);
            *crest=fmaxf(*crest,high);
            if(plan.style==LCBuildingStyleGothic) {
                for(LCMeshGroup *group in geometry.shell.groups)
                    gothicTriangles[HBuildingLevels[i]]+=group.indices.length/(3*sizeof(uint32_t));
                for(LCBuildingWall *wall in plan.walls) if(wall.front.openings.count) {
                    NSData *wood=HBuildingVertices(geometry.shell,LCMeshWoodWalk);
                    HCheck(wood.length);
                    const HBuildingVertex *door=wood.bytes;
                    simd_float2 inward={-wall.along.y,wall.along.x};
                    for(LCBuildingOpening *opening in wall.front.openings) {
                        // The fitted Gothic oak is recessed 20 cm. Check both separate
                        // leaves against the surveyed opening, not against the removed
                        // single 10 cm panel or the metal/stone trim in front of it.
                        const float center=(opening.left+opening.right)*.5f;
                        const float half=(opening.right-opening.left)*.5f;
                        const float seam=fminf(.018f,half*.025f);
                        float low[2]={INFINITY,INFINITY},high[2]={-INFINITY,-INFINITY};
                        float sill[2]={INFINITY,INFINITY},lintel[2]={-INFINITY,-INFINITY};
                        NSUInteger vertices[2]={0,0};
                        for(NSUInteger j=0;j<wood.length/sizeof(*door);j++) {
                            simd_float2 delta=LC2(door[j].x,door[j].z)-wall.start;
                            float x=simd_dot(delta,wall.along),depth=simd_dot(delta,inward);
                            if(fabsf(depth-.20f)>.025f || x<opening.left-.025f || x>opening.right+.025f)continue;
                            unsigned side=x>center;
                            low[side]=fminf(low[side],x);high[side]=fmaxf(high[side],x);
                            sill[side]=fminf(sill[side],door[j].y);lintel[side]=fmaxf(lintel[side],door[j].y);
                            vertices[side]++;
                        }
                        HCheck(vertices[0]==6 && vertices[1]==6);
                        HCheck(fabsf(low[0]-opening.left)<.025f && fabsf(high[1]-opening.right)<.025f);
                        HCheck(fabsf(high[0]-(center-seam*.5f))<.003f && fabsf(low[1]-(center+seam*.5f))<.003f);
                        for(unsigned side=0;side<2;side++) {
                            HCheck(fabsf((high[side]-low[side])-(half-seam*.5f))<.025f);
                            HCheck(fabsf(sill[side]-fmaxf(wall.base,opening.sill))<.025f &&
                                   fabsf(lintel[side]-wall.front.lintel)<.025f);
                        }
                    }
                    // No generic photo storefront was emitted on the church.
                    HCheck(!geometry.street || geometry.street.groups.count==0);
                }
                NSData *glass=HBuildingVertices(geometry.shell,LCMeshLandmarkStainedGlass());
                const HBuildingVertex *g=glass.bytes;
                NSUInteger count=glass.length/sizeof(*g);
                HCheck(count>=6 && count%3==0);
                // Actual indexed geometry, not a painted masonry arch. Each
                // recessed glazing triangle has finite area/facing.
                for(NSUInteger j=0;j<count;j+=3) {
                    simd_float3 a={g[j].x,g[j].y,g[j].z},b={g[j+1].x,g[j+1].y,g[j+1].z},c={g[j+2].x,g[j+2].y,g[j+2].z};
                    simd_float3 normal={g[j].nx,g[j].ny,g[j].nz};
                    HCheck(simd_length(simd_cross(b-a,c-a))>1.e-6f && simd_dot(simd_cross(b-a,c-a),normal)>0);
                    upper |= g[j].y>[plan floorBase:1]+.05f;
                }
            }
        }
    }
    if(LCBuildingLandmarkMargins(plan.style)) for(LCBuildingWall *wall in plan.walls) {
        for(LCBuildingRun *run in wall.runs) if(run.count && wall.width>=4.f) {
            float margin=(plan.style==LCBuildingStyleGrandHotel||plan.style==LCBuildingStyleSeasideHotel)?.48f:.36f;
            HCheck(fabsf(run.left-margin)<.003f && fabsf(run.right-(wall.width-margin))<.003f);
        }
    }
    HCheck(LCRoofEquipmentPlan(plan).length==0);
    if(plan.style==LCBuildingStyleGothic) {
        HCheck(gothicTriangles[LCBuildingDetailSkyline]*4 <= gothicTriangles[LCBuildingDetailFlat]*3);
        HCheck(gothicTriangles[LCBuildingDetailFlat] <= gothicTriangles[LCBuildingDetailClose]);
    }
    if(plan.style==LCBuildingStyleCivicClock) {
        HCheck(clockTrim[LCBuildingDetailSkyline]>0);
        HCheck(clockTrim[LCBuildingDetailFlat]>clockTrim[LCBuildingDetailSkyline]);
        HCheck(fabsf(clockTrim[LCBuildingDetailClose]-clockTrim[LCBuildingDetailFlat])<.01f);
    }
    return upper;
}

void HCheckBuildings(void) {
    LCCityMap *map = HTestCity();
    HWorld *world = HTestWorld();
    HCheck(map.elevatedRail != nil && [world clear:world.player.position radius:0.38f]);
    HCheck(world.npcs.count > 0 && world.cars.count > 0 && map.parkingCount > 100);
    BOOL crossing = NO;
    for (NSInteger i = 0; i < map.walkCount; i++) crossing |= [map crossing:i] != nil;
    HCheck(map.hasSignals && crossing);
    NSUInteger shops = 0, boards = 0, thin = 0, corners = 0;
    NSUInteger legacyShops=0, legacyBoards=0, expectedBoards=0, pavilionFaces=0, pavilionBoards=0;
    NSArray *bays=LCArchitectureCatalog()[@"bays"];
    NSUInteger addresses = 0, doorless = 0, topless = 0;
    enum { LandmarkKinds=LCBuildingStyleCivicClock-LCBuildingStyleArtDeco+1 };
    NSUInteger terraceLanterns=0;
    NSUInteger landmarkCounts[LandmarkKinds]={0};float landmarkCrests[LandmarkKinds];
    for (NSUInteger i=0;i<LandmarkKinds;i++) landmarkCrests[i]=-INFINITY;
    for (NSInteger key = 0; key < LCSurveyGridCount(map.grid); key++) {
        NSArray *plans = [map.architecture plansForKey:key error:NULL];
        HCheck(plans);
        for (LCRegionalBuilding *plan in plans) {
            // Every authored address must have a real visible door and, for
            // multi-storey buildings, an exposed last course of windows.
            BOOL authored = NO, matched = NO, upper = plan.floors == 1;
            if(plan.style>=LCBuildingStyleArtDeco) {
                NSUInteger kind=plan.style-LCBuildingStyleArtDeco;
                HCheck(kind<LandmarkKinds);landmarkCounts[kind]++;
                upper |= HLandmarkMesh(plan,&landmarkCrests[kind]);
                if (plan.style==LCBuildingStyleModernGlass && plan.roofDetails.vertices.length &&
                    fabsf(plan.low.x-665.f)<.01f && fabsf(plan.low.z-158.f)<.01f) {
                    terraceLanterns++;
                    HCheck(plan.floors==1 && plan.roofDetails.finish==LCBuildingRoofZinc);
                    HCheck(fabsf(plan.bottom-53.4512f)<.01f && fabsf(plan.high.y-61.2512f)<.01f);
                    for (LCBuildingWall *wall in plan.walls) HCheck(!wall.front);
                    const vector_float3 *roof=plan.roofDetails.vertices.bytes;
                    NSUInteger count=plan.roofDetails.vertices.length/sizeof(*roof), ridge=0, eave=0;
                    for (NSUInteger i=0;i<count;i++) {
                        if (fabsf(roof[i].y-4.7f)<.01f) {
                            HCheck(fabsf(roof[i].x-670.5f)<.01f);
                            ridge++;
                        }
                        if (fabsf(roof[i].y)<.01f) eave++;
                    }
                    HCheck(ridge>=2 && eave>=4);
                }
            }
            for (LCBuildingWall *wall in plan.walls) {
                for (LCBuildingOpening *entry in wall.front.openings) {
                    if (entry.layout < 13 || entry.layout == LCBuildingOpeningShutter ||
                        entry.layout == LCBuildingOpeningOpenPassage || entry.layout == LCBuildingOpeningService) continue;
                    authored = YES;
                    NSData *row = LCStreetTiles(plan,wall);
                    const LCStreetTile *tiles = row.bytes;
                    for (NSUInteger i=0;i<row.length/sizeof(*tiles);i++) {
                        LCStreetTile tile=tiles[i];
                        matched |= HStreetDoorTile(tile,plan,wall,entry);
                    }
                }
                if (upper || !wall.runs.count) continue;
                NSRange range = [wall exposure:plan floor:plan.floors-1];
                if (range.location == NSNotFound) continue;
                for (LCBuildingRun *run in wall.runs) if (run.count) {
                    for (LCPhotoTile *tile in LCPhotoElevationTiles(plan,run,range)) {
                        if (fabsf(tile.area.t-plan.top)<.001f && LCPhotoElevationPlate(tile,LCBuildingDetailClose).openings.length) {
                            upper = YES;
                            break;
                        }
                    }
                }
            }
            if (authored) { addresses++; doorless += !matched; topless += !upper; }
        }
        for (LCRegionalBuilding *plan in plans) for (LCBuildingWall *wall in plan.walls) {
            if (!wall.streetFront || ![wall hasBase:plan] || plan.style == LCBuildingStyleFactory) continue;
            NSData *data = LCStreetTiles(plan, wall);
            const LCStreetTile *tiles = data.bytes;
            NSUInteger tileCount=data.length/sizeof(*tiles), cropped=0, signs=0, doors=0;
            for (NSUInteger i = 0; i < tileCount; i++) {
                LCStreetTile tile = tiles[i];
                if (HStreetCroppedPhoto(tile)) {
                    HCheck(plan.floors==1 && plan.use==LCBuildingUseRetail && wall.front.openings.count==1);
                    cropped++;
                    NSDictionary *record=bays[tile.slot-LCMeshBayStart()];
                    float source=[record[@"aspect"] floatValue]*fabsf(tile.uvSize.x)/tile.uvSize.y;
                    float target=LCFacadeRectWidth(tile.area)/LCFacadeRectHeight(tile.area);
                    HCheck(source>0 && fabsf(target/source-1)<.01f);
                    HCheck(tile.uvOrigin.x+tile.uvSize.x>=-.001f && tile.uvOrigin.x<=1.001f &&
                           tile.uvOrigin.y>=-.001f && tile.uvOrigin.y+tile.uvSize.y<=1.001f);
                    if (tile.marquee.depth>0) {
                        HCheck(!tile.window.measured && tile.area.b>=wall.front.lintel && tile.marquee.print.slot==tile.slot);
                        signs++;
                    }
                    doors+=HStreetDoorTile(tile,plan,wall,wall.front.openings.firstObject);
                    for(NSUInteger j=0;j<i;j++) {
                        LCFacadeRect a=tiles[j].area,b=tile.area;
                        HCheck(fminf(a.r,b.r)<=fmaxf(a.l,b.l)+.001f || fminf(a.t,b.t)<=fmaxf(a.b,b.b)+.001f);
                    }
                    continue;
                }
                if (!tile.window.measured || !LCMeshIsStorefront(tile.slot)) continue;
                HCheckStreetSign(tile);
                NSDictionary *record=bays[tile.slot-LCMeshBayStart()];
                BOOL expects=NO;
                for(NSDictionary *feature in record[@"features"]) expects |= [feature[@"kind"] isEqual:@"marquee"] && [feature[@"depth"] floatValue]>0;
                expectedBoards+=expects;
                if (![record[@"tradeOnly"] boolValue]) {legacyShops++;legacyBoards+=tile.marquee.depth>0;}
                shops++;
                boards += tile.marquee.depth > 0;
                thin += tile.marquee.depth >= .05f && tile.marquee.depth <= .10f;
                if (tile.marquee.miter.y > 0) {
                    BOOL joined = NO;
                    simd_float2 end = wall.start + wall.along * wall.width;
                    for (LCBuildingWall *next in plan.walls) {
                        if (!next.streetFront || simd_distance(end,next.start) > .04f) continue;
                        NSData *row = LCStreetTiles(plan,next);
                        HCheck(row.length >= sizeof(LCStreetTile));
                        LCStreetTile other = *(const LCStreetTile *)row.bytes;
                        HCheck(other.slot == tile.slot && other.marquee.miter.x == tile.marquee.miter.y);
                        HCheck(other.marquee.depth == tile.marquee.depth);
                        joined = YES;
                    }
                    HCheck(joined);
                    corners++;
                }
            }
            if(cropped) {HCheck(cropped==tileCount && signs==1 && doors==1);pavilionFaces++;pavilionBoards+=signs;}
        }
    }
    printf("Addresses: %lu, missing rendered doors: %lu, missing top windows: %lu\n",(unsigned long)addresses,(unsigned long)doorless,(unsigned long)topless);
    HCheck(addresses>=400 && !doorless && !topless);
    const NSUInteger expectedLandmarkCounts[]={7,6,6,5,5,5,10,2,2,7,3,1,1,1};
    HCheck(terraceLanterns==1);
    HCheck(sizeof(expectedLandmarkCounts)/sizeof(*expectedLandmarkCounts)==LandmarkKinds);
    for(NSUInteger i=0;i<LandmarkKinds;i++) HCheck(landmarkCounts[i]==expectedLandmarkCounts[i]);
    HCheck(landmarkCrests[0]>119.f && landmarkCrests[0]<121.f &&
           landmarkCrests[1]>38.f && landmarkCrests[1]<40.f &&
           landmarkCrests[2]>46.f && landmarkCrests[2]<49.f);
    HCheck(landmarkCrests[LCBuildingStyleModernGlass-LCBuildingStyleArtDeco]>102.f &&
           landmarkCrests[LCBuildingStyleCivicClock-LCBuildingStyleArtDeco]>55.f &&
           landmarkCrests[LCBuildingStyleSeasideHotel-LCBuildingStyleArtDeco]>60.f &&
           landmarkCrests[LCBuildingStyleIndustrialSilo-LCBuildingStyleArtDeco]>33.f &&
           landmarkCrests[LCBuildingStyleMaritimeLantern-LCBuildingStyleArtDeco]>29.f);
    printf("PASS: native 20 landmark designs, 61 authored volume plans with exact original three crests %.2f/%.2f/%.2f m.\n",landmarkCrests[0],landmarkCrests[1],landmarkCrests[2]);
    HCheck(legacyBoards==legacyShops && boards==expectedBoards && thin && thin<boards && corners);
    HCheck(pavilionFaces>=6 && pavilionBoards==pavilionFaces);
    printf("PASS: %lu whole shop photos, %lu measured marquees (%lu legacy), %lu slim boards, %lu joined corners; %lu single-sign cropped fronts.\n",
           (unsigned long)shops,(unsigned long)boards,(unsigned long)legacyBoards,(unsigned long)thin,(unsigned long)corners,(unsigned long)pavilionFaces);
    const simd_float2 centerBlocks[]={{-50,-50},{50,50},{150,50}};
    for (NSUInteger i=0;i<sizeof(centerBlocks)/sizeof(*centerBlocks);i++) {
        // Original urban centre, independent of the survey grid's extent.
        simd_int2 cell=[map cell:centerBlocks[i]];
        NSInteger key=LCSurveyGridKey(map.grid,cell.x,cell.y);
        HCheck([map terrainMesh:key detail:NO error:NULL] != nil);
        NSMutableArray<LCRegionalBuilding *> *plans = [NSMutableArray array];
        for (LCRegionalBuilding *plan in [map.architecture plansForKey:key error:NULL]) {
            if (plan.open) continue;
            HCheck(plan.roof.length > 0 && plan.roof.length % (3*sizeof(uint16_t)) == 0);
            [plans addObject:plan];
        }
        HCheck(plans.count > 0);
        NSArray<LCRegionalBuilding *> *sample = [plans subarrayWithRange:NSMakeRange(0, MIN(12, plans.count))];
        LCBuildingOutput *close = LCBuildingGenerateAtDetail(sample, LCBuildingDetailClose);
        LCBuildingOutput *flat = LCBuildingGenerateAtDetail(sample, LCBuildingDetailFlat);
        LCBuildingOutput *skyline = LCBuildingGenerateAtDetail(sample, LCBuildingDetailSkyline);
        HCheck(skyline.street == nil);
        for (LCMesh *mesh in @[close.shell,flat.shell,skyline.shell]) {
            for (LCMeshGroup *group in mesh.groups) HCheck(group.slot >= 0 && group.slot < LCMeshMaterialCount());
        }
        NSSet<NSNumber *> *upper = HElevationSlots(flat.upper), *shell = HElevationSlots(flat.shell);
        NSSet<NSNumber *> *windows = HElevationSlots(close.upper);
        HCheck(windows.count > 0 && [upper isSubsetOfSet:windows]);
        HCheck([shell isEqualToSet:HElevationSlots(close.shell)] && [shell isEqualToSet:HElevationSlots(skyline.shell)]);
        HCheck([windows isSubsetOfSet:shell]);
        HCheck(HBuildingIndexBytes(flat.upper) < HBuildingIndexBytes(close.upper));
    }
    HCheckGroundCourses(map);
    HCheckVillaMeshes(map);
    HCheckInteriors();
    HCheckPlacement();
    puts("PASS: generated buildings, glazing and three levels of detail.");
}
