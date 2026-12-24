#import "../src/LCBuilding.h"

static void ReviewRequire(BOOL ok, NSString *message) { if (!ok) [NSException raise:NSInternalInconsistencyException format:@"%@", message]; }

static NSString *ExpectedTrade(NSString *business) {
    NSDictionary *names = @{@"sports":@"sports", @"gift":@"gifts", @"ice_cream":@"ice cream",
                            @"coffee":@"coffee", @"bicycle":@"bicycle", @"market":@"market"};
    return names[business];
}

static BOOL MatchesBox(LCRegionalBuilding *plan, NSArray *box) {
    return fabsf(plan.low.x - [box[0] floatValue]) < .16f && fabsf(plan.low.z - [box[1] floatValue]) < .16f &&
           fabsf(plan.high.x - [box[2] floatValue]) < .16f && fabsf(plan.high.z - [box[3] floatValue]) < .16f;
}

static BOOL HasSlot(LCMesh *mesh, NSInteger slot) {
    for (LCMeshGroup *group in mesh.groups) if (group.slot == slot) return YES;
    return NO;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        ReviewRequire(argc == 3 || argc == 4, @"Usage: PavilionReview MAP AUTHORED_JSON [TEXTURE_DIRECTORY]");
        if (argc == 4) LCSetBuildingTextureDirectory([NSURL fileURLWithPath:@(argv[3]) isDirectory:YES]);
        NSError *error = nil;
        NSURL *planFile = [[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES] URLByAppendingPathComponent:@"buildings.plan"];
        LCRegionalPlans *plans = [[LCRegionalPlans alloc] initWithData:[NSData dataWithContentsOfURL:planFile] error:&error];
        ReviewRequire(plans != nil && !error, @"Cannot load actual pavilion building plan");
        LCSurveyGrid grid;
        ReviewRequire(LCSurveyGridInit(&grid, plans.low), @"Invalid building grid");
        NSDictionary *authored = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[2])] options:0 error:NULL];
        NSArray *pavilions = authored[@"publicPavilions"];
        ReviewRequire(pavilions.count == 6, @"Expected six authored public pavilions");
        NSArray *bays = LCArchitectureCatalog()[@"bays"];
        NSArray *generic = LCStorefronts(@"");
        NSUInteger old = 0;
        for (NSDictionary *bay in bays) {
            if (![bay[@"kind"] isEqual:@"shop"] || [bay[@"tradeOnly"] boolValue]) continue;
            ReviewRequire(old < generic.count && [((LCStorefrontPhoto *)generic[old]).name isEqual:bay[@"name"]], @"Generic legacy storefront order changed");
            ++old;
        }
        ReviewRequire(old == 78 && generic.count == old, @"Legacy generic storefront pool changed");
        NSMutableArray<LCRegionalBuilding *> *found = [NSMutableArray array];
        NSMutableSet<NSString *> *required = [NSMutableSet set];
        for (NSDictionary *row in pavilions) {
            NSString *trade = ExpectedTrade(row[@"business"]);
            ReviewRequire(trade.length && ![required containsObject:trade], @"Unknown or duplicate authored pavilion category");
            [required addObject:trade];
            NSArray *photos = LCStorefronts(trade);
            ReviewRequire(photos.count, @"No exact pavilion photo category");
            NSMutableSet<NSNumber *> *allowed = [NSMutableSet set];
            for (LCStorefrontPhoto *photo in photos) {
                ReviewRequire([bays[photo.slot-LCMeshBayStart()][@"trades"] containsObject:trade], @"Category resolved to unrelated generic photo");
                [allowed addObject:@(photo.slot)];
            }
            LCRegionalBuilding *pavilion = nil;
            NSArray *box = row[@"box"];
            for (NSInteger key = 0; key < LCSurveyGridCount(grid); ++key) {
                for (LCRegionalBuilding *plan in [plans plansForKey:key error:NULL]) {
                    if (!MatchesBox(plan, box)) continue;
                    ReviewRequire(!pavilion, @"Duplicate pavilion footprint");
                    pavilion = plan;
                }
            }
            ReviewRequire(pavilion && pavilion.floors == 1 && pavilion.use == LCBuildingUseRetail && ![found containsObject:pavilion], @"Actual pavilion not found");
            [found addObject:pavilion];
            NSUInteger named = 0, tenantWalls = 0, doors = 0, signs = 0, unassigned = 0;
            NSMutableSet<NSNumber *> *selected = [NSMutableSet set];
            for (LCBuildingWall *wall in pavilion.walls) {
                NSArray *tenants = wall.mainFront ? pavilion.facade.shops : wall.shops;
                for (LCBuildingShop *tenant in tenants) {
                    ++named;
                    ReviewRequire([tenant.name.lowercaseString isEqual:trade], @"Cooked pavilion tenant name incorrect");
                }
                if (tenants.count) ++tenantWalls;
                if (!wall.streetFront && !wall.front.openings.count) continue;
                NSData *data = LCStreetTiles(pavilion, wall);
                const LCStreetTile *tiles = data.bytes;
                for (NSUInteger i=0; i<data.length/sizeof(*tiles); ++i) {
                    LCStreetTile tile = tiles[i];
                    LCBuildingOpening *opening=wall.front.openings.firstObject;
                    BOOL door=opening && fabsf(tile.area.l-opening.left)<.01f && fabsf(tile.area.r-opening.right)<.01f && fabsf(tile.area.t-wall.front.lintel)<.01f;
                    if(door) ++doors;
                    if(tile.marquee.depth>0) {++signs; ReviewRequire(tile.area.b>=wall.front.lintel, @"Sign intersects actual door");}
                    for(NSUInteger j=0;j<i;j++) {
                        LCFacadeRect a=tiles[j].area,b=tile.area;
                        ReviewRequire(fminf(a.r,b.r)<=fmaxf(a.l,b.l)+.001f || fminf(a.t,b.t)<=fmaxf(a.b,b.b)+.001f,@"Front crop overlaps another real tile");
                    }
                    if (!LCMeshIsStorefront(tile.slot)) continue;
                    ReviewRequire(tenants.count > 0, @"Unassigned pavilion side displays unrelated storefront");
                    NSDictionary *source=bays[tile.slot-LCMeshBayStart()];
                    ReviewRequire([allowed containsObject:@(tile.slot)] || (door && [trade isEqual:@"sports"] && [source[@"name"] isEqual:@"cc0-tide-cafe"]), @"Wrong photographic tenant on actual pavilion wall");
                    float photoAspect=[source[@"aspect"] floatValue]*fabsf(tile.uvSize.x)/tile.uvSize.y;
                    float worldAspect=LCFacadeRectWidth(tile.area)/LCFacadeRectHeight(tile.area);
                    ReviewRequire(fabsf(worldAspect/photoAspect-1)<.01f,@"Pavilion crop is stretched");
                    [selected addObject:@(tile.slot)];
                }
                if (!tenants.count) ++unassigned;
            }
            ReviewRequire(named == 1 && tenantWalls == 1 && doors == 1 && signs == 1 && selected.count > 0, @"Pavilion lacks real tenant, address or category photos");
            for (NSNumber *v in @[@(LCBuildingDetailClose), @(LCBuildingDetailFlat), @(LCBuildingDetailSkyline)]) {
                LCBuildingOutput *geometry = LCBuildingGenerateAtDetail(@[pavilion], (LCBuildingDetail)v.integerValue);
                for (NSNumber *slot in selected)
                    ReviewRequire(HasSlot(geometry.shell, slot.integerValue) || HasSlot(geometry.street, slot.integerValue), @"LOD lost actual selected pavilion photo");
            }
            NSMutableArray *names = [NSMutableArray array];
            for (NSNumber *slot in selected) [names addObject:bays[slot.integerValue-LCMeshBayStart()][@"name"]];
            printf("PASS %s: %lu named wall, %lu actual entrance tile(s), %lu unassigned faces, photos %s\n",trade.UTF8String,(unsigned long)tenantWalls,(unsigned long)doors,(unsigned long)unassigned,[[names componentsJoinedByString:@", "] UTF8String]);
        }
        ReviewRequire(found.count == 6 && required.count == 6, @"Incomplete exact pavilion review");
        puts("PASS: six real pavilions, exactly one sign and one true surveyed door, all non-overlapping photo crops at original aspect, preserved 78 legacy generic choices, all detail levels.");
    }
}
