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
            // The sunlit curb lip has a 1.3 gain in TerrainPlan.
            NSCAssert(light>=0 && light<=(!walls && slot==3 ? 1.3f : 1),@"Invalid exposure");
            shaded |= light<.95f;
            open |= light>.95f;
        }
    }
    NSCAssert(shaded && open,@"Missing contact shading");
}

int main(void) {
    @autoreleasepool {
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
