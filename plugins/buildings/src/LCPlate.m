#import "LCBuilding.h"

static LCPanel LCPanelFromRect(LCFacadeRect r) { return (LCPanel){r.l, r.r, r.b, r.t}; }
static LCFacadeRect LCRectFromPanel(LCPanel p) { return (LCFacadeRect){p.l, p.r, p.b, p.t}; }

static NSData *LCExclude(NSData *pieces, LCFacadeRect hole) {
    NSMutableData *result = [NSMutableData data];
    const LCFacadeRect *rects = pieces.bytes;
    for (NSUInteger i = 0; i < pieces.length / sizeof(*rects); i++) {
        __auto_type cut = LCCutPanel(LCPanelFromRect(rects[i]), LCPanelFromRect(hole));
        LCPanel panels[] = {cut.left, cut.right, cut.foot, cut.head};
        for (NSUInteger j = 0; j < sizeof(panels) / sizeof(*panels); j++) {
            if (LCPanelValid(panels[j])) {
                LCFacadeRect r = LCRectFromPanel(panels[j]);
                [result appendBytes:&r length:sizeof(r)];
            }
        }
    }
    return result;
}

LCPlatePhoto LCPlateCrop(LCPlatePhoto photo, LCFacadeRect rect, LCFacadeRect area) {
    vector_float2 scale = photo.size / (vector_float2){LCFacadeRectWidth(area), LCFacadeRectHeight(area)};
    return (LCPlatePhoto){photo.slot, photo.origin + (vector_float2){rect.l - area.l, area.t - rect.t} * scale,
                         (vector_float2){LCFacadeRectWidth(rect), LCFacadeRectHeight(rect)} * scale};
}

// The catalogue measures V from the bottom. Mesh UVs start at the top
// and run right to left along a wall. Apply the visible crop only once.
LCFacadeRect LCPlateFeatureRect(LCFeatureMark mark, LCPlatePhoto photo, LCFacadeRect area) {
    float w = LCFacadeRectWidth(area) / -photo.size.x;
    float h = LCFacadeRectHeight(area) / photo.size.y;
    float bottom = 1 - photo.origin.y - photo.size.y;
    return (LCFacadeRect){
        fmaxf(area.l, area.l + w * (photo.origin.x - mark.u1)),
        fminf(area.r, area.l + w * (photo.origin.x - mark.u0)),
        fmaxf(area.b, area.b + h * (mark.v0 - bottom)),
        fminf(area.t, area.b + h * (mark.v1 - bottom))};
}

LCPlateSign LCPlateFeatureSign(LCFeatureMark mark, LCPlatePhoto photo, LCFacadeRect area, NSInteger paint) {
    LCFacadeRect box = LCPlateFeatureRect(mark, photo, area);
    if (LCFacadeRectWidth(box) <= 0 || LCFacadeRectHeight(box) <= 0) return (LCPlateSign){0};
    LCPlatePhoto print = LCPlateCrop(photo, box, area);
    return (LCPlateSign){box, mark.depth, print, paint + mark.finish, mark.edgeRGB, LCZERO};
}

@implementation LCPlate
- (instancetype)init {
    if ((self = [super init])) {
        _openings = [NSMutableData data];
        _balconies = [NSMutableData data];
        _signs = [NSMutableData data];
    }
    return self;
}

- (void)insert:(LCFacadeRect)rect depth:(float)depth photo:(LCPlatePhoto)photo lining:(NSInteger)lining area:(LCFacadeRect)area {
    [self insertBay:(LCWindowBay){rect,depth,YES,LCWindowOriginal} photo:photo lining:lining area:area];
}
- (void)insertBay:(LCWindowBay)bay photo:(LCPlatePhoto)photo lining:(NSInteger)lining area:(LCFacadeRect)area {
    LCPanel cut = LCOverlap(LCPanelFromRect(bay.rect), LCPanelFromRect(area));
    if (!LCPanelValid(cut)) return;
    bay.rect=LCRectFromPanel(cut);
    LCPlateOpening opening = {bay, photo, lining, NO};
    [_openings appendBytes:&opening length:sizeof(opening)];
}
@end

LCPlateOptions LCPlateDefaults(NSInteger slot) {
    return (LCPlateOptions){.slot = slot, .lining = NSNotFound, .floorStrip = NSNotFound, .signPaint = LCMeshMarqueeStart,
        .tile = 1, .coverage = 1, .anchor = 1, .vertical = 1};
}

LCPlate *LCPhotoRecordPlate(LCPhotoRecord *record, LCFacadeRect area, LCPlateOptions o, NSData *reserved) {
    float count = record.rows, v0 = 1 - (o.row + 1) / count;
    float c = LCClamp(o.coverage, 0.0001f, 1), lead = LCClamp(o.anchor, c, 1), v = LCClamp(o.vertical, 0.0001f, 1);
    LCPlatePhoto photo = {o.slot, {lead, o.row / count}, {-c, v / count}};
    NSArray<NSNumber *> *indices = nil;
    if (o.floorStrip != NSNotFound) {
        NSDictionary *strip = record.floorStrips[o.floorStrip];
        NSArray *p = strip[@"pixels"];
        vector_float2 size = record.pixelSize;
        photo = (LCPlatePhoto){o.slot, {lead, [p[1] floatValue]/size.y},
            {-c, ([p[3] floatValue]-[p[1] floatValue])/size.y}};
        indices = strip[@"features"];
    }
    LCPlate *plate = [LCPlate new];
    plate.photo = photo;
    float shown = v0 + (1 - v) / count, span = v / count;
    const LCFacadeRect *keep = reserved.bytes;
    NSUInteger keepCount = reserved.length / sizeof(*keep);
    NSUInteger featureCount = indices ? indices.count : record.featureCount;
    for (NSUInteger i = 0; i < featureCount; i++) {
        LCFeatureMark mark = [record featureAtIndex:indices ? indices[i].intValue : (int)i];
        float mid = (mark.v0 + mark.v1) / 2;
        if (!indices && (mid < shown || mid >= span + shown)) continue;
        BOOL canRefit=mark.kind==LCFeatureWindow && mark.depth>0 && o.repair.finish!=LCWindowOriginal &&
            mark.u0>=lead-c-.00001f && mark.u1<=lead+.00001f;
        if (o.skyline && mark.kind != LCFeatureBalcony && !canRefit) continue;
        if (mark.kind == LCFeatureMarquee) {
            LCPlateSign sign = LCPlateFeatureSign(mark, photo, area, o.signPaint);
            if (sign.depth > 0) [plate.signs appendBytes:&sign length:sizeof(sign)];
            continue;
        }
        if (o.signsOnly) continue;
        LCFacadeRect box = LCPlateFeatureRect(mark, photo, area);
        if (LCFacadeRectWidth(box) <= 0.2f || LCFacadeRectHeight(box) <= 0.1f) continue;
        LCWindowFinish finish=canRefit ? LCWindowFinishInRun(o.repair,o.floor,box) : LCWindowOriginal;
        if(o.skyline && mark.kind!=LCFeatureBalcony && !finish)continue;
        if (mark.kind == LCFeatureBalcony) {
            LCPlateBalcony balcony = {box, mark.depth};
            [plate.balconies appendBytes:&balcony length:sizeof(balcony)];
            continue;
        }
        LCPlatePhoto crop = LCPlateCrop(photo, box, area);
        if (mark.kind == LCFeatureDoor) {
            plate.doorPrint = crop;
            plate.hasDoorPrint = YES;
        }
        if (o.lining != NSNotFound && ((mark.kind == LCFeatureDoor && o.replaceDoors) ||
                                        (mark.kind == LCFeatureGarage && o.replaceGarage))) {
            NSData *pieces = [NSData dataWithBytes:&box length:sizeof(box)];
            for (NSUInteger j = 0; j < keepCount; j++) pieces = LCExclude(pieces, keep[j]);
            const LCFacadeRect *rects = pieces.bytes;
            for (NSUInteger j = 0; j < pieces.length / sizeof(*rects); j++) {
                LCFacadeRect piece = rects[j];
                LCPlatePhoto patch = {o.lining, {1, 0}, {-LCFacadeRectWidth(piece) / o.tile, LCFacadeRectHeight(piece) / o.tile}};
                [plate insert:piece depth:0 photo:patch lining:o.lining area:area];
            }
        } else {
            BOOL overlaps = NO;
            for (NSUInteger j = 0; j < keepCount; j++) {
                if (LCPanelValid(LCOverlap(LCPanelFromRect(box), LCPanelFromRect(keep[j])))) {
                    overlaps = YES;
                    break;
                }
            }
            if (!overlaps) [plate insertBay:(LCWindowBay){box,mark.depth,YES,finish}
                                      photo:crop lining:mark.kind == LCFeatureWindow ? NSNotFound : o.lining area:area];
        }
    }
    return plate;
}

static void LCLimitReveal(LCFacadeRect *bounds, LCFacadeRect rect, LCFacadeRect other) {
    if (other.b < rect.t && other.t > rect.b) {
        if (other.r <= rect.l) bounds->l = fmaxf(bounds->l, other.r);
        if (other.l >= rect.r) bounds->r = fminf(bounds->r, other.l);
    }
    if (other.l < rect.r && other.r > rect.l) {
        if (other.t <= rect.b) bounds->b = fmaxf(bounds->b, other.t);
        if (other.b >= rect.t) bounds->t = fminf(bounds->t, other.b);
    }
}

static LCFacadeRect LCRevealBounds(LCPlate *plate, LCFacadeRect rect, LCFacadeRect area) {
    vector_float2 size = plate.photo.size;
    float x = LCFacadeRectWidth(area) / fabsf(size.x) / 256, y = LCFacadeRectHeight(area) / fabsf(size.y) / 256;
    LCFacadeRect bounds = {fmaxf(area.l, rect.l - x), fminf(area.r, rect.r + x),
        fmaxf(area.b, rect.b - y), fminf(area.t, rect.t + y)};
    const LCPlateOpening *openings = plate.openings.bytes;
    for (NSUInteger i = 0; i < plate.openings.length / sizeof(*openings); i++) LCLimitReveal(&bounds, rect, openings[i].bay.rect);
    const LCPlateBalcony *balconies = plate.balconies.bytes;
    for (NSUInteger i = 0; i < plate.balconies.length / sizeof(*balconies); i++) LCLimitReveal(&bounds, rect, balconies[i].door);
    return bounds;
}

static void LCPlatePanel(LCElevation e, LCMeshBatch *batch, LCFacadeRect r, float z, LCPlatePhoto photo) {
    LCPanelMesh(e, batch, photo.slot, r.l, r.r, r.b, r.t, z, photo.size, photo.origin, (vector_float4){1, 1, 1, 1});
}

static NSInteger LCProceduralUpperMaterial(LCElevation e) {
    NSInteger slot=LCMasonrySlot(e);
    if(slot==8 || slot==LCMeshBrick || slot==LCMeshWeatheredPlaster())return slot;
    NSInteger panel=slot-LCMeshPanelStart();
    NSArray<NSDictionary *> *catalog=LCArchitectureCatalog()[@"panels"];
    if(panel>=0 && panel<(NSInteger)catalog.count) {
        NSDictionary *entry=catalog[panel];
        if([entry[@"role"] isEqual:@"wall"] && [entry[@"tileMeters"] floatValue]>0)return slot;
    }
    return NSNotFound;
}

static void LCDrawPlate(LCElevation e, LCPlate *plate, LCFacadeRect area, LCMeshBatch *batch, BOOL flatPhoto) {
    BOOL proceduralCandidate=e.facadeRenderStyle==LCBuildingFacadeRenderStyleProceduralUpper &&
        e.detail!=LCBuildingDetailSkyline && batch==e.upper && !e.wall.plate;
    NSInteger proceduralSlot=proceduralCandidate?LCProceduralUpperMaterial(e):NSNotFound;
    BOOL proceduralBase=proceduralCandidate&&proceduralSlot!=NSNotFound;
    flatPhoto=flatPhoto&&!proceduralBase;
    NSData *pieces = [NSData dataWithBytes:&area length:sizeof(area)];
    const LCPlateOpening *openings = plate.openings.bytes;
    for (NSUInteger i = 0; i < plate.openings.length / sizeof(*openings); i++) {
        LCPlateOpening opening = openings[i];
        LCWindowBay bay = opening.bay;
        LCFacadeRect r = bay.rect;
        NSSet *damage = !opening.through && e.broken.count ? e.broken[LCWindowBayKey(bay, e.wall)] : nil;
        // An intact, flush crop already appears at these UVs on the wall.
        // Leave the measured opening in the plan for glass hits and trim.
        if (flatPhoto && !opening.through && !damage && bay.finish == LCWindowOriginal &&
            opening.photo.slot == plate.photo.slot) {
            LCPlatePhoto crop = LCPlateCrop(plate.photo, r, area);
            if (simd_all(crop.origin == opening.photo.origin) && simd_all(crop.size == opening.photo.size)) continue;
        }
        pieces = LCExclude(pieces, r);
        if (opening.through) continue;
        float depth = LCClose(e) ? bay.depth : 0;
        if (depth != 0) {
            if (depth < 0) LCContactBox(e, LC3(r.l,r.b,depth), LC3(r.r,r.t,0));
            LCFacadeCut cut = {r, depth, NO};
            if (opening.lining != NSNotFound) LCLining(e, cut, batch, opening.lining, 0, 0.36f, nil);
            else {
                LCFacadeRect bounds = LCRevealBounds(plate, r, area);
                LCPlatePhoto photo = plate.photo;
                vector_float2 scale = photo.size / (vector_float2){LCFacadeRectWidth(area), LCFacadeRectHeight(area)};
                LCLining(e, cut, batch, photo.slot, 0, 0.36f, ^vector_float2(vector_float3 point, vector_float3 normal) {
                    vector_float3 unfolded = point - normal * point.z;
                    float x = LCClamp(unfolded.x, bounds.l, bounds.r), y = LCClamp(unfolded.y, bounds.b, bounds.t);
                    return photo.origin + (vector_float2){x - area.l, area.t - y} * scale;
                });
            }
        }
        if (bay.finish!=LCWindowOriginal) {
            // The skyline's upper/street batches can be detached by the renderer.
            // Sparse far-LOD repairs therefore belong to its permanent shell.
            LCDrawWindowRepair(e,e.detail==LCBuildingDetailSkyline ? e.shell:batch,bay,depth,damage);
            continue;
        }
        if (!damage) {
            LCPlatePanel(e, batch, r, depth, opening.photo);
            if(proceduralBase && LCClose(e) && bay.finish==LCWindowOriginal) {
                float overhang=fminf(.06f,LCFacadeRectWidth(r)*.05f);
                LCLedge(e,e.upper,r.l-overhang,r.r+overhang,r.b,.08f,.045f,0,LCMeshPlasterTrim(),NULL);
            }
            continue;
        }
        NSData *panes = LCWindowBayPanes(bay);
        const LCFacadeRect *rects = panes.bytes;
        for (NSUInteger j = 0; j < panes.length / sizeof(*rects); j++) {
            LCFacadeRect piece = rects[j];
            LCPlatePhoto photo = [damage containsObject:LCFacadeRectKey(piece)] ?
                (LCPlatePhoto){LCMeshWindowRecess, {0, 0}, {LCFacadeRectWidth(piece), LCFacadeRectHeight(piece)}} :
                LCPlateCrop(opening.photo, piece, r);
            LCPlatePanel(e, batch, piece, depth, photo);
        }
        LCWindowBayBars(bay, ^(LCFacadeRect bar, BOOL vertical) {
            (void)vertical;
            LCPlatePanel(e, batch, bar, depth - 0.01f, LCPlateCrop(opening.photo, bar, r));
        });
    }
    const LCFacadeRect *rects = pieces.bytes;
    for (NSUInteger i = 0; i < pieces.length / sizeof(*rects); i++) {
        if(proceduralBase) LCBlindPanel(e,proceduralSlot,rects[i].l,rects[i].r,rects[i].b,rects[i].t,0);
        else LCPlatePanel(e, e.shell, rects[i], 0, LCPlateCrop(plate.photo, rects[i], area));
    }
    const LCPlateBalcony *balconies = plate.balconies.bytes;
    for (NSUInteger i = 0; i < plate.balconies.length / sizeof(*balconies); i++) LCBalcony(e, balconies[i].door, balconies[i].depth);
    const LCPlateSign *signs = plate.signs.bytes;
    for (NSUInteger i = 0; i < plate.signs.length / sizeof(*signs); i++) {
        LCPlateMarquee(e, signs[i]);
    }
}

void LCPlateSurface(LCElevation e, LCPlate *plate, LCFacadeRect area, LCMeshBatch *batch) {
    LCDrawPlate(e, plate, area, batch, NO);
}

void LCUpperPhotoSurface(LCElevation e, LCPlate *plate, LCFacadeRect area) {
    // LCShade interpolates the four survey samples bilinearly. A single
    // quad preserves a horizontal or vertical gradient. Keep the original
    // cuts for a two-axis gradient or a change of slope at the wall ends.
    vector_float4 light = e.wall.light;
    BOOL horizontal = light.x == light.z && light.y == light.w;
    BOOL vertical = light.x == light.y && light.z == light.w && area.b >= e.wall.base && area.t <= e.wall.top;
    BOOL flatPhoto = e.detail == LCBuildingDetailFlat && (horizontal || vertical);
    LCDrawPlate(e, plate, area, e.upper, flatPhoto);
}

static float LCLinearPaint(uint32_t channel) {
    float c = (channel & 255) / 255.f;
    return c <= .04045f ? c / 12.92f : powf((c + .055f) / 1.055f, 2.4f);
}

void LCPlateMarquee(LCElevation e, LCPlateSign sign) {
    LCFacadeRect r = sign.rect;
    uint32_t rgb = sign.edgeRGB;
    vector_float3 paint = LC3(LCLinearPaint(rgb >> 16), LCLinearPaint(rgb >> 8), LCLinearPaint(rgb));
    LCLedgeAO(e, e.upper, r.l, r.r, r.t, sign.depth, LCFacadeRectHeight(r), 0, sign.paint, NO, &paint, sign.miter, ^{
        // A true projected public-facing print gets a separate city material.
        // Gallery/Buildings viewer plates use their own material-slot space.
        // Sides, top, bottom, flat source infill and distant photographs keep
        // the ordinary material; nothing but the sign front can emit.
        LCPlatePhoto face=sign.print;
        if (!e.wall.plate && e.wall.streetFront && e.detail!=LCBuildingDetailSkyline)
            face.slot=LCNightMarqueeSlot(face.slot);
        LCPlatePanel(e, e.upper, r, -sign.depth, face);
    });
}
