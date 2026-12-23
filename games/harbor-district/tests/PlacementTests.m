#import "Checks.h"

static void HCheckLocalLayout(void) {
    NSString *layout = @"{\"city\":\"Smena\",\"credit\":\"Survey\",\"player\":{\"position\":[10,-20],\"yaw\":1.5}}";
    NSDictionary *valid = HDecodeLayout([layout dataUsingEncoding:NSUTF8StringEncoding], NULL);
    HCheck([valid[@"player"][@"position"] isEqual:(@[@10, @-20])]);
    for (NSArray<NSString *> *pair in @[@[@"Smena", @"unknown"], @[@"player", @"unknown"],
                                       @[@"Survey", @""], @[@"1.5", @"null"]]) {
        NSString *invalid = [layout stringByReplacingOccurrencesOfString:pair[0] withString:pair[1]];
        HCheck(HDecodeLayout([invalid dataUsingEncoding:NSUTF8StringEncoding], NULL) == nil);
    }
}

static void HCheckRoof(const simd_float2 *outline, NSData *roof, float expectedArea) {
    HCheck(roof != nil && roof.length % (3 * sizeof(uint16_t)) == 0);
    const uint16_t *ids = roof.bytes;
    float area = 0;
    for (NSUInteger i = 0; i < roof.length / sizeof(*ids); i += 3) {
        simd_float2 a = outline[ids[i+1]] - outline[ids[i]];
        simd_float2 b = outline[ids[i+2]] - outline[ids[i]];
        float twice = a.y * b.x - a.x * b.y;
        HCheck(twice >= 0);
        area += twice / 2;
    }
    if (expectedArea > 0) HCheck(area == expectedArea);
}

static NSArray<NSURL *> *HMapPackages(NSURL *directory) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSArray<NSURL *> *entries = [files contentsOfDirectoryAtURL:directory includingPropertiesForKeys:nil options:0 error:NULL];
    HCheck(entries != nil);
    NSMutableArray<NSURL *> *packages = [NSMutableArray array];
    for (NSURL *entry in entries) {
        if ([files fileExistsAtPath:[entry URLByAppendingPathComponent:@"terrain.plan"].path]) [packages addObject:entry];
    }
    return packages;
}

void HCheckPlacement(void) {
    HCheckLocalLayout();
    NSDictionary *catalog = LCArchitectureCatalog();
    NSFileManager *files = NSFileManager.defaultManager;
    for (NSString *group in @[@"facades", @"bays", @"panels"]) {
        for (NSDictionary *photo in catalog[group]) {
            if ([group isEqual:@"facades"] && photo[@"family"]) {
                HCheck([photo[@"columns"] intValue] >= 2 && [photo[@"rows"] intValue] >= 4);
                float left = [photo[@"left"] floatValue], head = [photo[@"head"] floatValue], sill = [photo[@"sill"] floatValue];
                HCheck(left > 0 && left < 1-left && head > 0 && sill > head && sill < 1);
            } else if ([group isEqual:@"facades"]) {
                HCheck([photo[@"rows"] intValue] == 1 && [photo[@"features"] count] > 0);
                HCheck([photo[@"size"] count] == 2 && [photo[@"role"] length]);
            }
            NSString *file = [photo[@"name"] stringByAppendingPathExtension:@"jpg"];
            HCheck([files fileExistsAtPath:LCBuildingTextureFile(file).path]);
        }
    }

    LCCityMap *map = HTestCity();
    LCFixture *tree = nil;
    for (LCFixture *fixture in map.fixtures) {
        if (fixture.kind == LCFixtureTree) { tree = fixture; break; }
    }
    HCheck(tree != nil);
    HCheck([map blocks:tree.position.xz radius:0.1f altitude:-INFINITY travelHeight:nil]);
    simd_int2 cell = [map cell:(simd_float2){150,50}];
    NSArray<LCRegionalBuilding *> *plans = [map.architecture plansForKey:LCSurveyGridKey(map.grid,cell.x,cell.y) error:NULL];
    HCheck(plans.count > 0);
    for (LCRegionalBuilding *plan in plans) {
        HCheck(plan.low.y < plan.high.y);
        HCheckRoof(plan.outline.bytes, plan.roof, 0);
    }

    // The concave roof retains its courtyard cut in either winding.
    simd_float2 outline[] = {{0,0}, {4,0}, {4,1}, {1,1}, {1,3}, {0,3}};
    HCheckRoof(outline, LCContourTriangles(outline, 6), 6);
    for (NSUInteger i = 0; i < 3; i++) {
        simd_float2 point = outline[i];
        outline[i] = outline[5-i];
        outline[5-i] = point;
    }
    HCheckRoof(outline, LCContourTriangles(outline, 6), 6);

    NSURL *root = HDataDirectory();
    for (NSString *name in @[@"district.json", @"buildings.json", @"roads.json", @"Facades", @"Traffic"]) {
        HCheck(![files fileExistsAtPath:[root URLByAppendingPathComponent:name].path]);
    }
    HCheck(HMapPackages(root).count == 0);
    NSArray<NSURL *> *packages = HMapPackages([root URLByAppendingPathComponent:@"maps"]);
    HCheck(packages.count == 1 && [packages.firstObject.lastPathComponent isEqual:@"smena"]);
    NSArray<NSString *> *entries = [files contentsOfDirectoryAtPath:packages.firstObject.path error:NULL];
    HCheck(entries != nil);
    for (NSString *name in entries) HCheck(![name hasSuffix:@".mesh"] && ![name hasSuffix:@".scn"]);
}
