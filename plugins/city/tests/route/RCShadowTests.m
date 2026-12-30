#import "Route.h"
#import "LCBuilding.h"

static void Check(BOOL ok, NSString *message) {
    if (!ok) [NSException raise:@"RCShadowTests" format:@"%@", message];
}

static void CheckClosedBatch(RCShadowMesh *mesh) {
    RCShadowBatch *batch = [[RCShadowBatch alloc] initWithSun:(simd_float3){.3f, 1, .2f}];
    [batch add:mesh transform:matrix_identity_float4x4];
    Check(batch.isClosed, @"Closed caster batch was not reported closed");
}

int main(void) { @autoreleasepool {
    const simd_float2 quad[] = {{0,0},{1,0},{1,1},{0,1}};
    const uint16_t quadRoof[] = {0,1,2, 0,2,3};
    CheckClosedBatch([RCShadowMesh prism:quad count:4 roof:quadRoof count:6 top:1 bottom:0]);

    const simd_float2 junction[] = {
        {1,1},{1,0},{3,0},{3,1},{4,1},{4,3},
        {3,3},{3,4},{1,4},{1,3},{0,3},{0,1}
    };
    const uint16_t junctionRoof[] = {
        0,11,10, 0,10,9, 0,8,7, 0,7,6, 0,6,5,
        5,4,3, 0,5,3, 0,3,2, 2,1,0
    };
    CheckClosedBatch([RCShadowMesh prism:junction count:12 roof:junctionRoof count:27 top:1 bottom:0]);

    const simd_float3 openPoints[] = {{0,0,0},{1,0,0},{0,1,0}};
    const RCFace openFace[] = {{0,1,2}};
    BOOL rejected = NO;
    @try { [RCShadowMesh points:openPoints count:3 faces:openFace count:1 closed:YES]; }
    @catch (NSException *exception) { rejected = YES; }
    Check(rejected, @"Open mesh was accepted as a closed caster");
    CheckClosedBatch([RCShadowMesh points:openPoints count:3 faces:openFace count:1 closed:NO]);

    NSError *error = nil;
    NSString *path = @"games/harbor-district/data/maps/smena/buildings.plan";
    LCRegionalPlans *plans = [[LCRegionalPlans alloc] initWithData:[NSData dataWithContentsOfFile:path] error:&error];
    Check(plans != nil && error == nil, @"Could not load regional plans");
    LCSurveyGrid grid = {0};
    Check(LCSurveyGridInit(&grid, plans.low), @"Could not initialize survey grid");
    NSUInteger count = 0;
    for (NSInteger key = 0; key < LCSurveyGridCount(grid); ++key) @autoreleasepool {
        NSArray<LCRegionalBuilding *> *buildings = [plans residentPlansForKey:key error:&error];
        Check(buildings != nil && error == nil, @"Could not read resident plans");
        for (LCRegionalBuilding *plan in buildings) {
            CheckClosedBatch([RCShadowMesh prism:plan.outline.bytes count:plan.outline.length / sizeof(simd_float2)
                                            roof:plan.roof.bytes count:plan.roof.length / sizeof(uint16_t)
                                             top:plan.top bottom:plan.bottom]);
            ++count;
        }
    }
    Check(count > 0, @"Survey grid contained no building plans");
    printf("Verified %zu building shells and shadow volumes\n", count);
    return 0;
} }
