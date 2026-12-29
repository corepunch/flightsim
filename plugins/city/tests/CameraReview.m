#import "Review.h"

static simd_float2 SurveyPoint(NSArray *pair) {
    return (simd_float2){[pair[0] floatValue],[pair[1] floatValue]};
}

static simd_float3 Chase(HRenderer *view, HWorld *world, simd_float2 center, simd_float2 axis, float pitch) {
    simd_float3 car = {center.x,[world.city bed:center],center.y};
    HarborFollowCamera rig = HarborFollowCameraMake();
    HarborFollowCameraFollowCar(&rig,car);
    HarborCameraFrame frame = HarborFollowCameraFrame(rig,car,(simd_float3){axis.x,0,axis.y},pitch);
    simd_float3 eye = [view followEye:frame world:world];
    NSCAssert(fabsf(simd_distance(eye.xz,frame.focus.xz)-8.7f*cosf(pitch))<.02f,@"Chase reach");
    return eye;
}

static void CheckStation(HRenderer *view, HWorld *world, NSDictionary *station) {
    simd_float2 along = SurveyPoint(station[@"along"]), origin = SurveyPoint(station[@"center"]);
    float lowest = INFINITY;
    for (int heading=-1; heading<=1; heading+=2) {
        simd_float2 axis = along*(float)heading;
        float previous = NAN;
        for (float offset=-18; offset<=18; offset+=.25f) {
            float y = Chase(view,world,origin+axis*(offset+8.7f),axis,0).y;
            lowest = fminf(lowest,y);
            if (fabsf(offset)<5.25f) {
                // Side-access stations leave the centre under the tracks open.
                if (station[@"sideAccess"]) NSCAssert(fabsf(y-4.7f)<.02f,@"Obsolete centre crossing");
                else NSCAssert(y<=4.66f-.32f-.38f+.001f,@"Mezzanine clearance");
            }
            NSCAssert(fabsf(offset)<=15 || fabsf(y-4.7f)<.02f,@"Approach height");
            NSCAssert(isnan(previous) || fabsf(previous-y)<.26f,@"Abrupt camera change");
            previous = y;
        }
    }
    printf("PASS: chase camera at %s (minimum %.3f m).\n",[station[@"name"] UTF8String],lowest);
}

static void CheckRail(HRenderer *view, HWorld *world, NSDictionary *rail) {
    NSArray *stations = rail[@"stations"];
    NSCAssert(stations.count,@"No elevated station");
    for (NSDictionary *station in stations) CheckStation(view,world,station);
    NSDictionary *first = stations.firstObject;
    simd_float2 along = SurveyPoint(first[@"along"]), origin = SurveyPoint(first[@"center"]);
    simd_float2 approach = origin+along*42.f, track = {0};
    NSArray *points = [rail[@"tracks"] firstObject][@"points"];
    float nearest = INFINITY;
    for (NSUInteger i=1; i<points.count; i++) {
        simd_float2 a = SurveyPoint(points[i-1]), span = SurveyPoint(points[i])-a;
        simd_float2 p = a+span*fminf(1,fmaxf(0,simd_dot(approach-a,span)/simd_length_squared(span)));
        float distance = simd_distance(p,approach);
        if (distance<nearest) { nearest = distance; track = p; }
    }
    simd_float3 eye = Chase(view,world,track+along*(8.7f*cosf(-.5f)),along,-.5f);
    NSCAssert(simd_distance(eye.xz,track)<.02f && eye.y<[rail[@"height"] floatValue]-.60f,@"Deck clearance");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        HWorld *world = ReviewWorld(argc>1 ? [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES] : nil);
        LCCityMap *city = (LCCityMap *)world.city;
        WorldScene *scene;
        HRenderer *view = ReviewRenderer(world,&scene);
        NSCAssert(view.camera.camera && !view.camera.camera.technique,@"Unexpected camera processing");
        if (city.elevatedRail) CheckRail(view,world,city.elevatedRail);
        id<WorldRenderer> renderer = scene.renderer;
        SCNNode *root = view.scene.rootNode;
        NSCAssert(renderer.node.parentNode == root,@"Missing scenery");
        simd_float2 sites[] = {world.player.position,{-410,-380},{0,0},world.player.position};
        for (int i=0; i<4; i++) for (int high=0; high<2; high++) {
            simd_float4x4 pose = matrix_identity_float4x4;
            pose.columns[3] = (simd_float4){sites[i].x,high ? 220.f : 2.f,sites[i].y,1};
            [view updateWorld:world dt:1.f/60 viewport:CGSizeMake(1280,720) cameraPose:&pose];
            simd_int2 center = [city cell:sites[i]];
            NSUInteger terrain = 0, fixtures = 0;
            for (int z=0; z<city.grid.rows; z++) for (int x=0; x<city.grid.columns; x++) {
                int dx = x-center.x, dz = z-center.y;
                terrain += dx*dx+dz*dz<=43;
                fixtures += abs(dx)<=2 && abs(dz)<=2;
            }
            NSArray *ground = ReviewNodes(renderer.node,@"CityMap:terrain");
            NSArray *props = ReviewNodes(renderer.node,@"CityMap:fixtures");
            NSCAssert(ground.count==terrain && props.count==fixtures,@"Incorrect streaming radius");
            for (SCNNode *node in ground) {
                NSCAssert([node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].count &&
                          node.geometry.geometryElementCount,@"Missing terrain data");
            }
            if (!i || i==3) {
                BOOL populated = NO;
                for (SCNNode *node in props) populated |= node.childNodes.count>0;
                NSCAssert(populated && ReviewNodes(renderer.node,@"CityMap:buildings").count,@"Missing buildings or fixtures");
            }
            NSCAssert(!ReviewNodes(renderer.node,@"StreetBlock:district").count &&
                      !ReviewNodes(renderer.node,@"HarborRoad:asphalt").count,@"Stale district nodes");
        }
        scene.renderer = nil;
        NSCAssert(!renderer.node.parentNode,@"Stale renderer");
        scene.renderer = renderer;
        NSCAssert(renderer.node.parentNode == root,@"Failed to restore scenery");
        puts("PASS: street and overhead views stream city cells through WorldScene.");
    }
}
