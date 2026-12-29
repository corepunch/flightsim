#import "Checks.h"

typedef simd_float2 Point2;
typedef simd_float3 Point3;
#define ARRAY_DATA(a) [NSData dataWithBytes:(a) length:sizeof(a)]

static LCRoadAxis Axis(Point2 a, Point2 b, Point2 cross, Point2 widths) {
    Point2 points[] = {a,b,cross};
    NSMutableData *data = [ARRAY_DATA(points) mutableCopy];
    uint8_t lanes = 2;
    [data appendBytes:&lanes length:1];
    if (widths.x) [data appendBytes:&widths length:sizeof(widths)];
    LCRoadAxis line;
    HCheck(LCRoadAxisDecode(data, widths.x > 0, &line));
    return line;
}

static void CheckAxes(void) {
    Point2 along = {.8f,.6f}, normal = {-.6f,.8f}, mid = along*125;
    for (int reverse = 0; reverse < 2; ++reverse) {
        LCRoadAxis line = reverse ? Axis(mid+along*50,mid,-normal/4,0) : Axis(0,mid,normal/4,0);
        HCheck(fabsf(LCRoadAxisStation(line,mid+normal*2)-100) < .001f);
        HCheck(fabsf(fabsf(LCRoadAxisLateral(line,mid+normal*2))-.5f) < .001f);
        Point2 curb = LCRoadAxisWalk(line,mid+normal*4), back = LCRoadAxisWalk(line,mid+normal*6);
        HCheck(fabsf(curb.x-back.x)<.001f && fabsf(curb.y)<.001f && fabsf(back.y-2)<.001f);

        // Fit each walk once, even when it extends past the grass search radius.
        line = reverse ? Axis(mid,0,-normal/4,(Point2){8,2}) : Axis(0,mid,normal/4,(Point2){2,8});
        for (int sign = -1; sign <= 1; sign += 2) {
            Point2 side = normal*sign, edge = mid+side*4;
            float width = sign < 0 ? 2 : 8;
            HCheck(LCRoadAxisWalkWidth(line,edge)==width);
            LCMeshBatch *walk = [LCMeshBatch new];
            for (int i = 0; i < 3; ++i) {
                Point2 p = edge+side*(width*i/2);
                LCTerrainWalkVertex(walk,(Point3){p.x,0,p.y},(Point3){0,1,0},LCRoadAxisWalk(line,p),1,5,5,width);
            }
            [walk triangle:LCMeshSidewalk];
            LCMesh *mesh = walk.mesh;
            HCheck(mesh.vertices.length==3*8*sizeof(float));
            const simd_float4 *colors = mesh.colors.bytes;
            const float *vertices = mesh.vertices.bytes;
            for (int i = 0; i < 3; ++i) {
                HCheck(fabsf(colors[i].w-LCRoadAxisWalk(line,edge).x)<.001f);
                HCheck(fabsf(vertices[i*8+6]-i*.5f)<.001f && fabsf(vertices[i*8+7]-width*i*.5f)<.001f);
            }
        }
    }
    Point2 turn = {-2211,288}, incoming = simd_normalize((Point2){11.5f,14}), outgoing = simd_normalize((Point2){37,32});
    Point2 a = turn-incoming*4, b = turn-outgoing*4;
    LCRoadAxis approach = Axis(a+(Point2){14,-11.5f},a,incoming/4,0);
    LCRoadAxis departure = Axis(b+(Point2){-32,37},b,outgoing/4,0);
    float past = LCRoadAxisWalk(departure,turn+simd_normalize((Point2){-32,37})).x;
    HCheck(fabsf(fabsf(past-LCRoadAxisWalk(approach,turn).x)-1)<.02f);
}

static void CheckFootways(void) {
    Point3 a = {5,.13f,5}, b = {5,.13f,10}, c = {10,.13f,10}, d = {10,.13f,5};
    Point3 e = {15,.13f,10}, f = {15,.13f,5};
    LCCurbEdge sides[] = {{a,b},{b,c},{c,d},{d,a},{d,c},{c,e},{e,f},{f,d}};
    LCCurbEdges *borders = [LCCurbEdges new];
    for (int i = 0; i < 8; ++i) [borders addFrom:sides[i].start to:sides[i].end origin:0];
    NSData *edges = borders.edges;
    HCheck(edges.length == 6*sizeof(LCCurbEdge));
    const LCCurbEdge *boundary = edges.bytes;
    BOOL found = NO;
    for (int i = 0; i < 6; ++i) {
        found |= simd_equal(boundary[i].start,a) && simd_equal(boundary[i].end,b);
        HCheck(!simd_equal(boundary[i].start,c) || !simd_equal(boundary[i].end,d));
    }
    HCheck(found);

    // A contour vertex splits the shared 5 m grid edge. Both halves cancel.
    Point3 p0 = {0,.13f,0}, p1 = {5,.13f,0}, p2 = {10,.13f,0};
    Point3 p3 = {0,.13f,5}, p4 = {5,.13f,5}, p5 = {10,.13f,5}, mid = {5,.13f,2.5f};
    LCGroundFace raised[] = {
        {{p0,p1,p4},2},{{p0,p4,p3},2},
        {{p1,p2,mid},2},{{mid,p2,p5},2},{{mid,p5,p4},2},
    };
    NSData *split = [LCCurbEdges boundaryFromRaisedFaces:ARRAY_DATA(raised) origin:(Point2){-20,-20}];
    HCheck(split.length == 6*sizeof(LCCurbEdge));
    const LCCurbEdge *outer = split.bytes;
    for (int i = 0; i < 6; ++i) HCheck(!(outer[i].start.x==5 && outer[i].end.x==5));

    LCCityTriangle halves[] = {{a,b,c},{a,c,d}};
    LCGroundFace lawn = {{b,a,{0,0,5}},0}, verge = {{d,c,e},LCMeshVerge}, street = {{c,b,{5,0,15}},1};
    LCGroundFace faces[] = {lawn,verge,street,{halves[0],2},{halves[1],2}};
    LCFootwayEdges *walk = [[LCFootwayEdges alloc] initWithFaces:ARRAY_DATA(faces) trails:nil useCurbs:NO];
    HCheck(LCTerrainRaised(LCMeshVerge));
    HCheck(LCTerrainRaised(LCMeshSlabWalk) && !LCTerrainRaised(LCMeshLawn));
    HCheck([walk bordersGroundFrom:a.xz to:b.xz] && [walk bordersGroundFrom:c.xz to:d.xz]);
    HCheck(![walk bordersGroundFrom:b.xz to:c.xz] && ![walk bordersGroundFrom:a.xz to:c.xz]);
    HCheck(LCMeshBikeLane==90 && !LCTerrainRaised(LCMeshBikeLane));
    uint8_t slots[] = {1,9,LCMeshBikeLane};
    for (int i = 0; i < 3; ++i) {
        LCGroundFace pair[] = {{street.triangle,slots[i]},{halves[0],2}};
        LCFootwayEdges *edge = [[LCFootwayEdges alloc] initWithFaces:ARRAY_DATA(pair) trails:nil useCurbs:YES];
        Point2 origin, heading;
        HCheck([edge curbAt:(b.xz+c.xz)/2 origin:&origin heading:&heading]);
        HCheck(simd_equal(origin,b.xz) && simd_equal(heading,(Point2){1,0}));
    }
    Point3 points[] = {a,b,c,d,(a+c)/2};
    for (int i = 0; i < 5; ++i) {
        Point2 p = points[i].xz, depth = [walk depths:p onVerge:NO];
        HCheck(fabsf(depth.x-(p.x-5))<.001f && fabsf(depth.y-(10-p.x))<.001f);
    }
    HCheck([walk depths:c.xz onVerge:YES].y==0 && [walk depths:(c.xz+e.xz)/2 onVerge:YES].y==-2.5f);
    LCGroundFace islandFaces[] = {lawn,{verge.triangle,0},{halves[0],2},{halves[1],2}};
    LCFootwayEdges *island = [[LCFootwayEdges alloc] initWithFaces:ARRAY_DATA(islandFaces) trails:nil useCurbs:NO];
    __block float area = 0;
    for (int i = 0; i < 2; ++i) [island draw:halves[i] emit:^(Point3 p, Point3 q, Point3 r) {
        Point3 depths = {[island depths:p.xz onVerge:NO].x,[island depths:q.xz onVerge:NO].x,[island depths:r.xz onVerge:NO].x};
        HCheck(simd_reduce_max(depths)==2.5f && simd_reduce_min(depths)==0);
        area += simd_cross(q-p,r-p).y/2;
    }];
    HCheck(fabsf(area-25)<.001f);

    // A survey tag shared with paint or traffic must not carry soil across it.
    LCGroundFace route[] = {lawn,{halves[0],LCMeshCycleway},{halves[1],LCMeshCycleway},{verge.triangle,0},
                            {street.triangle,9},{{c,{5,0,15},{10,0,15}},LCMeshCycleway}};
    NSData *road = ARRAY_DATA(route);
    BOOL (^outside)(Point2) = ^BOOL(Point2 p) { return NO; };
    NSIndexSet *trails = [LCFootwayEdges trailsInFaces:road inRoad:outside];
    HCheck([trails isEqualToIndexSet:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(1,2)]]);
    HCheck(![LCFootwayEdges trailsInFaces:road inRoad:^BOOL(Point2 p) { return YES; }].count);
    NSData *prefix = [NSData dataWithBytes:route length:3*sizeof(*route)];
    HCheck([[LCFootwayEdges trailsInFaces:prefix inRoad:outside] isEqualToIndexSet:trails]);
    LCFootwayEdges *banks = [[LCFootwayEdges alloc] initWithFaces:road trails:trails useCurbs:NO];
    Point2 l = [banks depths:a.xz onVerge:NO], r = [banks depths:c.xz onVerge:NO];
    HCheck(simd_reduce_min(l)==0 && simd_reduce_min(r)==0 && simd_reduce_min(l+r)==5);
    route[4].slot = LCMeshSidewalk;
    NSData *landing = [NSData dataWithBytes:route length:5*sizeof(*route)];
    LCFootwayEdges *end = [[LCFootwayEdges alloc] initWithFaces:landing trails:trails useCurbs:NO];
    HCheck([end bordersPathFrom:c.xz to:b.xz]);
    HCheck(simd_equal([end depths:(b.xz+c.xz)/2 onVerge:NO],(Point2){2.5f,2.5f}));
    LCTrailStrip *strip = [[LCTrailStrip alloc] initWithBanks:banks];
    __block float dirt = 0, grass = 0;
    for (int i = 0; i < 2; ++i) [strip draw:halves[i] emit:^(LCTrailVertex x, LCTrailVertex y, LCTrailVertex z, Point2 heading, BOOL trail) {
        float size = simd_cross(y.point-x.point,z.point-x.point).y/2;
        HCheck(size>0);
        if (!trail) { grass += size; return; }
        dirt += size;
        LCTrailVertex vertices[] = {x,y,z};
        for (int j = 0; j < 3; ++j) {
            Point2 uv = LCTrailUV(vertices[j],heading);
            HCheck(uv.x>=0 && uv.x<=1 && fabsf((vertices[j].point.x-7.5f)/.9f+.5f-uv.x)<.001f);
            HCheck(fabsf(uv.y-vertices[j].point.z/3.6f)<.001f);
        }
    }];
    HCheck(fabsf(dirt-4.5f)<.001f && fabsf(dirt+grass-25)<.001f);
}

static void CheckRoadRepair(void) {
    uint8_t slot = 46;
    float values[] = {0,0,1,0,0,.25f};
    NSMutableData *bytes = [NSMutableData dataWithBytes:&slot length:1];
    [bytes appendBytes:values length:sizeof(values)];
    LCRoadStamp repair;
    HCheck(LCRoadStampDecode(bytes,&repair));
    HCheck(LCRoadStampApplies(1) && !LCRoadStampApplies(LCMeshSidewalk));
    HCheck(!LCRoadStampApplies(9) && !LCRoadStampApplies(LCMeshYellowPaint));
    // Distinct visual scope: old stamps remain only public roadway;
    // yard wear/paint never changes surface support or roadway detail.
    HCheck(LCRoadStampAppliesTo(46,1)&&!LCRoadStampAppliesTo(46,LCMeshAsphaltLot));
    HCheck(LCRoadStampAppliesTo(LCMeshManholeA,1)&&!LCRoadStampAppliesTo(LCMeshManholeA,LCMeshGroundConcrete));
    HCheck(!LCRoadStampAppliesTo(LCMeshYardRepair,1)&&LCRoadStampAppliesTo(LCMeshYardRepair,LCMeshAsphaltLot));
    HCheck(!LCRoadStampAppliesTo(LCMeshYardRepair,LCMeshGroundConcrete));
    ((uint8_t *)bytes.mutableBytes)[0]=LCMeshYardRepair;
    LCRoadStamp yardRepair;HCheck(LCRoadStampDecode(bytes,&yardRepair)&&LCRoadStampIsRepair(yardRepair.slot));

    for(uint8_t k=LCMeshYardDust;k<=LCMeshYardYellowPaint;++k) {
        HCheck(!LCRoadStampAppliesTo(k,1)&&!LCRoadStampAppliesTo(k,LCMeshSidewalk));
        HCheck(LCRoadStampAppliesTo(k,LCMeshAsphaltLot)&&LCRoadStampAppliesTo(k,LCMeshGroundConcrete));
        ((uint8_t *)bytes.mutableBytes)[0]=k;LCRoadStamp stamp;
        HCheck(LCRoadStampDecode(bytes,&stamp)&&stamp.slot==k);
    }
    HCheck(!LCTerrainRaised(LCMeshAsphaltLot)&&!LCTerrainRaised(LCMeshGroundConcrete));

    LCMeshBatch *batch = [LCMeshBatch new];
    LCCityTriangle face = {{-1,0,-3},{-1,0,3},{1,0,-3}};
    LCRoadStampDraw(repair,face,batch,^float(Point2 p) { return .5f+.2f*p.x+.05f*p.y; });
    LCMesh *mesh = batch.mesh;
    // This face clips to four corners. A second stamp starts after the first fan.
    HCheck(mesh.vertices.length==4*LCMeshStride && mesh.groups.count==1);
    LCRoadStampDraw(repair,face,batch,^float(Point2 p) { return 1; });
    LCMesh *pair = batch.mesh;
    const uint32_t expected[] = {0,1,2,0,2,3,4,5,6,4,6,7};
    NSData *indices = pair.groups.firstObject.indices;
    HCheck(pair.vertices.length==8*LCMeshStride && indices.length==sizeof(expected));
    HCheck(!memcmp(indices.bytes,expected,sizeof(expected)));
    const float *v = mesh.vertices.bytes;
    const simd_float4 *colors = mesh.colors.bytes;
    for (NSUInteger i = 0; i < mesh.vertices.length/(8*sizeof(float)); ++i, v+=8) {
        simd_float4 color = colors[i];
        HCheck(color.y==1 && color.z==4 && color.w==1);
        HCheck(fabsf(color.x-(.5f+.2f*v[0]+.05f*v[2]))<.0001f);
        HCheck(fabsf(v[0])<=.501f && fabsf(v[2])<=2.001f);
    }
}

static void CheckMotions(void) {
    NSURL *people = [HDataDirectory() URLByAppendingPathComponent:@"people"];
    NSError *error = nil;
    HMotionSet *set = [HMotionSet load:people error:&error];
    HCheck([set.idle isEqual:@"idle"] && [set.jump isEqual:@"jump"]);
    HCheck([set.walk.take isEqual:@"walk"] && [set.run.take isEqual:@"run"]);
    HMotionSet *female=set.female;
    HCheck([female.idle isEqual:@"idle-female"] && [female.walk.take isEqual:@"walk-female"] && [female.run.take isEqual:@"run-female"]);
    HCheck(female.run.strides==3 && set.run.strides==1);
    HCheck([set.civilianCast isEqual:HCivilianCast()] && set.civilianCast.count==11);
    HCheck([set.playerAppearance isEqual:@"player"] && [set.wardAppearance isEqual:@"local"] &&
           [set.pikeAppearance isEqual:@"street"] && !set.vehicleFits && !set.benchSources);
    for (NSString *key in @[@"woman",@"vera",@"mara",@"ruth"]) HCheck([set motionForAppearance:key]==female);
    for (NSString *key in @[@"player",@"street",@"local",@"hoodie",@"cruz",@"drew",@"hank",@"rico"]) HCheck([set motionForAppearance:key]==set);
    HCheck(![set motionForAppearance:@"unknown"] && fabsf(HAppearanceHeight(@"ruth")-1.6f)<.0001f);
    for (NSString *take in @[set.idle,set.walk.take,set.run.take,female.idle,female.walk.take,female.run.take,
                              set.jump,@"punch",@"seat-driver",@"seat-passenger"]) {
        NSURL *clip=[people URLByAppendingPathComponent:[take stringByAppendingPathExtension:@"usdz"]];
        HCheck([clip checkResourceIsReachableAndReturnError:NULL]);
    }
    HCheck(![[people URLByAppendingPathComponent:@"run-civi.usdz"] checkResourceIsReachableAndReturnError:NULL]);
    for(NSString *profile in HVehicleSeatProfiles())for(NSString *base in @[@"seat-driver",@"seat-passenger"])
        HCheck([[people URLByAppendingPathComponent:[HVehicleTake(base,profile) stringByAppendingPathExtension:@"usdz"]] checkResourceIsReachableAndReturnError:NULL]);
    for(NSString *profile in HVehicleEntryProfiles())for(HCarSide side=HCarSideLeft;side<=HCarSideRight;++side) {
        HCheck([[people URLByAppendingPathComponent:[HVehicleTake(HCarEntryTake(side),profile) stringByAppendingPathExtension:@"usdz"]] checkResourceIsReachableAndReturnError:NULL]);
        HCheck(![[people URLByAppendingPathComponent:[HVehicleTake(HCarExitTake(side),profile) stringByAppendingPathExtension:@"usdz"]] checkResourceIsReachableAndReturnError:NULL]);
    }
    HCheck([[people URLByAppendingPathComponent:@"vehicle-motion.json"] checkResourceIsReachableAndReturnError:NULL]);
    for (HMotionSet *family in @[set,female]) {
        for (HMovement *movement in @[family.walk,family.run])
            HCheck(movement.strides>0 && movement.metresPerSecond>0 &&
                   movement.leftStance>=0 && movement.leftStance<1);
    }
    // Shared CharacterAnimationTests own the actual distance clock, source
    // phase, transition continuity and partition invariance.
    NSURL *url=[people URLByAppendingPathComponent:@"motions.json"];
    NSData *manifest=[NSData dataWithContentsOfURL:url];HCheck(manifest);
    NSDictionary *json=[NSJSONSerialization JSONObjectWithData:manifest options:0 error:&error];
    // Two named families use the same actor IDs as stock games, but their
    // visual roles and measured cabin fits belong to the selected roster.
    NSMutableDictionary *custom=[json mutableCopy];
    [custom addEntriesFromDictionary:@{@"player":@"male-one", @"ward":@"female-two", @"pike":@"male-three",
        @"cast":@[@{@"key":@"male-one",@"motion":@"male",@"height":@1.8},
                  @{@"key":@"female-two",@"motion":@"female",@"height":@1.7},
                  @{@"key":@"male-three",@"motion":@"male",@"height":@1.8}]}];
    NSDictionary *bench=@{@"female-two":@"ruth",@"male-three":@"hank"};
    NSDictionary *fit=@{@"driver":@[@"male-three"],@"passenger":@[@"female-two"]};
    NSMutableDictionary *local=[@{@"version":@1,@"motions":custom,@"bench":bench,
        @"vehicleMotion":@{@"version":@2,@"referenceCushion":@.48,@"vehicles":@{@"sedan":fit}}} mutableCopy];
    NSMutableDictionary *looks=[NSMutableDictionary dictionary],*profiles=[NSMutableDictionary dictionary];
    for(NSDictionary *row in custom[@"cast"]) {
        NSString *key=row[@"key"];
        NSMutableDictionary *look=[@{@"family":row[@"motion"],@"variants":@[key]} mutableCopy];
        if(bench[key])look[@"actionSet"]=bench[key];
        looks[key]=look;
        profiles[key]=@{@"height":row[@"height"],@"family":row[@"motion"]};
    }
    NSMutableDictionary *pack=[@{@"schema":@3,@"privateLocalOnly":@YES,@"harbor":local,
                                  @"appearances":looks,@"profiles":profiles} mutableCopy];
    HMotionSet *native=[HMotionSet motionsForLocalManifest:pack];
    HCheck([native.playerAppearance isEqual:@"male-one"] && [native.wardAppearance isEqual:@"female-two"] &&
           [native.pikeAppearance isEqual:@"male-three"] && [native.civilianCast isEqual:@[@"female-two",@"male-three"]]);
    HCheck([native motionForAppearance:native.wardAppearance]==native.female && [native.vehicleFits[@"sedan"] isEqual:fit]);
    pack[@"privateLocalOnly"]=@1;
    HCheck(![HMotionSet motionsForLocalManifest:pack]);
    pack[@"privateLocalOnly"]=@YES;
    NSDictionary *ward=profiles[@"female-two"];
    profiles[@"female-two"]=@{@"height":@1.7,@"family":@"male"};
    HCheck(![HMotionSet motionsForLocalManifest:pack]);
    profiles[@"female-two"]=ward;
    for (NSString *wrong in @[@"male-one",@"male-three",@"female-missing"]) {
        custom[@"ward"]=wrong;
        HCheck(![HMotionSet motionsForLocalManifest:pack]);
    }
    custom[@"ward"]=@"female-two";
    local[@"bench"]=@{@"female-two":@"ruth",@"male-three":@"cruz"};
    HCheck(![HMotionSet motionsForLocalManifest:pack]);
    local[@"bench"]=bench;
    local[@"vehicleMotion"]=@{@"version":@2,@"referenceCushion":@.48,@"vehicles":
        @{@"sedan":@{@"driver":@[@"male-one"],@"passenger":@[@"female-two"]}}};
    HCheck(![HMotionSet motionsForLocalManifest:pack]);
    NSArray *invalidValues=@[@[@"idle",@"walk"],@[@"jump",@"idle"],@[@"female",@"idle",@"idle"],
                              @[@"walk",@"take",@"run"],@[@"run",@"metresPerSecond",@0],
                              @[@"walk",@"leftStance",@1],@[@"run",@"strides",@.5],@[@"cast",@[]]];
    for (NSArray *change in invalidValues) {
        NSMutableDictionary *invalid=[json mutableCopy];
        if(change.count==2)invalid[change[0]]=change[1];
        else {NSMutableDictionary *entry=[invalid[change[0]] mutableCopy];entry[change[1]]=change[2];invalid[change[0]]=entry;}
        NSData *data=[NSJSONSerialization dataWithJSONObject:invalid options:0 error:&error];
        HCheck(data && ![HMotionSet decode:data error:&error]);HCheck(error.code==NSFileReadCorruptFileError);
    }

}

static Point3 Vertex(const float *v, uint32_t i) {
    return (Point3){v[i*8],v[i*8+1],v[i*8+2]};
}

static LCMesh *Ground(LCCityMap *map, NSInteger key) {
    NSError *error = nil;
    LCMesh *mesh = [map terrainMesh:key detail:NO error:&error];
    NSCAssert(mesh, @"Missing ground in cell %ld: %@", (long)key,error);
    return mesh;
}

// Check actual triangles beside doors, not just the cell's material list.
static BOOL Covered(LCCityMap *map, Point2 point, BOOL sidewalk) {
    simd_int2 cell = [map cell:point];
    LCMesh *mesh = Ground(map,LCSurveyGridKey(map.grid,cell.x,cell.y));
    const float *v = mesh.vertices.bytes;
    for (LCMeshGroup *group in mesh.groups) {
        if (group.slot!=1 && group.slot!=9 && !(sidewalk && group.slot==LCMeshSidewalk)) continue;
        const uint32_t *ix = group.indices.bytes;
        for (NSUInteger i = 0; i < group.indices.length/sizeof(*ix); i+=3) {
            LCCityTriangle face = {Vertex(v,ix[i]),Vertex(v,ix[i+1]),Vertex(v,ix[i+2])};
            if (isfinite(LCTriangleHeight(face,point))) return YES;
        }
    }
    return NO;
}

// The shore scenes keep the old promenade graph. Verify new physical
// net and shrub collision and the actual unraised textile terrain faces.
static Point2 ShorePoint(NSArray *row) {
    HCheck([row isKindOfClass:NSArray.class]&&row.count==2);
    return LC2([row[0] floatValue],[row[1] floatValue]);
}
static void CheckShoreScenes(LCCityMap *map) {
    NSData *data=[NSData dataWithContentsOfURL:[map.directory URLByAppendingPathComponent:@"layout.json"]];
    NSDictionary *layout=[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    NSArray *rows=layout[@"headlandScenes"];if(!rows)return;
    HCheck(rows.count>0);
    for(NSDictionary *row in rows) {
        Point2 center=ShorePoint(row[@"center"]);float bed=[map surface:center from:nil];
        if([row[@"kind"] isEqual:@"volleyball"]) {
            float yaw=[row[@"yaw"] floatValue];Point2 half=ShorePoint(row[@"half"]);
            Point2 x=LC2(cosf(yaw),-sinf(yaw)),z=LC2(sinf(yaw),cosf(yaw));
            BOOL net=NO;
            for(LCFixture *q in map.fixtures)if([q.decorationName isEqual:@"beachNet"]&&simd_distance(q.position.xz,center)<.01f)net=YES;
            HCheck(net&&fabsf(half.x-4)<.001f&&fabsf(half.y-8)<.001f);
            HCheck(![map blocks:center radius:.24f altitude:bed+.2f travelHeight:nil]);
            HCheck([map blocks:center radius:.05f altitude:bed+1.9f travelHeight:nil]);
            for(int sign=-1;sign<=1;sign+=2) {
                Point2 post=center+x*(4.30f*sign);
                HCheck([map blocks:post radius:.04f altitude:[map surface:post from:nil]+1 travelHeight:nil]);
                // Both playing halves are clear, and the marker itself
                // is cloth on the terrain, not a shallow collision wall.
                Point2 end=center+z*(half.y*sign);
                HCheck(![map blocks:end radius:.24f altitude:[map surface:end from:nil] travelHeight:nil]);
            }
            float tape=0;
            simd_int2 lo=[map cell:center-15],hi=[map cell:center+15];
            for(int iz=lo.y;iz<=hi.y;iz++)for(int ix=lo.x;ix<=hi.x;ix++){
                LCMesh *mesh=Ground(map,LCSurveyGridKey(map.grid,ix,iz));
                const float *vertices=mesh.vertices.bytes;
                for(LCMeshGroup *group in mesh.groups)if(group.slot==LCMeshCourtTape){
                    const uint32_t *idx=group.indices.bytes;
                    for(NSUInteger i=0;i<group.indices.length/sizeof(*idx);i+=3){
                        Point3 a=Vertex(vertices,idx[i]),b=Vertex(vertices,idx[i+1]),c=Vertex(vertices,idx[i+2]);
                        if(simd_distance((a.xz+b.xz+c.xz)/3,center)>10)continue;
                        Point2 u=b.xz-a.xz,v=c.xz-a.xz;
                        tape+=fabsf(u.x*v.y-u.y*v.x)*.5f;
                        HCheck(fabsf(a.y-[map surface:a.xz from:nil])<.025f);
                    }
                }
            }
            float expected=[row[@"lineWidth"] floatValue]*4*(half.x+half.y);
            HCheck(fabsf(tape-expected)<.15f&&!LCTerrainRaised(LCMeshCourtTape));
        } else if([row[@"kind"] isEqual:@"dune"]) {
            HCheck(fabsf(bed-[row[@"centerHeight"] floatValue])<.025f&&bed>[row[@"baseHeight"] floatValue]+.20f);
            NSArray *plants=row[@"plants"];HCheck(plants.count==[row[@"scrub"] unsignedIntegerValue]&&plants.count>=6);
            for(NSDictionary *plant in plants){
                Point2 p=ShorePoint(plant[@"point"]);BOOL found=NO;
                for(LCFixture *q in map.fixtures)if(q.kind==LCFixtureBush&&simd_distance(q.position.xz,p)<.01f) {
                    HCheck(q.treeModel==[plant[@"variant"] integerValue]&&fabsf(q.scale-[plant[@"scale"] floatValue])<.002f);
                    float support=[map surface:p from:nil];
                    if(fabsf(q.position.y-support)>=.025f)
                        fprintf(stderr,"Dune scrub (%.5f, %.5f): cooked Y %.6f, native surface %.6f, delta %.6f\n",
                                p.x,p.y,q.position.y,support,q.position.y-support);
                    HCheck(fabsf(q.position.y-support)<.025f);
                    if(plant[@"groundHeight"])HCheck(fabsf(q.position.y-[plant[@"groundHeight"] floatValue])<.001f);
                    found=YES;break;
                }
                HCheck(found&&[map blocks:p radius:.04f altitude:[map surface:p from:nil]+.2f travelHeight:nil]);
            }
        } else HCheck(NO);
    }
    puts("PASS: actual dry-sand volleyball net, flush photo-textile court lines and physical dune scrub.");
}

static void CheckPublicPathGreens(LCCityMap *map) {
    NSData *raw=[NSData dataWithContentsOfURL:[map.directory URLByAppendingPathComponent:@"layout.json"]];
    NSDictionary *layout=raw?[NSJSONSerialization JSONObjectWithData:raw options:0 error:NULL]:nil;
    NSArray *rows=layout[@"publicPathGreens"];if(!rows)return;
    NSUInteger plants=0;
    for(NSDictionary *row in rows) {
        HCheck([row[@"clusters"] unsignedIntegerValue]>=2);
        for(NSDictionary *plant in row[@"fixtures"]) {
            Point2 p=ShorePoint(plant[@"point"]);float level=[map surface:p from:nil];BOOL found=NO;
            for(LCFixture *q in map.fixtures)if(q.kind==LCFixtureBush&&simd_distance(q.position.xz,p)<.01f) {
                HCheck(q.treeModel==[plant[@"variant"] integerValue]&&fabsf(q.scale-[plant[@"scale"] floatValue])<.002f);
                HCheck(fabsf(q.position.y-level)<.005f);found=YES;break;
            }
            HCheck(found&&[map blocks:p radius:.04f altitude:level+.2f travelHeight:nil]);plants++;
        }
        // The existing authored three-metre through path, not an invented
        // garden route. Its original middle and both passing strips stay open.
        if([row[@"name"] isEqualToString:@"Old Town shopwalk"])
            for(float z=46;z<=65;z+=.25f)for(int side=-1;side<=1;side++) {
                Point2 p=LC2(-465+.65f*side,z);float floor=[map surface:p from:nil];
                HCheck(![map blocks:p radius:.24f altitude:floor travelHeight:nil]);
            }
    }
    HCheck(plants>0);
    printf("PASS: %lu real low public-path plants grounded and old through/passing pavement clear.\n",(unsigned long)plants);
}

static void CheckGround(LCCityMap *map) {
    CheckShoreScenes(map);
    CheckPublicPathGreens(map);
    NSMutableIndexSet *materials = [NSMutableIndexSet indexSet];
    // Include the park paths and slab aprons north of the central street cells.
    const Point2 samples[]={{50,-350},{-50,-50},{50,-50},{-50,50},{50,50},{450,50}};
    for (size_t i=0;i<sizeof(samples)/sizeof(*samples);++i) @autoreleasepool {
        simd_int2 cell = [map cell:samples[i]];
        LCMesh *ground = Ground(map,LCSurveyGridKey(map.grid,cell.x,cell.y));
        const float *v = ground.vertices.bytes;
        const simd_float4 *colors = ground.colors.bytes;
        double area = 0;
        for (LCMeshGroup *group in ground.groups) {
            [materials addIndex:group.slot];
            if (group.slot==3) continue;
            const uint32_t *ix = group.indices.bytes;
            NSUInteger n = group.indices.length/sizeof(*ix);
            if (LCFootwaySlot(group.slot) || group.slot==LCMeshVerge) {
                for (NSUInteger i = 0; i < n; ++i) {
                    uint32_t a = ix[i], b = ix[i%3==2 ? i-2 : i+1];
                    float distance = simd_distance(Vertex(v,a).xz,Vertex(v,b).xz);
                    HCheck(fabsf(colors[a].w-colors[b].w)<=distance+.001f);
                }
            }
            for (NSUInteger i = 0; i < n; i+=3) {
                Point2 a = Vertex(v,ix[i]).xz, u = Vertex(v,ix[i+1]).xz-a, w = Vertex(v,ix[i+2]).xz-a;
                area += (u.y*w.x-u.x*w.y)*.5;
            }
        }
        HCheck(fabs(area-10000)<.001);
    }
    for (NSNumber *slot in @[@1,@2,@3,@9,@(LCMeshLawn),@(LCMeshSlabWalk)])
        HCheck([materials containsIndex:slot.integerValue]);
    HCheck(Covered(map,HTestSurvey().spawn,YES) && Covered(map,[map parkingPose:0].xy,NO));
    NSDictionary *rail = map.elevatedRail;
    HCheck(map.railSupports.count && [rail[@"stations"] count]);
    HCheck([rail[@"tracks"] count]==2 && [rail[@"portals"] count]);
    for (NSDictionary *station in rail[@"stations"])
        HCheck([station[@"stairs"] count]>=2 && [station[@"platforms"] count]==2);
    HCheck(map.garages.count);
    for (LCGarage *bay in map.garages) {
        for (float d = -10; d<=0; d+=.5f) {
            Point2 p = bay.center+bay.inward*d;
            if ([map blocks:p radius:1 altitude:1 travelHeight:nil]) {
                fprintf(stderr,"Blocked garage center (%.2f,%.2f) approach %.2f at (%.2f,%.2f)\n",bay.center.x,bay.center.y,d,p.x,p.y);
                for (LCCitySolid *solid in map.buildings) if ([solid blocks:p radius:1] && solid.bottom<=2 && solid.top>0)
                    fprintf(stderr,"Solid %.2f,%.2f to %.2f,%.2f\n",solid.low.x,solid.low.y,solid.high.x,solid.high.y);
                for (LCFixture *fixture in map.fixtures) if (simd_distance(p,fixture.position.xz)<2.5f)
                    fprintf(stderr,"Fixture %ld %.2f,%.2f\n",(long)fixture.kind,fixture.position.x,fixture.position.z);
                HCheck(NO);
            }
        }
        Point2 middle = bay.center+bay.inward*2;
        HCheck(![map blocks:middle radius:.6f altitude:1 travelHeight:nil]);
        HCheck([map blocks:middle radius:.1f altitude:bay.lintel+.1f travelHeight:nil]);
    }
    for (LCCitySolid *column in map.railSupports)
        HCheck([map blocks:*(const Point2 *)column.points.bytes radius:.15f altitude:column.bottom+1 travelHeight:nil]);
    NSError *error = nil;
    HCheck(![[LCTerrainPlan alloc] initWithData:[@"VPT4" dataUsingEncoding:NSUTF8StringEncoding] error:&error]);
    HCheck(error.code==NSFileReadCorruptFileError);
}

static void CheckCollision(HWorld *world, LCCityMap *map) {
    HCheck(simd_equal(map.low,-map.high));
    HCheck(simd_equal(map.high-map.low,(Point2){map.grid.columns*100,map.grid.rows*100}));
    HCheck(map.buildings.count>450 && map.fixtures.count>500);
    BOOL crossing = NO;
    for (NSInteger i = 0; i < map.walkCount; ++i) if ([map crossing:i]) { crossing = YES; break; }
    HCheck(map.signals.count && crossing);
    Point2 outline[] = {{0,0},{10,0},{10,10},{0,10},{3,3},{3,7},{7,7},{7,3}};
    NSInteger ends[] = {4,8};
    LCCitySolid *court = [[LCCitySolid alloc] initWithPoints:ARRAY_DATA(outline) ends:ARRAY_DATA(ends) bottom:0 top:10];
    HCheck(![court blocks:(Point2){5,5} radius:.4f] && [court blocks:(Point2){3.2f,5} radius:.4f]);
    HCheck([court blocks:(Point2){1,5} radius:.4f]);
    LCCitySolid *lot = nil, *wall = nil;
    BOOL rings = NO;
    for (LCCitySolid *b in map.buildings) {
        rings |= b.ends.length>sizeof(NSInteger);
        if (!lot && b.bottom<=.1f && b.top>5 && simd_reduce_max(simd_abs(b.low))<450) lot = b;
        if (!wall && b.bottom<2 && b.top>6) wall = b;
    }
    HCheck(lot && wall && rings);
    Point2 p = *(const Point2 *)lot.points.bytes;
    HCheck([map blocks:p radius:.38f altitude:-INFINITY travelHeight:nil] && ![world clear:p radius:.38f]);
    HCheck(![map canFlyAt:p height:lot.top-1] && [map canFlyAt:p height:300]);
    Point2 limits[] = {map.low,map.high};
    for (int i = 0; i < 2; ++i) HCheck(![world clear:limits[i] radius:1] && ![map canFlyAt:limits[i] height:300]);
    for (int i = 0; i < 20; ++i) HCheck([map blocks:map.fixtures[i].position.xz radius:.2f altitude:-INFINITY travelHeight:nil]);

    // Compare the sector lookup with a full scan on both sides of a boundary.
    Point2 points[] = {{0,0},{99.99f,205},{100.01f,205},{-230,172},{310,0}};
    for (int i = 0; i < 5; ++i) {
        BOOL atRoof = NO;
        for (LCCitySolid *b in map.buildings) {
            if (b.bottom<=13.3f && b.top+1.3f>12 && [b blocks:points[i] radius:1.3f]) { atRoof = YES; break; }
        }
        HCheck([map canFlyAt:points[i] height:12]==!atRoof);
    }
    Point3 eye = {world.player.position.x,world.playerBase+1.5f,world.player.position.y};
    HCheck([map cameraScale:eye boom:(Point3){0,1,0}]==1);
    HCheck([map cameraScale:eye boom:(Point3){0,-3,0}]<.5f);
    Point2 corner = *(const Point2 *)wall.points.bytes;
    HCheck([map blocks:corner radius:.28f altitude:4 travelHeight:nil]);
    HCheck([map cameraScale:(Point3){corner.x-3,4,corner.y} boom:(Point3){6,0,0}]<.51f);
}

static Point2 ClearPosition(HWorld *world, Point2 spot, float distance) {
    for (int i = 0; i < 32; ++i) {
        Point2 p = spot+HForward(i*((float)M_PI/16))*distance;
        if ([world clear:p radius:.38f]) return p;
    }
    NSCAssert(NO, @"No clear position at %g m",distance);
    return spot;
}

static void CheckParking(HWorld *world) {
    HCar *spot = [world parkedCar:0 generation:0];
    world.player.position = ClearPosition(world,spot.position,225);
    [world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
    HCheck(![[world.cars valueForKey:@"identifier"] containsObject:spot.identifier]);
    HCar *blocker = [[HCar alloc] initWithID:@"parking-test-blocker" position:spot.position yaw:spot.yaw style:0 model:spot.model];
    world.cars = [world.cars arrayByAddingObject:blocker];
    world.player.position = ClearPosition(world,spot.position,60);
    [world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
    HCheck(![[world.cars valueForKey:@"identifier"] containsObject:spot.identifier]);
    NSMutableArray *fleet = [world.cars mutableCopy];
    [fleet removeObject:blocker];
    world.cars = fleet;
    for (int i = 0; i < 34; ++i) [world tick:(HarborInput){0} dt:1.f/30 aspect:16.f/9];
    int parked = 0;
    for (HCar *car in world.cars) if ([car.identifier isEqual:spot.identifier]) {
        HCheck(simd_equal(car.position,spot.position));
        ++parked;
    }
    HCheck(parked==1);
}

// A carport is a real drive-through-height opening, not an inaccessible
// garage texture. The packed architecture, collision and layout share the
// identical surveyed four posts and roof. Exercise all fitted addresses.
static Point2 CarportPoint(NSArray *row) {
    HCheck([row isKindOfClass:NSArray.class]&&row.count==2);
    return LC2([row[0] floatValue],[row[1] floatValue]);
}
static void CheckHomeCarports(LCCityMap *map) {
    NSData *data=[NSData dataWithContentsOfURL:[map.directory URLByAppendingPathComponent:@"layout.json"]];
    NSDictionary *layout=[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    NSArray *rows=layout[@"carports"];
    if(!rows)return;
    HCheck(rows.count>0&&[layout[@"carportFit"][@"built"] unsignedIntegerValue]==rows.count);
    Point2 maxHalf=LC2(0,0);
    for(HCarModel *model in [HCarModel lineupIn:[HDataDirectory() URLByAppendingPathComponent:@"vehicles"] error:NULL])
        maxHalf=simd_max(maxHalf,model.halfSize);
    HCheck(maxHalf.x>0&&maxHalf.y>0);
    NSMutableArray<LCRegionalBuilding *> *open=[NSMutableArray array];
    for(NSInteger key=0;key<LCSurveyGridCount(map.grid);key++)
        for(LCRegionalBuilding *plan in [map.architecture plansForKey:key error:NULL])
            if(plan.use==LCBuildingUseShelter&&plan.supports.count==4)[open addObject:plan];
    for(NSDictionary *row in rows) {
        Point2 center=CarportPoint(row[@"center"]),along=CarportPoint(row[@"along"]);
        NSArray *access=row[@"access"],*posts=row[@"postCenters"];
        HCheck(posts.count==4&&access.count==2);
        Point2 start=CarportPoint(access[0]),end=CarportPoint(access[1]),half=CarportPoint(row[@"half"]);
        float soffit=[row[@"soffit"] floatValue],crest=[row[@"crest"] floatValue],postHalf=[row[@"postHalf"] floatValue];
        HCheck(simd_distance(center,end)<.001f&&fabsf(simd_length(along)-1)<.001f&&half.x>maxHalf.y&&half.y>maxHalf.x);
        LCRegionalBuilding *matched=nil;
        for(LCRegionalBuilding *plan in open) {
            if(fabsf(plan.bottom-soffit)>.002f||fabsf(plan.top-crest)>.002f)continue;
            BOOL same=YES;
            for(NSUInteger i=0;i<4;i++)same &= simd_distance(plan.supports[i].center,CarportPoint(posts[i]))<.002f;
            if(same){matched=plan;break;}
        }
        HCheck(matched&&matched.roofDetails.finish==LCBuildingRoofZinc);
        HCheck([map blocks:center radius:.05f altitude:(soffit+crest)*.5f travelHeight:nil]);
        for(NSUInteger i=0;i<4;i++) {
            LCBuildingSupport *post=matched.supports[i];
            HCheck(simd_distance(post.extent,LC2(postHalf,postHalf))<.001f);
            HCheck([map blocks:post.center radius:.04f altitude:post.ground+1 travelHeight:nil]);
        }
        // The curb ramp and straight old ingress still admit the actual
        // vehicle footprint. Check centerline and the physics barrier
        // oracle, including bumper swing once fully inside the apron.
        float distance=simd_distance(start,end),yaw=atan2f(along.x,-along.y);
        int steps=MAX(1,(int)ceilf(distance/.25f));
        for(int i=0;i<=steps;i++) {
            Point2 p=simd_mix(start,end,(float)i/steps);
            float level=[map surface:p from:nil];
            HCheck(![map blocks:p radius:maxHalf.x altitude:-INFINITY travelHeight:@(level)]);
            if(i*distance/steps<maxHalf.y)continue;
            for(NSValue *box in [map barriersNear:p radius:simd_length(maxHalf)+.15f level:level]) {
                HBarrier barrier=HBarrierUnbox(box);
                HCheck(!HFootprintsOverlap(p,yaw,maxHalf,barrier.center,-barrier.yaw,barrier.half,-.04f));
            }
        }
        HCheck(soffit-[map surface:center from:nil]>=2.55f);
    }
    printf("PASS: %lu fitted residential carports: packed roof and four post collision match; fleet-sized real driveway ingress clear.\n",(unsigned long)rows.count);
}


// All optional parking assets are original native cars on the old physical
// apron. Check the same body/barrier layer when leaving toward its curb.
static void CheckFittedParking(LCCityMap *map) {
    NSDictionary *layout=LCReadCityJSON(map.directory,@"layout.json",nil);
    NSDictionary *activity=LCReadCityJSON(map.directory,@"activity.json",nil);
    NSArray *homes=activity[@"fittedParking"],*witness=layout[@"fittedParking"],*curb=activity[@"parked"];
    if(!homes.count){HCheck(!witness.count);return;}
    HCheck(homes.count==witness.count&&homes.count==map.fittedParking.count&&map.parkingCount==curb.count+homes.count);
    NSArray *models=[HCarModel lineupIn:[HDataDirectory() URLByAppendingPathComponent:@"vehicles"] error:nil];
    NSDictionary *byID=[NSDictionary dictionaryWithObjects:models forKeys:[models valueForKey:@"identifier"]];
    NSMutableSet *addresses=[NSMutableSet set];
    NSArray<HCarTracks *> *generic=[HCarTracks entryTracksWithError:nil];HCheck(generic.count==2);
    NSMutableArray<HCar *> *stationary=[NSMutableArray arrayWithCapacity:map.parkingCount];
    for(NSInteger j=0;j<map.parkingCount;++j){
        simd_float3 p=[map parkingPose:j];HCarModel *m=byID[[map parkingModel:j]];HCheck(m);
        [stationary addObject:[[HCar alloc]initWithID:[NSString stringWithFormat:@"survey-%ld",(long)j] position:p.xy yaw:p.z style:j+2 model:m]];
    }
    NSUInteger night=0,noon=0,samples=0,homesCount=0,extraCurb=0,streetNoon=0,streetNight=0,doors=0;
    for(NSUInteger i=0;i<curb.count;++i){
        NSArray *p=curb[i];simd_float3 native=[map parkingPose:i];
        HCheck(native.x==[p[0] floatValue]&&native.y==[p[1] floatValue]&&native.z==[p[2] floatValue]&&
               [[map parkingModel:i] isEqual:activity[@"parkedModels"][i]]);
    }
    for(NSUInteger i=0;i<homes.count;++i) {
        NSDictionary *row=homes[i],*detail=witness[i];NSNumber *address=row[@"address"];
        HCheck([address isEqual:detail[@"address"]]&&![addresses containsObject:address]);[addresses addObject:address];
        HCarModel *m=byID[row[@"model"]];HCheck(m);
        simd_float3 pose=[map parkingPose:curb.count+i];Point2 point=pose.xy;
        BOOL home=[row[@"kind"] isEqual:@"home"];Point2 mouth=point;
        HCheck([map parkingModel:curb.count+i]&&[[map parkingModel:curb.count+i] isEqual:row[@"model"]]);
        if(home){
            homesCount++;mouth=CarportPoint(detail[@"access"][2]);Point2 door=CarportPoint(detail[@"door"]);
            Point2 edge=CarportPoint(detail[@"roadEdge"]),stage=CarportPoint(detail[@"staging"]),axis=simd_normalize(mouth-point);
            HCheck(fabsf((edge.x-point.x)*axis.y-(edge.y-point.y)*axis.x)<.003f&&
                   simd_dot(edge-point,axis)>0&&simd_dot(mouth-edge,axis)>.099f&&
                   simd_dot(stage-point,axis)>=-.002f&&simd_dot(edge-stage,axis)>0);
            HCheck(simd_distance(point,CarportPoint(detail[@"access"][1]))<.002f&&simd_dot(HForward(pose.z),simd_normalize(mouth-point))>.999f);
            HCheck(![map blocks:door radius:.38f altitude:[map surface:door from:nil]+1 travelHeight:nil]);
        } else {
            HCheck([row[@"kind"] isEqual:@"curb"]);extraCurb++;
        }
        float length=simd_distance(point,mouth);int n=home?MAX(1,(int)ceilf(length/.20f)):1;
        for(int k=0;k<=n;++k) {
            Point2 p=simd_mix(point,mouth,(float)k/n);NSNumber *level=[map groundSurfaceAt:p];HCheck(level);
            // The barrier oracle includes posts, walls, actual street fixtures
            // and selected ground layer; a shelter roof at safe headroom is
            // deliberately not an imaginary full-height collision box.
            BOOL safe=YES;
            for(NSValue *box in [map barriersNear:p radius:simd_length(m.halfSize)+.22f level:level.floatValue]){
                HBarrier b=HBarrierUnbox(box);
                if(HFootprintsOverlap(p,pose.z,m.halfSize,b.center,-b.yaw,b.half,0))safe=NO;
            }
            if(!safe)fprintf(stderr,"PRIVATE COLLISION address %s sample %d/%d at %.3f,%.3f\n",address.stringValue.UTF8String,k,n,p.x,p.y);
            HCheck(safe);samples++;
        }
        HCar *car=stationary[curb.count+i];float floor=[map surface:car.position from:nil];
        NSMutableArray<HCar *> *neighbor=[NSMutableArray array];
        for(HCar *other in stationary)if(other!=car&&simd_distance(car.position,other.position)<9)[neighbor addObject:other];
        HCarClear free=^BOOL(simd_float2 p){
            if(![map contains:p margin:.38f]||[map blocks:p radius:.38f altitude:-INFINITY travelHeight:@(floor)]||[map surface:p from:@(floor)]<0)return NO;
            for(HCar *other in neighbor)if([other bodyDistanceTo:p]<.38f)return NO;
            return YES;
        };
        BOOL doorClear=NO;
        for(HCarTracks *profile in generic){
            HCarTracks *take=[profile fittedTo:m];
            if(![take doorClearOn:car free:free])continue;
            Point2 stance=[car worldPoint:take.stance],from=home?CarportPoint(detail[@"door"]):stance;
            if(free(stance)&&free(from)&&[car approachFrom:from to:take.stance clear:free]){doorClear=YES;break;}
        }
        if(!doorClear)fprintf(stderr,"NO ACTUAL CAR DOOR address %s model %s at %.3f,%.3f\n",address.stringValue.UTF8String,m.identifier.UTF8String,point.x,point.y);
        HCheck(doorClear);doors++;
        NSArray *away=row[@"away"];float lo=away.count?[away[0] floatValue]:0,hi=away.count?[away[1] floatValue]:0;
        BOOL nightPresent=!away.count||(lo<hi?0<lo:0>=hi),noonPresent=!away.count||(lo<hi?(12<lo||12>=hi):(12>=hi&&12<lo));
        if(home){night+=nightPresent;noon+=noonPresent;}else{streetNight+=nightPresent;streetNoon+=noonPresent;}
    }
    HCheck(homesCount>0&&night>noon&&noon>0&&night<=homesCount);
    HCheck(extraCurb>0&&streetNoon>=streetNight&&streetNoon<=extraCurb&&doors==homes.count);
    printf("All %lu fitted cars admit an actual native vehicle-specific entry track with every old and supplemental parked body reserved.\n",(unsigned long)doors);
    printf("PASS: %lu privately fitted addresses (%lu noon/%lu midnight) and %lu extra curb sites (%lu noon/%lu midnight); %lu actual grounded body samples; all %lu original public identities and models unchanged.\n",(unsigned long)homesCount,(unsigned long)noon,(unsigned long)night,(unsigned long)extraCurb,(unsigned long)streetNoon,(unsigned long)streetNight,(unsigned long)samples,(unsigned long)curb.count);
}

void HCheckDistrict(void) {
    CheckAxes();
    CheckFootways();
    CheckRoadRepair();
    CheckMotions();
    HWorld *world = HTestWorld();
    LCCityMap *map = (LCCityMap *)world.city;
    HCheck([map.directory.lastPathComponent isEqual:@"smena"] && map.elevatedRail);
    HCheck(simd_equal(world.player.position,HTestSurvey().spawn) && [world clear:world.player.position radius:.38f]);
    BOOL parked = NO;
    for (HCar *car in world.cars) if ([car.identifier isEqual:@"parked-0"])
        parked = [world clear:car.position radius:car.model.halfSize.x];
    HCheck(parked && world.npcs.count);
    for (HPerson *p in world.npcs) HCheck([map contains:p.position margin:0]);
    CheckCollision(world,map);
    CheckGround(map);
    CheckParking(world);
    CheckHomeCarports(map);
    CheckFittedParking(map);
    puts("PASS: District bounds, street surfaces, rail and collision.");
}
