#import "LCScene.h"

// Use the same packed wall records and decoder as a surveyed street.
static void Wall(NSMutableData *data, vector_float2 a, vector_float2 b, float top, BOOL front) {
    float span = simd_distance(a,b);
    float bounds[] = {a.x,a.y,b.x,b.y,0,top};
    uint8_t flags[] = {front ? 1 : 2,255,255,255,255};
    [data appendBytes:bounds length:sizeof(bounds)];
    [data appendBytes:flags length:sizeof(flags)];
    if (front) {
        float core[] = {0,0,2.4f}, depth = 0, opening[] = {span*.35f,span*.65f,.2f};
        uint8_t kind[] = {0,0}, door[] = {3,0,0,80};
        uint16_t count = 1;
        [data appendBytes:core length:sizeof(core)];
        [data appendBytes:kind length:sizeof(kind)];
        [data appendBytes:&depth length:sizeof(depth)];
        [data appendBytes:&count length:sizeof(count)];
        [data appendBytes:opening length:sizeof(opening)];
        [data appendBytes:door length:sizeof(door)];
    }
    float limits[] = {0,span};
    uint16_t bays = MAX(1,MIN((int)span+1,(int)roundf(span/3.35f)));
    [data appendBytes:limits length:sizeof(limits)];
    [data appendBytes:&bays length:sizeof(bays)];
    NSUInteger length = front ? bays : 2*bays, start = data.length;
    [data increaseLengthBy:length];
    memset((uint8_t *)data.mutableBytes+start,212,length);
}

static LCRegionalBuilding *DistrictPlan(float width, NSInteger floors, float height, NSString *style, NSString *use,
                                        uint32_t seed, BOOL side) {
    NSArray *styles = @[@"tenement",@"stucco",@"office",@"factory",@"weathered",@"modern",@"villa",@"historic"];
    NSNumber *kind = (@{@"enclosed":@0,@"retail":@1,@"hotel":@6,@"apartments":@8})[use];
    NSUInteger index = [styles indexOfObject:style];
    if (!isfinite(width) || width<=2 || width>UINT16_MAX || floors<2 || floors>40 || index==NSNotFound || !kind) return nil;
    float top = height>1 ? height : floors*3.45f;
    float depth = fminf(22,fmaxf(11,roundf(width*7.2f)/10));
    float levels[] = {-.2f,top,0};
    uint8_t flags[] = {(uint8_t)index,(uint8_t)floors,0,kind.unsignedCharValue};
    uint16_t counts[] = {1,4};
    uint16_t count = 4;
    vector_float2 corners[] = {{0,0},{width,0},{width,depth},{0,depth}};
    NSMutableData *data = [NSMutableData data];
    [data appendBytes:levels length:sizeof(levels)];
    [data appendBytes:&seed length:sizeof(seed)];
    [data appendBytes:flags length:sizeof(flags)];
    [data appendBytes:counts length:sizeof(counts)];
    [data appendBytes:&count length:sizeof(count)];
    [data appendBytes:corners length:sizeof(corners)];
    for (int i=0; i<4; i++) Wall(data,corners[i],corners[(i+1)%4],top,i==(side ? 2 : 0));
    LCMeshReader reader = {.data=data};
    return [[LCRegionalBuilding alloc] initWithReader:&reader];
}

SCNNode *LCSceneDistrict(float width, NSInteger floors, float height, NSString *style, NSString *use,
                         uint32_t seed, BOOL side, LCTextureCatalog *catalog, LCPalette *palette,
                         NSString * __autoreleasing *caption) {
    LCRegionalBuilding *plan = DistrictPlan(width,floors,height,style,use,seed,side);
    if (!plan) return nil;
    if (caption) {
        NSMutableArray *notes = [NSMutableArray array];
        LCBuildingRun *run = plan.walls[side ? 2 : 0].runs.firstObject;
        for (LCPhotoTile *tile in LCPhotoElevationTiles(plan,run,NSMakeRange(1,plan.floors-1))) {
            [notes addObject:[NSString stringWithFormat:@"%@ %.1f×%.1fm",tile.source.record.name,
                              LCFacadeRectWidth(tile.area),LCFacadeRectHeight(tile.area)]];
        }
        *caption = [notes componentsJoinedByString:@"  ·  "];
    }
    SCNNode *root = [SCNNode node];
    root.name = @"district";
    LCBuilding *building = [LCBuilding buildingWithSurvey:plan catalog:catalog palette:palette];
    if (!building.node) return nil;
    // Catalogue coordinates face +Z about the centre. Studio lots start at x=0 and face -Z.
    building.node.position = SCNVector3Make(width/2,0,side ? building.depth : 0);
    if (!side) building.node.eulerAngles = SCNVector3Make(0,M_PI,0);
    [root addChildNode:building.node];
    return root;
}
