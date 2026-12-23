#import "Review.h"

static void CheckMesh(LCMesh *mesh, BOOL walls) {
    const vector_float4 *colors = mesh.colors.bytes;
    NSUInteger count = mesh.colors.length/sizeof(*colors);
    NSCAssert(count && count==mesh.vertices.length/LCMeshStride,@"Invalid color stream");
    BOOL shaded = NO, open = NO;
    for (LCMeshGroup *group in mesh.groups) {
        NSInteger slot = group.slot;
        if (walls && !(slot>=12 && slot<=27) && !LCMeshIsFittedFacade(slot) && !LCMeshIsElevation(slot)) continue;
        const uint32_t *indices = group.indices.bytes;
        for (NSUInteger i=0; i<group.indices.length/sizeof(*indices); i++) {
            NSCAssert(indices[i]<count,@"Invalid vertex index");
            float light = colors[indices[i]].x;
            NSCAssert(light>=0 && light<=1,@"Invalid exposure");
            shaded |= light<.95f;
            open |= light>.95f;
        }
    }
    NSCAssert(shaded && open,@"Missing contact shading");
}

// Optional exhaustive check; use with a production VTP4 pack to compare
// emitted topology, exposure range and streaming cost across every cell.
static int Sweep(const char *path) {
    NSError *error=nil;
    NSData *data=[NSData dataWithContentsOfFile:@(path)];
    LCTerrainPlan *p=[[LCTerrainPlan alloc] initWithData:data error:&error];
    NSCAssert(p,@"Invalid terrain: %@",error);
    NSInteger tiles=p.grid.columns*p.grid.rows;
    NSUInteger triangles=0, vertices=0;
    CFTimeInterval start=CACurrentMediaTime();
    for (NSInteger key=0;key<tiles;++key) @autoreleasepool {
        LCMesh *mesh=[p mesh:key detail:NO error:&error];
        NSCAssert(mesh,@"Failed to mesh cell %ld: %@",(long)key,error);
        NSUInteger count=mesh.colors.length/sizeof(simd_float4);
        const simd_float4 *c=mesh.colors.bytes;
        for (NSUInteger i=0;i<count;++i) NSCAssert(c[i].x>=0 && c[i].x<=1,@"Invalid ambient visibility");
        for (LCMeshGroup *g in mesh.groups) triangles+=g.indices.length/(3*sizeof(uint32_t));
        vertices+=count;
    }
    printf("tiles=%ld triangles=%lu vertices=%lu mesh_seconds=%.2f\n",
           (long)tiles,(unsigned long)triangles,(unsigned long)vertices,CACurrentMediaTime()-start);
    return 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc==3 && !strcmp(argv[1],"--sweep")) return Sweep(argv[2]);
        NSError *error = nil;
        HSurvey *survey = [[HSurvey alloc] initWithDirectory:nil error:&error];
        LCCityMap *city = (LCCityMap *)survey.city;
        NSCAssert(city,@"Cannot open survey: %@",error);
        HarborAOBox box = {{0,0,-1},{1,2,1}}, boxes[] = {box,box};
        simd_float3 near = {-.1f,0,0}, up = {0,1,0}, far = {-2,0,0};
        float shadow = HarborContactVisibility(near,up,boxes,1);
        NSCAssert(shadow<1 && shadow==HarborContactVisibility(near,up,boxes,2),@"Overlapping contact shadows");
        NSCAssert(HarborContactVisibility(far,up,boxes,1)==1,@"Contact falloff");
        for (int x=50;x<=150;x+=100) {
            simd_int2 cell=[city cell:(simd_float2){x,50}];
            NSInteger key=LCSurveyGridKey(city.grid,cell.x,cell.y);
            NSArray *plans = [city.architecture plansForKey:key error:&error];
            NSCAssert(plans,@"Invalid survey: %@",error);
            CheckMesh([city terrainMesh:key detail:NO error:&error],NO);
            for (LCBuildingDetail level=LCBuildingDetailSkyline; level<=LCBuildingDetailClose; level++)
                CheckMesh(LCBuildingGenerateAtDetail(plans,level).shell,YES);
        }
        puts("PASS: contact falloff, overlapping solids, street visibility and near and distant wall shading.");
    }
}
