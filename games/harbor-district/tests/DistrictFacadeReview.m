#import "Checks.h"

static BOOL Habitat(LCRegionalBuilding *p) {
    NSDictionary *art=LCDistrictArtProfile(p.districtArt);
    return p.districtArt && !p.open && !LCDetachedUse(p.use) && p.use!=LCBuildingUseGarage && p.use!=LCBuildingUseSkybridge &&
        (p.style!=LCBuildingStyleFactory || [art[@"industrialPanels"] count]);
}
static NSUInteger Triangles(LCBuildingOutput *mesh) {
    NSUInteger n=0;
    LCMesh *parts[]={mesh.shell,mesh.upper,mesh.street,mesh.balconies};
    for(int i=0;i<4;i++)for(LCMeshGroup *g in parts[i].groups)n+=g.indices.length/12;
    return n;
}
int main(int argc,const char *argv[]) {
    @autoreleasepool {
        HCheck(argc==2);
        LCCityMap *city=HTestCity();
        NSMutableDictionary *counts=[NSMutableDictionary dictionary],*families=[NSMutableDictionary dictionary];
        NSMutableArray *detail=[NSMutableArray array];
        NSUInteger windows=0,plans=0,profiled=0,upperVolumes=0,localVolumes=0;
        for(NSInteger cell=0;cell<LCSurveyGridCount(city.grid);cell++) @autoreleasepool {
            NSError *error=nil;
            NSArray<LCRegionalBuilding *> *rows=[city.architecture plansForKey:cell error:&error];HCheck(rows&&!error);
            for(LCRegionalBuilding *p in rows) {
                plans++;
                NSDictionary *profile=LCDistrictArtProfile(p.districtArt);
                NSString *region=profile[@"name"]?:@"legacy";
                counts[region]=@([counts[region] unsignedIntegerValue]+1);
                if(p.districtArt)profiled++;
                if(p.open||LCDetachedUse(p.use)||p.use==LCBuildingUseGarage||p.use==LCBuildingUseSkybridge||p.floors<2)continue;
                LCPhotoSource *source=p.photographicSource;
                HCheck(source&&source.levels>0);
                NSString *family=LCPhotoSeries(source.record.name);
                if(!families[region])families[region]=[NSMutableDictionary dictionary];
                NSMutableDictionary *freq=families[region];freq[family]=@([freq[family] unsignedIntegerValue]+1);
                NSMutableSet *allowed=[NSMutableSet set];
                if(profile)for(NSString *field in @[@"upper",@"office",@"tower"])[allowed addObjectsFromArray:profile[field]];
                if(Habitat(p)) {upperVolumes++;localVolumes+=[allowed containsObject:family];}
                for(LCBuildingWall *wall in p.walls) {
                    for(LCBuildingRun *run in wall.runs) {
                        if(!run.count)continue;
                        for(NSInteger f=MAX(1,[wall firstFloor:p]);f<p.floors;) {
                            NSRange range=[wall exposure:p floor:f];
                            if(range.location==NSNotFound||!range.length){f++;continue;}
                            NSArray<LCPhotoTile *> *tiles=LCPhotoElevationTiles(p,run,range);
                            for(LCPhotoTile *tile in tiles) {
                                HCheck(tile.source==source);
                                if(tile.masonry)continue;
                                LCPlate *plate=LCPhotoElevationPlate(tile,LCBuildingDetailClose);
                                const LCPlateOpening *all=plate.openings.bytes;
                                for(NSUInteger i=0;i<plate.openings.length/sizeof(*all);i++) {
                                    LCWindowBay opening=all[i].bay,actual;
                                    HCheck(LCBuildingWallWindow(wall,LCFacadeRectCenter(opening.rect),p,&actual));
                                    HCheck([LCFacadeRectKey(actual.rect) isEqual:LCFacadeRectKey(opening.rect)]);
                                    HCheck(actual.rect.b>=tile.area.b-.002f && actual.rect.t<=tile.area.t+.002f);
                                    windows++;
                                }
                            }
                            f=MAX(f+1,(NSInteger)NSMaxRange(range));
                        }
                    }
                }
                // Keep the original stable sample, plus every actual tall
                // building (where long aperture/rail repeats can cost most).
                // Before/after identity and membership are independent of art.
                BOOL hashSample=p.seed%23==0;
                if(hashSample||p.floors>=8) @autoreleasepool {
                    NSMutableArray *tris=[NSMutableArray array];
                    for(NSInteger lod=0;lod<3;lod++)[tris addObject:@(Triangles(LCBuildingGenerateAtDetail(@[p],(LCBuildingDetail)lod)))];
                    [detail addObject:@{@"seed":@(p.seed),@"cell":@(cell),@"family":family,@"profile":region,@"triangles":tris,@"hashSample":@(hashSample)}];
                }
            }
        }
        if(profiled) {HCheck(counts.count==26 && upperVolumes && localVolumes>=upperVolumes*.97);}
        HCheck(plans>=1400 && windows>=20000 && detail.count>=10);
        NSDictionary *result=@{@"plans":@(plans),@"profiled":@(profiled),@"windows":@(windows),@"upperVolumes":@(upperVolumes),@"localVolumes":@(localVolumes),@"counts":counts,@"families":families,@"samples":detail};
        NSData *bytes=[NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:NULL];
        HCheck([bytes writeToFile:@(argv[1]) atomically:YES]);
        printf("PASS actual native district families: %lu buildings, %lu profiled, %lu measured photo opening hit checks, %lu/%lu local upper portfolios, %lu sampled actual LOD meshes\n",(unsigned long)plans,(unsigned long)profiled,(unsigned long)windows,(unsigned long)localVolumes,(unsigned long)upperVolumes,(unsigned long)detail.count);
    }
    return 0;
}
