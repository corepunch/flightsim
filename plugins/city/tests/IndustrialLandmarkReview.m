#import "Review.h"

static BOOL IsPlant(LCFixture *f) {
    return f.kind==LCFixtureDecoration && [f.decorationName hasPrefix:@"industrial"];
}
static simd_float3 Local(LCFixture *f,float x,float y,float z) {
    float c=cosf(f.yaw),s=sinf(f.yaw);
    return f.position+f.scale*(simd_float3){x*c+z*s,y,z*c-x*s};
}

static void CheckMounts(LCCityScenery *scenery,LCCityMap *city,SCNNode *camera,NSArray<LCFixture *> *fixtures) {
    [scenery updateForCamera:camera viewport:CGSizeMake(960,540) time:0];
    NSArray<SCNNode *> *nodes=ReviewNodes(scenery.node,@"CityMap:industrial-landmark");
    NSMutableSet<LCFixture *> *expected=[NSMutableSet set],*mounted=[NSMutableSet set];
    simd_float3 eye=camera.simdPosition;
    simd_int2 origin=[city cell:eye.xz];
    for (LCFixture *f in fixtures) {
        simd_int2 cell=[city cell:f.position.xz],d=cell-origin;
        if (d.x*d.x+d.y*d.y<=43) [expected addObject:f];
    }
    for (SCNNode *node in nodes) {
        LCFixture *match=nil;
        for (LCFixture *f in fixtures) {
            if (simd_distance_squared(node.simdPosition,f.position)<1e-6f &&
                fabsf(HShortAngle(node.simdEulerAngles.y-f.yaw))<.001f) { match=f;break; }
        }
        ReviewRequire(match!=nil,@"Industrial landmark differs from packed fixture");
        ReviewRequire([expected containsObject:match] && ![mounted containsObject:match],@"Duplicate or out-of-range landmark node");
        [mounted addObject:match];
        ReviewRequire(![node.parentNode.name isEqualToString:@"CityMap:fixtures"],@"Skyline landmark mounted only as close furniture");
        ReviewRequire(node.geometry.levelsOfDetail.firstObject.worldSpaceDistance==115,@"Landmark lost its own skyline LOD");
    }
    ReviewRequire([mounted isEqualToSet:expected],@"A visible-cell industrial landmark was not mounted");
    printf("Industrial view [%g,%g] actual %lu/%lu landmark nodes.\n",eye.x,eye.z,(unsigned long)mounted.count,(unsigned long)expected.count);
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        HWorld *world=ReviewWorld(argc>1 ? [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES] : nil);
        LCCityMap *city=(LCCityMap *)world.city;
        LCStreetPropCatalog *props=[[LCStreetPropCatalog alloc] initWithRoots:city.roots];
        NSMutableArray<LCFixture *> *fixtures=[NSMutableArray array];
        NSDictionary *radii=@{@"industrialTankLow":@9.45,@"industrialTankTall":@6.90,@"industrialSilo":@4.45};
        NSDictionary *heights=@{@"industrialTankLow":@10.65,@"industrialTankTall":@15.05,@"industrialSilo":@20.05};
        NSMutableDictionary *counts=[NSMutableDictionary dictionary];
        for (LCFixture *f in city.fixtures) {
            if (!IsPlant(f)) continue;
            NSString *name=f.decorationName;[fixtures addObject:f];counts[name]=@([counts[name] integerValue]+1);
            float r=[radii[name] floatValue],h=[heights[name] floatValue];
            ReviewRequire(r>0 && h>0,@"Unknown landmark model");
            ReviewRequire(fabsf(f.position.y-[city bed:f.position.xz])<.10f,@"Floating industrial foundation");
            SCNGeometry *near=[props geometryNamed:name],*far=near.levelsOfDetail.firstObject.geometry;
            ReviewRequire(near && far && ReviewTriangles(near)<4500 && ReviewTriangles(far)<1200 && ReviewTriangles(far)<ReviewTriangles(near),@"Industrial model missing its compact LOD");
            for (int i=0;i<16;++i) {
                float angle=i*(float)M_PI/8;
                simd_float3 p=Local(f,.82f*r*cosf(angle),1,.82f*r*sinf(angle));
                ReviewRequire([city blocks:p.xz radius:.025f altitude:p.y travelHeight:nil],@"Round tank collision hole");
            }
            // A cylinder is not a solid full bounding square. At least one
            // back corner must be free, and the space above it must be free.
            BOOL clear=NO;
            for (int side=-1;side<=1;side+=2) {
                simd_float3 p=Local(f,side*.95f*r,1,-.95f*r);
                clear |= ![city blocks:p.xz radius:.025f altitude:p.y travelHeight:nil];
            }
            ReviewRequire(clear,@"Industrial cylinder overblocks its clear exterior corners");
            simd_float3 above=Local(f,0,h+.5f,0);
            ReviewRequire(![city blocks:above.xz radius:.025f altitude:above.y travelHeight:nil],@"Industrial collision extends above measured crown");
        }
        ReviewRequire(fixtures.count==5 && [counts[@"industrialTankLow"] integerValue]==1 && [counts[@"industrialTankTall"] integerValue]==1 && [counts[@"industrialSilo"] integerValue]==3,@"Unexpected authored industrial skyline counts");
        id cover=CFBridgingRelease(LCCityImageAtURL([city.directory URLByAppendingPathComponent:@"landcover.png"],0));
        ReviewRequire(cover!=nil,@"Missing actual city land cover");
        LCCityScenery *scenery=[[LCCityScenery alloc] initWithCity:city landCover:cover garages:city.garages];
        SCNScene *scene=[SCNScene scene];SCNNode *camera=[SCNNode node];camera.camera=[SCNCamera camera];
        [scene.rootNode addChildNode:scenery.node];[scene.rootNode addChildNode:camera];
        LCFixture *target=fixtures.firstObject;
        camera.simdPosition=target.position+(simd_float3){0,25,-420};
        CheckMounts(scenery,city,camera,fixtures);
        ReviewRequire(ReviewNodes(scenery.node,@"CityMap:industrial-landmark").count>0,@"No landmark visible beyond the close-cell ring");
        camera.simdPosition=target.position+(simd_float3){25,4,30};
        CheckMounts(scenery,city,camera,fixtures);
        camera.simdPosition=(simd_float3){0,20,-800};
        CheckMounts(scenery,city,camera,fixtures);
        puts("PASS: five actual ground contacts, round compound solids, two LODs, skyline/near mounting without duplicates, unload outside terrain ring.");
    }
    return 0;
}
