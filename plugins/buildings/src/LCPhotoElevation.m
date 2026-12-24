#import "LCBuilding.h"

@interface LCPhotoSource ()
@property(nonatomic, readwrite) LCPhotoRecord *record;
@property(nonatomic, readwrite) NSInteger levels, slot;
@property(nonatomic, readwrite) float aspect;
@end
@implementation LCPhotoSource
@end

@interface LCPhotoTile ()
@property(nonatomic, readwrite) LCPhotoSource *source;
@property(nonatomic, readwrite) LCFacadeRect area;
@property(nonatomic, readwrite) float coverage, anchor, vertical;
@end
@implementation LCPhotoTile
@end

static NSMutableData *LCMarks(LCPhotoRecord *record) {
    NSMutableData *marks = [NSMutableData data];
    for (int i = 0; i < record.featureCount; i++) {
        LCFeatureMark mark = [record featureAtIndex:i];
        if (mark.kind == LCFeatureWindow) [marks appendBytes:&mark length:sizeof(mark)];
    }
    return marks;
}

static void LCSortMarks(NSMutableData *data, BOOL vertical) {
    LCFeatureMark *marks = data.mutableBytes;
    for (NSUInteger i = 1; i < data.length / sizeof(*marks); i++) {
        LCFeatureMark mark = marks[i];
        float coordinate = vertical ? mark.v0 : mark.u0;
        NSUInteger j = i;
        while (j > 0 && (vertical ? marks[j - 1].v0 : marks[j - 1].u0) > coordinate) {
            marks[j] = marks[j - 1];
            j--;
        }
        marks[j] = mark;
    }
}

NSArray<LCPhotoSource *> *LCPhotoElevationCatalog(void) {
    static NSArray *catalog;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *path = LCBuildingTextureDirectory();
        NSMutableArray *sources = [NSMutableArray array];
        for (LCPhotoRecord *record in [LCPhotoRecord recordsInDirectory:path.path]) {
            if (record.rows != 1 || (record.role != LCTextureRoleUpper && record.role != LCTextureRoleOffice &&
                                     record.role != LCTextureRoleStrip)) continue;
            NSMutableData *marks = LCMarks(record);
            LCSortMarks(marks, YES);
            const LCFeatureMark *windows = marks.bytes;
            float top = -1;
            NSInteger levels = 0;
            for (NSUInteger i = 0; i < marks.length / sizeof(*windows); i++) {
                if (windows[i].v0 >= top) levels++;
                top = fmaxf(top, windows[i].v1);
            }
            if (!levels) continue;
            vector_float2 dimensions = record.pixelSize;
            NSCAssert(dimensions.x > 0 && dimensions.y > 0, @"Missing facade dimensions for %@", record.path);
            LCPhotoSource *source = [LCPhotoSource new];
            source.record = record;
            source.levels = levels;
            source.slot = LCMeshElevationStart() + sources.count;
            source.aspect = dimensions.x / dimensions.y;
            [sources addObject:source];
        }
        NSCAssert(sources.count, @"No upper elevations in the Buildings catalogue");
        catalog = [sources copy];
    });
    return catalog;
}

NSString *LCPhotoSeries(NSString *name) {
    NSRange suffix = [name rangeOfString:@"_[a-z]$" options:NSRegularExpressionSearch];
    return suffix.location == NSNotFound ? name : [name substringToIndex:suffix.location];
}

static NSArray<NSNumber *> *LCColumnGaps(LCPhotoSource *source) {
    NSMutableArray<NSMutableData *> *rows = [NSMutableArray array];
    LCPhotoRecord *record = source.record;
    for (int i = 0; i < record.featureCount; i++) {
        LCFeatureMark mark = [record featureAtIndex:i];
        if (mark.kind != LCFeatureWindow) continue;
        NSMutableData *row = nil;
        for (NSMutableData *candidate in rows) {
            const LCFeatureMark *first = candidate.bytes;
            if (fabsf(first->v0 - mark.v0) < 0.04f) {
                row = candidate;
                break;
            }
        }
        if (!row) {
            row = [NSMutableData data];
            [rows addObject:row];
        }
        [row appendBytes:&mark length:sizeof(mark)];
    }
    NSMutableData *fullest = nil;
    for (NSMutableData *row in rows) if (row.length > fullest.length) fullest = row;
    if (!fullest) return @[];
    NSUInteger count = fullest.length / sizeof(LCFeatureMark);
    LCSortMarks(fullest, NO);
    const LCFeatureMark *windows = fullest.bytes;
    NSMutableArray *gaps = [NSMutableArray array];
    for (NSUInteger i = 1; i < count; i++) [gaps addObject:@((windows[i].u0 - windows[i - 1].u1) * source.aspect)];
    return gaps;
}

NSArray<LCPhotoSource *> *LCPhotoRhythm(NSArray<LCPhotoSource *> *family) {
    LCPhotoSource *donor = nil;
    for (LCPhotoSource *source in family) {
        if ([LCPhotoSeries(source.record.name) isEqualToString:source.record.name]) {
            donor = source;
            break;
        }
    }
    if (!donor) return family;
    NSArray<NSNumber *> *gaps = [LCColumnGaps(donor) sortedArrayUsingSelector:@selector(compare:)];
    if (!gaps.count) return family;
    NSUInteger mid = gaps.count / 2;
    float pitch = gaps.count % 2 ? gaps[mid].floatValue : (gaps[mid - 1].floatValue + gaps[mid].floatValue) / 2;
    if (pitch <= 0) return family;
    float limit = fmaxf(0.012f, pitch * 0.2f);
    NSMutableArray *varied = [NSMutableArray array];
    for (LCPhotoSource *source in family) {
        if ([source.record.name isEqualToString:donor.record.name]) continue;
        for (NSNumber *gap in LCColumnGaps(source)) {
            if (fabsf(gap.floatValue - pitch) > limit) {
                [varied addObject:source];
                break;
            }
        }
    }
    return varied.count ? varied : family;
}

static float LCPhotoWidth(LCPhotoSource *source, LCRegionalBuilding *plan, NSRange floors, LCFacadeRect area) {
    float height = floors.length >= (NSUInteger)source.levels ?
        [plan floorBase:floors.location + source.levels] - [plan floorBase:floors.location] :
        LCFacadeRectHeight(area) * source.levels / MAX(1, floors.length);
    return fmaxf(height * source.aspect, 0.05f);
}

static float LCVerticalSpan(LCPhotoSource *source, NSInteger rows) {
    if (rows >= source.levels) return 1;
    float fraction = (float)rows / source.levels, cut = 1 - fraction, bottom = cut;
    LCPhotoRecord *record = source.record;
    for (int i = 0; i < record.featureCount; i++) {
        LCFeatureMark mark = [record featureAtIndex:i];
        if ((mark.kind == LCFeatureWindow || mark.kind == LCFeatureBalcony) && mark.v0 < cut && mark.v1 > cut) {
            bottom = fminf(bottom, mark.v0);
        }
    }
    return fminf(1, fmaxf(fraction, 1 - bottom));
}

static void LCPhotoColumn(NSMutableArray<LCPhotoTile *> *tiles, LCPhotoSource *source, LCRegionalBuilding *plan,
                          NSRange floors, float x, float width, float coverage, float anchor) {
    for (NSUInteger cursor = floors.location; cursor < NSMaxRange(floors);) {
        NSUInteger rows = MIN((NSUInteger)source.levels, NSMaxRange(floors) - cursor);
        LCPhotoTile *tile = [LCPhotoTile new];
        tile.source = source;
        tile.area = (LCFacadeRect){x, x + width, [plan floorBase:cursor], [plan floorBase:cursor + rows]};
        tile.coverage = coverage;
        tile.anchor = anchor;
        tile.vertical = LCVerticalSpan(source, rows);
        [tiles addObject:tile];
        cursor += rows;
    }
}

static float LCCropAnchor(LCPhotoSource *source, float coverage) {
    float c = LCClamp(coverage, 0.0001f, 1);
    NSData *marks = LCMarks(source.record);
    const LCFeatureMark *windows = marks.bytes;
    NSUInteger count = marks.length / sizeof(*windows);
    if (!count) return (1 + c) / 2;
    float best = c, bestCoverage = -1;
    for (NSUInteger i = 0; i < 3 + count * 2; i++) {
        float anchor = i == 0 ? c : i == 1 ? 1 : i == 2 ? (1 + c) / 2 :
            LCClamp((i - 3) % 2 ? windows[(i - 3) / 2].u0 + c : windows[(i - 3) / 2].u1, c, 1);
        float fit = 0;
        for (NSUInteger j = 0; j < count; j++) {
            fit += fmaxf(0, fminf(anchor, windows[j].u1) - fmaxf(anchor - c, windows[j].u0));
        }
        if ((fit > bestCoverage && fabsf(fit - bestCoverage) > 0.0001f) ||
            (fabsf(fit - bestCoverage) <= 0.0001f && fabsf(anchor - c / 2 - 0.5f) < fabsf(best - c / 2 - 0.5f))) {
            best = anchor;
            bestCoverage = fit;
        }
    }
    return best;
}

static LCFacadeRect LCPhotoElevationArea(LCRegionalBuilding *plan, LCBuildingRun *run, NSRange floors) {
    return (LCFacadeRect){run.left, run.right, [plan floorBase:floors.location], [plan floorBase:NSMaxRange(floors)]};
}

// Build small immutable portfolios once. A family gets one vote, regardless
// of how many alternate horizontal crops it owns. Always retain at least
// four suitable different buildings (three for tall strips), allowing repeat
// or a measured crop at a storey boundary rather than stretching a picture.
static NSArray *LCPhotoPortfolios(void) {
    static NSArray *roles;static dispatch_once_t once;
    dispatch_once(&once,^{
        NSMutableArray *all=[NSMutableArray array];
        for(NSNumber *role in @[@(LCTextureRoleUpper),@(LCTextureRoleOffice),@(LCTextureRoleStrip)]) {
            NSMutableArray *names=[NSMutableArray array];NSMutableDictionary *byName=[NSMutableDictionary dictionary];
            for(LCPhotoSource *source in LCPhotoElevationCatalog()) if(source.record.role==role.integerValue) {
                NSString *family=LCPhotoSeries(source.record.name);
                if(!byName[family]){[names addObject:family];byName[family]=[NSMutableArray array];}
                [byName[family] addObject:source];
            }
            NSCAssert(names.count,@"No source for photo role %@",role);
            // More storeys than any photographed strip gives exactly the
            // same ordering, so no unbounded floor-count cache is necessary.
            NSUInteger maxLevels=1;NSMutableDictionary *rhythms=[NSMutableDictionary dictionary];
            for(NSString *name in names) {
                rhythms[name]=LCPhotoRhythm(byName[name]);
                for(LCPhotoSource *s in byName[name]) maxLevels=MAX(maxLevels,(NSUInteger)s.levels);
            }
            NSMutableArray *counts=[NSMutableArray array];
            for(NSUInteger floor=1;floor<=maxLevels;floor++) {
                NSMutableArray<NSNumber *> *errors=[NSMutableArray array];
                for(NSString *name in names) {
                    NSInteger error=NSIntegerMax;
                    for(LCPhotoSource *source in byName[name]) error=MIN(error,labs(source.levels-(NSInteger)floor));
                    [errors addObject:@(error)];
                }
                NSArray<NSNumber *> *sorted=[errors sortedArrayUsingSelector:@selector(compare:)];
                NSUInteger minimum=role.integerValue==LCTextureRoleStrip?3:4;
                NSInteger limit=MAX(sorted.firstObject.integerValue+1,sorted[MIN(minimum,names.count)-1].integerValue);
                NSMutableArray *families=[NSMutableArray array];
                for(NSUInteger i=0;i<names.count;i++) if(errors[i].integerValue<=limit)[families addObject:rhythms[names[i]]];
                [counts addObject:[families copy]];
            }
            [all addObject:[counts copy]];
        }
        roles=[all copy];
    });return roles;
}

NSArray<LCPhotoSource *> *LCPhotoElevationChoices(LCRegionalBuilding *plan, LCBuildingRun *run, NSRange floors) {
    (void)run;
    if(!floors.length||floors.location==NSNotFound)return @[];
    // Choose from the whole building, not the current crop or the shortened
    // side below an adjacent roof. Thus all sides and all LODs agree.
    NSUInteger count=MAX(1,plan.floors-1);
    float height=plan.top-[plan floorBase:1],width=0;
    for(LCBuildingWall *wall in plan.walls) if(wall.mainFront){width=wall.width;break;}
    if(width<=0) width=fmaxf(plan.high.x-plan.low.x,plan.high.z-plan.low.z);
    NSUInteger role=count>=8&&height>width?2:
        plan.style==LCBuildingStyleOffice||(plan.style==LCBuildingStyleModern&&width>=height)?1:0;
    NSArray *rows=LCPhotoPortfolios()[role],*families=rows[MIN(count,rows.count)-1];
    return families[((uint64_t)plan.facadeVariation*families.count)>>32];
}

NSArray<LCPhotoTile *> *LCPhotoElevationTiles(LCRegionalBuilding *plan, LCBuildingRun *run, NSRange floors) {
    NSArray<LCPhotoSource *> *choices = LCPhotoElevationChoices(plan, run, floors);
    if (!choices.count) return @[];
    LCFacadeRect area = LCPhotoElevationArea(plan, run, floors);
    float width = LCFacadeRectWidth(area), height = LCFacadeRectHeight(area);
    NSMutableArray<LCPhotoSource *> *order = [choices mutableCopy];
    uint32_t state = LCFacadeMix(plan.seed) ?: 1;
    for (NSUInteger i = 0; i < choices.count; i++) {
        state = state * 1103515245U + 12345U;
        [order exchangeObjectAtIndex:i withObjectAtIndex:i + state % (choices.count - i)];
    }
    LCPhotoSource *first = order.firstObject;
    if (width <= 0 || height <= 0) {
        LCPhotoTile *tile = [LCPhotoTile new];
        tile.source = first;
        tile.area = area;
        tile.coverage = tile.anchor = tile.vertical = 1;
        return @[tile];
    }
    NSMutableArray *tiles = [NSMutableArray array];
    float natural = LCPhotoWidth(first, plan, floors, area);
    if (width + 0.001f < natural) {
        float coverage = width / natural;
        LCPhotoColumn(tiles, first, plan, floors, area.l, width, coverage, LCCropAnchor(first, coverage));
        return tiles;
    }
    float x = area.l;
    for (NSUInteger i = 0; area.r - x > 0.001f; i++) {
        LCPhotoSource *source = order[i % order.count];
        float span = LCPhotoWidth(source, plan, floors, area), w = fminf(span, area.r - x);
        LCPhotoColumn(tiles, source, plan, floors, x, w, w / span, 1);
        x += w;
    }
    return tiles;
}

LCPlate *LCPhotoElevationPlate(LCPhotoTile *tile, LCBuildingDetail detail) {
    return LCPhotoElevationPlateInArea(tile,detail,tile.area,tile.source.slot);
}

LCPlate *LCPhotoElevationPlateInArea(LCPhotoTile *tile, LCBuildingDetail detail, LCFacadeRect area, NSInteger slot) {
    LCPlateOptions options = LCPlateDefaults(slot);
    options.coverage = tile.coverage;
    options.anchor = tile.anchor;
    options.vertical = tile.vertical;
    options.skyline = detail == LCBuildingDetailSkyline;
    return LCPhotoRecordPlate(tile.source.record, area, options, nil);
}

BOOL LCBuildingWallWindow(LCBuildingWall *wall, vector_float2 point, LCRegionalBuilding *plan, LCWindowBay *bay) {
    if (!wall.runs.count || plan.open) return NO;
    if (LCDetachedUse(plan.use)) return LCHouseWindow(wall,point,plan,bay);
    NSInteger floor = [plan floorIndexAt:point.y];
    LCBuildingFront *front = wall.front;
    if ((plan.use == LCBuildingUseGarage && (floor || !front)) || floor >= plan.floors ||
        (!front && floor < [wall firstFloor:plan]) || NSLocationInRange(floor, [wall roofBand:plan])) return NO;
    if (!floor && (front || [wall hasBase:plan])) {
        NSData *data = LCStreetTiles(plan, wall);
        const LCStreetTile *tiles = data.bytes;
        for (NSUInteger i = 0; i < data.length / sizeof(*tiles); i++) {
            LCWindowBay candidate = tiles[i].window;
            if (candidate.measured && LCFacadeRectContains(candidate.rect, point)) {
                *bay = candidate;
                return YES;
            }
        }
        return NO;
    }
    for (LCBuildingRun *run in wall.runs) {
        if (!run.count || point.x < run.left || point.x >= run.right) continue;
        NSRange range = [wall exposure:plan floor:floor];
        if (range.location != NSNotFound) {
            for (LCPhotoTile *tile in LCPhotoElevationTiles(plan, run, range)) {
                LCPlate *plate = LCPhotoElevationPlate(tile, LCBuildingDetailClose);
                const LCPlateOpening *openings = plate.openings.bytes;
                for (NSUInteger i = 0; i < plate.openings.length / sizeof(*openings); i++) {
                    if (LCFacadeRectContains(openings[i].bay.rect, point)) {
                        *bay = openings[i].bay;
                        return YES;
                    }
                }
            }
            return NO;
        }
    }
    return NO;
}
