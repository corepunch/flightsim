#import "Review.h"

static LCMesh *Patch(float x,float z,float width,NSInteger slot) {
    LCMeshBatch *m=[LCMeshBatch new];
    simd_float3 p[]={{x,3,z},{x,3,z+width},{x+width,3,z+width},{x+width,3,z}};
    for (int i=0;i<4;++i) [m vertex:p[i] normal:(simd_float3){0,1,0} uv:p[i].xz light:1];
    [m quad:slot];
    return m.mesh;
}
static void CheckOutside(LCMesh *mesh,simd_float2 low,simd_float2 high) {
    const float *v=mesh.vertices.bytes;
    for (NSUInteger i=0;i<mesh.vertices.length/(8*sizeof(float));++i) {
        const float *p=v+8*i;
        ReviewRequire(!(p[0]>low.x && p[0]<high.x && p[2]>low.y && p[2]<high.y),
                      @"Visual horizon intrudes into the playable map");
        simd_float3 n={p[3],p[4],p[5]};
        ReviewRequire(isfinite(p[1]) && fabsf(simd_length(n)-1)<.01f,@"Invalid horizon height/normal");
    }
}
static NSDictionary *EdgeProfile(LCMesh *mesh,float x) {
    NSMutableDictionary *profile=[NSMutableDictionary dictionary];
    const float *v=mesh.vertices.bytes;
    for (NSUInteger i=0;i<mesh.vertices.length/(8*sizeof(float));++i) {
        const float *p=v+8*i;
        if (p[0]==x && p[2]<=-100 && p[1]>2.5f) profile[@(p[2])]=@(p[1]);
    }
    return profile;
}
static void Synthetic(void) {
    simd_float2 low={-100,-100},high={100,100};
    LCMesh *left=LCLandHorizon(Patch(-50,-100,50,LCMeshLawn),low,high);
    LCMesh *right=LCLandHorizon(Patch(0,-100,50,LCMeshLawn),low,high);
    ReviewRequire(left && right,@"No dry edge continuation");
    CheckOutside(left,low,high);CheckOutside(right,low,high);
    NSDictionary *a=EdgeProfile(left,0),*b=EdgeProfile(right,0);
    ReviewRequire(a.count==8 && [a isEqualToDictionary:b],@"Adjacent dry tiles disagree at extended seam");
    ReviewRequire([a[@-100] floatValue]==3 && [a[@-1300] floatValue]>3,@"Edge height mismatch or no distant terrain");
    ReviewRequire(!LCLandHorizon(Patch(-50,-50,50,LCMeshLawn),low,high),@"Interior tile has a horizon");
    LCMesh *corner=LCLandHorizon(Patch(-100,-100,50,LCMeshSand),low,high);
    CheckOutside(corner,low,high);
    const float *v=corner.vertices.bytes;
    BOOL diagonal=NO,skirt=NO;
    for (NSUInteger i=0;i<corner.vertices.length/(8*sizeof(float));++i) {
        const float *p=v+8*i;
        diagonal|=(p[0]==-1300 && p[2]==-1300);
        skirt|=(fabsf(p[1]+.06f)<.001f);
    }
    ReviewRequire(diagonal && skirt,@"Missing sealed corner/coast skirt");
    LCMesh *water=Patch(0,-100,50,LCMeshWater);
    ReviewRequire(!LCLandHorizon(water,low,high) && LCCoastHorizon(water,low,high),
                  @"Dry extension altered the existing water path");
    simd_float2 outerLow={-300,-300},outerHigh={300,300};
    NSDictionary *recipe=LCIndustrialHorizonRecipe(@{@"regions":@[@[@3,@-200,@200]],
        @"warehouses":@[@[@3,@0,@45,@26,@22,@11,@3,@0]]},outerLow,outerHigh);
    LCMesh *shed=LCIndustrialHorizonBuildings(Patch(-50,200,100,1),outerLow,outerHigh,recipe);
    ReviewRequire(shed!=nil,@"Actual complete industrial dry frontage lost its backdrop");
    CheckOutside(shed,outerLow,outerHigh);
    NSUInteger tris=0;for(LCMeshGroup *g in shed.groups){
        ReviewRequire(g.slot==11||LCMeshIsFittedFacade(g.slot),@"Industrial horizon uses untextured material");
        tris+=g.indices.length/sizeof(uint32_t)/3;
    }
    ReviewRequire(tris==14,@"Industrial warehouse exceeds its 14-triangle envelope");
    ReviewRequire(!LCIndustrialHorizonBuildings(Patch(-50,200,100,LCMeshWater),outerLow,outerHigh,recipe)&&
                  !LCIndustrialHorizonBuildings(Patch(-50,250,50,1),outerLow,outerHigh,recipe),
                  @"Warehouse placed on wet or partial frontage");
    LCMesh *backdrop=LCIndustrialLandHorizon(Patch(-50,200,100,1),outerLow,outerHigh,recipe);
    for(LCMeshGroup *g in backdrop.groups)if(g.slot==1){
        const uint32_t *ids=g.indices.bytes;const float *v=backdrop.vertices.bytes;
        for(NSUInteger i=0;i<g.indices.length/sizeof(*ids);++i)
            ReviewRequire(v[8*ids[i]+2]<=324.01f,@"Fictional road pavement continues into industrial background");
    }
    NSDictionary *woods=LCWoodlandHorizonRecipe(@{@"regions":@[@[@2,@-200,@200]],
        @"trees":@[@[@2,@-20,@44,@1.2,@0,@.4]]},outerLow,outerHigh);
    LCMesh *base=Patch(-50,-300,100,1);
    LCMesh *forest=LCWoodlandLandHorizon(base,outerLow,outerHigh,nil,woods);
    NSArray *trees=LCWoodlandHorizonTrees(base,forest,outerLow,outerHigh,woods);
    ReviewRequire(woods && trees.count==1 && [trees[0][0] floatValue]==-20 &&
                  [trees[0][2] floatValue]==-344,@"Expected one actual dry, planted far tree");
    CheckOutside(forest,outerLow,outerHigh);
    ReviewRequire([trees[0][1] floatValue]>3,@"Planted tree ignores raised visual terrain");
    ReviewRequire(!LCWoodlandHorizonTrees(Patch(-50,-300,100,LCMeshWater),forest,outerLow,outerHigh,woods).count &&
                  !LCWoodlandHorizonTrees(Patch(-50,-300,100,LCMeshSand),forest,outerLow,outerHigh,woods).count,
                  @"Woodland wrongly occupies coast");
    LCMesh *sand=Patch(-50,-300,100,LCMeshSand);
    ReviewRequire([LCWoodlandLandHorizon(sand,outerLow,outerHigh,nil,woods).vertices
                   isEqualToData:LCLandHorizon(sand,outerLow,outerHigh).vertices],@"Changed actual beach geometry");
    LCMesh *aForest=LCWoodlandLandHorizon(Patch(-50,-300,50,1),outerLow,outerHigh,nil,woods);
    LCMesh *bForest=LCWoodlandLandHorizon(Patch(0,-300,50,1),outerLow,outerHigh,nil,woods);
    ReviewRequire([EdgeProfile(aForest,0) isEqualToDictionary:EdgeProfile(bForest,0)]&&
                  [EdgeProfile(aForest,0)[@-300] floatValue]==3,@"Woodland changed actual seam or adjoining tile profile");
    NSMutableArray *over=[NSMutableArray array];
    for(int i=0;i<9;i++)[over addObject:@[@2,@-20,@44,@1.2,@0,@.4]];
    ReviewRequire(!LCWoodlandHorizonRecipe(@{@"regions":woods[@"regions"],@"trees":over},outerLow,outerHigh),
                  @"Woodland budget accepts >8 trees per tile");
    for(LCMeshGroup *g in forest.groups)if(g.slot==1){
        const uint32_t *ids=g.indices.bytes;const float *v=forest.vertices.bytes;
        for(NSUInteger i=0;i<g.indices.length/sizeof(*ids);++i)
            ReviewRequire(v[8*ids[i]+2]>=-324.01f,@"Fictional road strip extends beyond 24m into the woods");
    }
    puts("PASS: woodland exact seam, real sampled ground, dry-only tree placement and coast exclusion, 8/tile budget.");
    puts("PASS: industrial horizon warehouse 14 textured triangles; wet/partial frontage rejected; fictional road strip ends at 24m.");
    puts("PASS: exact source edge, cross-tile seam, corner, dry/wet skirt, water-only and interior margins.");
}
int main(int argc,const char *argv[]) {
    @autoreleasepool {
        Synthetic();
        if (argc<2) return 0;
        HWorld *world=ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);
        LCCityMap *city=(LCCityMap *)world.city;
        LCSurveyGrid grid=city.grid;
        NSDictionary *layout=LCReadCityJSON(city.directory,@"layout.json",nil);
        NSDictionary *recipe=LCIndustrialHorizonRecipe(layout[@"industrialHorizon"],city.low,city.high);
        NSDictionary *woods=LCWoodlandHorizonRecipe(layout[@"woodlandHorizon"],city.low,city.high);
        NSInteger tiles=0,triangles=0,maxTriangles=0,industrial=0,industrialTiles=0,maxIndustrial=0,
                  woodland=0,woodlandTiles=0,maxWoodland=0;
        for (NSInteger z=0;z<grid.rows;++z) for (NSInteger x=0;x<grid.columns;++x) {
            if (x && z && x+1<grid.columns && z+1<grid.rows) continue;
            NSError *error=nil;
            LCMesh *base=[city terrainMesh:LCSurveyGridKey(grid,x,z) detail:NO error:&error];
            ReviewRequire(base && !error,@"Cannot read actual boundary tile");
            LCMesh *outside=LCWoodlandLandHorizon(base,city.low,city.high,recipe,woods);
            if (!outside) continue;
            CheckOutside(outside,city.low,city.high);
            NSInteger count=0;
            for (LCMeshGroup *g in outside.groups) count+=g.indices.length/sizeof(uint32_t)/3;
            maxTriangles=MAX(maxTriangles,count);triangles+=count;++tiles;
            NSArray *trees=LCWoodlandHorizonTrees(base,outside,city.low,city.high,woods);
            if(trees.count){
                woodland+=trees.count;++woodlandTiles;maxWoodland=MAX(maxWoodland,(NSInteger)trees.count);
                ReviewRequire([trees isEqualToArray:LCWoodlandHorizonTrees(base,outside,city.low,city.high,woods)],
                              @"Repeated tile load changed woodland transforms");
                for(NSArray *row in trees){
                    simd_float2 p={[row[0] floatValue],[row[2] floatValue]};
                    ReviewRequire(![city contains:p margin:0]&&isfinite([row[1] floatValue]),@"Woodland tree inside gameplay");
                }
            }
            LCMesh *sheds=LCIndustrialHorizonBuildings(base,city.low,city.high,recipe);
            if(sheds){
                CheckOutside(sheds,city.low,city.high);
                NSInteger n=0;for(LCMeshGroup *g in sheds.groups){
                    ReviewRequire(g.slot==11||LCMeshIsFittedFacade(g.slot),@"Backdrop lacks photo material");
                    n+=g.indices.length/sizeof(uint32_t)/3;
                }
                industrial+=n;++industrialTiles;maxIndustrial=MAX(maxIndustrial,n);
                LCMesh *again=LCIndustrialHorizonBuildings(base,city.low,city.high,recipe);
                ReviewRequire([sheds.vertices isEqualToData:again.vertices],@"Backdrop changed across identical tile loads");
            }
        }
        printf("Actual dry margin: %ld tiles, %ld visual triangles, max %ld/tile. No playable geometry.\n",
               (long)tiles,(long)triangles,(long)maxTriangles);
        ReviewRequire(tiles>0 && maxTriangles<3000,@"Excessive boundary geometry");
        if(woods){
            LCPlantCatalog *plants=[[LCPlantCatalog alloc] initWithRoots:city.roots];
            NSInteger farCount=0;
            for(int i=0;i<3;i++){
                SCNGeometry *far=[plants distantTree:i];
                ReviewRequire(ReviewTriangles(far)==40&&far.materials.count==2,@"Woodland uses non-far tree geometry");
                for(SCNMaterial *material in far.materials)ReviewRequire(material.diffuse.contents!=nil,@"Woodland lacks photo texture");
                farCount=40;
            }
            printf("Actual woodland extension: %ld trees in %ld tiles, %ld triangles, max %ld/tile. No gameplay geometry.\n",
                   (long)woodland,(long)woodlandTiles,(long)(woodland*farCount),(long)(maxWoodland*farCount));
            ReviewRequire(woodland>100&&woodland<=[woods[@"trees"] count]&&woodland<=256&&maxWoodland<=8,
                          @"Missing useful trees or woodland budget exceeded");
        }
        if(recipe){
            printf("Actual industrial visual extension: %ld tiles, %ld triangles, max %ld/tile. No gameplay geometry.\n",
                   (long)industrialTiles,(long)industrial,(long)maxIndustrial);
            ReviewRequire(industrial>200&&industrial<=14*[recipe[@"warehouses"] count]&&maxIndustrial<=28,
                          @"Missing industrial silhouette or excessive geometry");
        }
    }
    return 0;
}
