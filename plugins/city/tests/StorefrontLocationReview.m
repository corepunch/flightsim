#import "Review.h"

// Locate an actual selected photo in the streamed production survey.
// Output is ready to copy as SurveyReview --view arguments.
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        ReviewRequire(argc == 3, @"Expected MAP_DIRECTORY PHOTO_NAME");
        NSURL *directory = [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        NSString *photoName = @(argv[2]);
        HWorld *world = ReviewWorld(directory);
        LCCityMap *city = (LCCityMap *)world.city;
        NSArray *bays = LCArchitectureCatalog()[@"bays"];
        NSInteger slot = -1;
        for (NSInteger i=0; i<(NSInteger)bays.count; ++i)
            if ([bays[i][@"name"] isEqual:photoName]) slot = LCMeshBayStart()+i;
        ReviewRequire(slot >= 0, @"Unknown photo");
        NSUInteger count=0;
        NSMutableSet *seen = [NSMutableSet set];
        for (NSInteger key=0; key<LCSurveyGridCount(city.grid); ++key) {
            NSError *error;
            NSArray *plans = [city.architecture plansForKey:key error:&error];
            ReviewRequire(plans != nil, error.localizedDescription);
            for (LCRegionalBuilding *plan in plans) for (LCBuildingWall *wall in plan.walls) {
                if (!wall.streetFront || ![wall hasBase:plan]) continue;
                NSData *data = LCStreetTiles(plan,wall);
                const LCStreetTile *tiles = data.bytes;
                simd_float2 along = wall.along, outward = {along.y,-along.x};
                for (NSUInteger j=0; j<data.length/sizeof(*tiles); ++j) {
                    LCStreetTile tile = tiles[j];
                    if (tile.slot != slot) continue;
                    float width = LCFacadeRectWidth(tile.area), height = LCFacadeRectHeight(tile.area);
                    if (width < 2) continue;
                    simd_float2 center = wall.start+along*((tile.area.l+tile.area.r)/2)+outward*LCStreetProjection(plan,wall);
                    NSString *token=[NSString stringWithFormat:@"%.2f %.2f",center.x,center.y];
                    if ([seen containsObject:token]) continue;
                    [seen addObject:token];
                    for (int i=0;i<2;++i) {
                        simd_float2 p=center+outward*MAX(4.0f,width*.94f)+along*(i?1:-1)*width*.61f;
                        if (![city contains:p margin:0]) continue;
                        float bed=[city bed:p], eyes=bed+1.85f, look=tile.area.b+height*.56f;
                        if ([city blocks:p radius:.4f altitude:eyes travelHeight:nil]) continue;
                        BOOL clear=YES;
                        for (float t=.12f;t<=.8f;t+=.08f) {
                            if ([city blocks:simd_mix(p,center,(simd_float2){t,t}) radius:.15f altitude:eyes+(look-eyes)*t travelHeight:nil]) clear=NO;
                        }
                        if (!clear) continue;
                        printf("%s%lu_%d %.3f %.3f %.3f %.3f %.3f %.3f # width %.2f height %.2f cell %ld\n",
                               photoName.UTF8String,(unsigned long)count,i,p.x,eyes,p.y,center.x,look,center.y,width,height,(long)key);
                    }
                    ++count;
                }
            }
        }
        printf("Matched %lu unique photo positions.\n",(unsigned long)count);
        ReviewRequire(count>0,@"Photo was not selected anywhere in the map");
    }
}
