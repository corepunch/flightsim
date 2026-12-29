#import "Review.h"
#import "../../mesh/MeshPickableAttributes.h"

typedef void (^ReviewShot)(NSString *,simd_float3,simd_float3,CGFloat);
typedef void (^ReviewSave)(NSString *,CGSize);

static BOOL CityBlocks(LCCityMap *city,simd_float2 point,float radius) {
    return [city blocks:point radius:radius altitude:0 travelHeight:nil];
}

static void Tick(HWorld *world,HarborInput input) {
    @autoreleasepool { [world tick:input dt:1.f/60 aspect:16.f/9]; }
}

static float GarageDepth(HWorld *world,HGarageGate *gate) {
    return simd_dot(world.player.position-gate.center,gate.inward);
}

static void DriveGarage(HWorld *world,HGarageGate *gate,float end) {
    for (int i=0;i<420;++i) {
        float depth = GarageDepth(world,gate);
        if (end>0 ? depth>=end : depth<=end) return;
        float speed = world.currentCar.speed;
        Tick(world,end>0 ? (HarborInput){.gas=speed<4 ? .23f : 0} : (HarborInput){.brake=speed>-4 ? .65f : 0});
    }
    ReviewRequire(NO,[NSString stringWithFormat:@"Garage [%g,%g] stalled at %g toward %g",
                      gate.center.x,gate.center.y,GarageDepth(world,gate),end]);
}

static void CheckGarages(HWorld *world,ReviewShot shot) {
    LCCityMap *city = (LCCityMap *)world.city;
    ReviewRequire(world.gates.count && city.parkingCount,@"Missing garage or starter car");
    HCar *starter = [world parkedCar:0 generation:0];
    for (NSUInteger i=0;i<world.gates.count;++i) {
        HGarageGate *gate = world.gates[i];
        simd_float2 center = gate.center, inward = gate.inward, across = gate.across;
        ReviewRequire([gate blocks:center radius:.35f] && CityBlocks(city,center+inward*gate.depth,.15f) &&
                      CityBlocks(city,center+inward*3+across*(gate.width/2),.15f),@"Missing garage wall");
        HCar *car = [starter copy];
        car.position = center-inward*10;
        car.yaw = HBearing(inward);
        if (gate.restricted) {
            car.position = center-inward*3;
            [gate updateCars:@[car] pedestrian:HBox(center) dt:2];
            ReviewRequire(gate.lift==0 && ![gate admits:car.model],@"Restricted garage opened for public traffic");
            continue;
        }
        if (i==0) {
            HCar *near = [car copy];
            near.position = center-inward*(car.model.halfSize.y+.45f);
            near.speed = 3;
            world.cars = @[near];
            [world.player enter:HActivityDriving vehicle:car.identifier at:near.position];
            for (int step=0;step<24;++step) Tick(world,(HarborInput){.gas=.2f});
            ReviewRequire(GarageDepth(world,gate)<-car.model.halfSize.y+.15f,@"Car passed through closed gate");
        }
        world.cars = @[car];
        [world.player enter:HActivityDriving vehicle:car.identifier at:car.position];
        world.cameraYaw = car.yaw;
        simd_float2 eye = center-inward*10+across*3;
        if (i==0) {
            for (int step=0;step<120 && gate.lift<.5f;++step) Tick(world,(HarborInput){.gas=.23f});
            ReviewRequire(gate.lift>=.25f && gate.lift<=.75f,@"Shutter did not partially open");
            if (shot) shot(@"Opening",LCAtHeight(eye,1.9f),LCAtHeight(center,1.8f),44);
        }
        DriveGarage(world,gate,.3f);
        if (shot) shot([NSString stringWithFormat:@"Garage-%lu",i],LCAtHeight(eye,2.4f),LCAtHeight(center,2.2f),44);
        DriveGarage(world,gate,5);
        ReviewRequire(gate.lift==1 && fabsf(world.playerBase-gate.floor)<.02f && world.currentCar && world.currentCar.damage==0,
                      @"Garage clearance or floor mismatch");
        BOOL narrow = NO;
        for (int metres=10;metres<=18 && !narrow;++metres) narrow = CityBlocks(city,center-inward*metres,car.model.halfSize.x);
        DriveGarage(world,gate,narrow ? -7 : -13);
        for (int step=0;step<230;++step) Tick(world,(HarborInput){.gas=world.currentCar.speed<-.35f ? 1 : 0});
        ReviewRequire(gate.lift==0 && world.currentCar && world.currentCar.damage==0,
                      [NSString stringWithFormat:@"Garage lift %g, damage %u, depth %g",gate.lift,world.currentCar.damage,GarageDepth(world,gate)]);
        printf("PASS garage [%g,%g] drove in, reversed out and closed\n",center.x,center.y);
    }
}

static BOOL CheckImage(id object,size_t width,size_t height) {
    if (!object || CFGetTypeID((__bridge CFTypeRef)object)!=CGImageGetTypeID()) return NO;
    CGImageRef image = (__bridge CGImageRef)object;
    return CGImageGetWidth(image)==width && CGImageGetHeight(image)==height;
}

static float ReviewComponent(SCNGeometry *geometry,SCNGeometrySource *source,NSUInteger i,NSUInteger component) {
    id<MTLBuffer> buffer = MeshAttributeBuffer(geometry,source);
    if (buffer) {
        const uint8_t *bytes = (const uint8_t *)buffer.contents + source.dataOffset + i*source.dataStride + component;
        if ([source.semantic isEqual:SCNGeometrySourceSemanticColor]) return bytes[0]/255.f;
        if ([source.semantic isEqual:SCNGeometrySourceSemanticNormal]) return ((const int8_t *)bytes)[0]/127.f;
    }
    float value;
    memcpy(&value,(const uint8_t *)source.data.bytes+source.dataOffset+i*source.dataStride+component*sizeof(float),sizeof(value));
    return value;
}

static void CheckSteel(HRenderer *renderer,NSDictionary *rail) {
    SCNNode *steel = [renderer.scene.rootNode childNodeWithName:@"Elevated steelwork" recursively:YES];
    ReviewRequire(steel!=nil,@"Missing elevated steelwork");
    NSMutableDictionary *finishes = [NSMutableDictionary dictionary];
    float darkest = 1, brightest = 0, height = [rail[@"height"] floatValue];
    NSUInteger deckEdges = 0;
    NSInteger triangles = 0;
    for (SCNNode *section in steel.childNodes) {
        SCNGeometry *geometry = section.geometry;
        if (!geometry) continue;
        for (SCNMaterial *material in geometry.materials) {
            if (material.name) finishes[material.name] = material;
        }
        SCNGeometrySource *colors = [geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
        SCNGeometrySource *vertices = [geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        ReviewRequire(colors && vertices,@"Missing steelwork vertices or AO");
        for (NSUInteger i=0;i<colors.vectorCount;++i) {
            float shade = ReviewComponent(geometry,colors,i,0);
            darkest = fminf(darkest,shade);
            brightest = fmaxf(brightest,shade);
        }
        for (NSUInteger i=0;i<vertices.vectorCount;++i) {
            if (ReviewComponent(geometry,vertices,i,1)>height+.50f) ++deckEdges;
        }
        triangles += ReviewTriangles(geometry);
    }
    if ([rail[@"stations"] count]) {
        NSDictionary *sheets = @{@"deck":@256,@"wall":@512,@"steel":@128,@"tile":@256,@"roof":@256};
        [sheets enumerateKeysAndObjectsUsingBlock:^(NSString *name,NSNumber *size,BOOL *stop) {
            SCNMaterial *material = finishes[[@"Station " stringByAppendingString:name]];
            ReviewRequire(CheckImage(material.diffuse.contents,size.unsignedIntegerValue,size.unsignedIntegerValue),
                          [@"Missing or invalid station texture " stringByAppendingString:name]);
        }];
    }
    ReviewRequire(darkest<.58f && brightest>.97f && deckEdges>100,@"Unexpected steel shade or deck-edge geometry");
    printf("Elevated steelwork: %ld triangles, AO %g–%g.\n",triangles,darkest,brightest);
}

static void CheckDrive(HWorld *world) {
    LCCityMap *city = (LCCityMap *)world.city;
    NSDictionary *rail = city.elevatedRail;
    NSArray *tracks = rail[@"tracks"], *foot = [rail[@"portals"] firstObject];
    ReviewRequire(tracks.count==2 && city.flowCount>=2 && foot.count && CityBlocks(city,LCJSONRenderPoint(foot[0]),.1f),
                  @"Missing rail footing or traffic");
    NSError *error;
    LCRailCoach *art = [[LCRailCoach alloc] initWithRoots:city.roots error:&error];
    ReviewRequire(art!=nil,error.localizedDescription);
    HRenderer *game = ReviewRenderer(world,NULL);
    SCNNode *coach = [game.scene.rootNode childNodeWithName:@"Loop coach" recursively:YES];
    ReviewRequire(coach!=nil,@"Missing mounted rail coach");
    SCNGeometry *skin;
    NSMutableArray<SCNGeometry *> *sections = [NSMutableArray array], *wheelLODs = [NSMutableArray array];
    NSUInteger trucks = 0;
    for (SCNNode *node in coach.childNodes) {
        if (node.geometry) {
            [sections addObject:node.geometry];
            if ([node.geometry.name isEqualToString:@"Rail coach atlas"]) skin = node.geometry;
        }
        if (![node.name isEqualToString:@"Loop coach truck"]) continue;
        ++trucks;
        for (SCNNode *part in node.childNodes) {
            if (!part.geometry) continue;
            [sections addObject:part.geometry];
            if ([part.geometry.name isEqualToString:@"Rail coach chrome"]) {
                [wheelLODs addObject:part.geometry];
                if (part.geometry.levelsOfDetail.firstObject.geometry) [wheelLODs addObject:part.geometry.levelsOfDetail.firstObject.geometry];
            }
        }
    }
    SCNGeometry *farSkin = skin.levelsOfDetail.firstObject.geometry;
    ReviewRequire(skin && farSkin,@"Missing near or far atlas model");
    for (SCNGeometry *geometry in @[skin,farSkin]) {
        ReviewRequire(CheckImage(geometry.firstMaterial.diffuse.contents,512,512) &&
                      [geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].count,@"Missing rail coach atlas or UVs");
    }
    ReviewRequire(trucks==2 && wheelLODs.count==4,@"Missing rail coach wheel detail");
    for (SCNGeometry *wheels in wheelLODs) {
        SCNVector3 low;
        ReviewRequire([wheels getBoundingBoxMin:&low max:NULL] && fabs(low.y)<.001,@"Rail wheels miss rail height");
    }
    NSInteger nearCount = 0, farCount = 0;
    for (SCNGeometry *section in sections) {
        nearCount += ReviewTriangles(section);
        farCount += ReviewTriangles(section.levelsOfDetail.firstObject.geometry);
    }
    ReviewRequire(nearCount<=2200 && farCount<=1100 && farCount<nearCount,@"Rail coach triangle budget exceeded");
    float worst = 0;
    for (NSDictionary *track in tracks) {
        LCRailTrack *path = [[LCRailTrack alloc] initWithPoints:track[@"points"] halfGauge:art.halfGauge];
        for (float station=1;station<path.length-1;station+=.25f) {
            RailTruckPose truck = [path truck:station axleSpacing:art.axleSpacing];
            simd_float2 across = {-truck.travel.y,truck.travel.x};
            for (int axle=-1;axle<=1;axle+=2) {
                float offset = axle*art.axleSpacing/2, at = station+offset;
                for (int side=0;side<2;++side) {
                    simd_float2 fore = [path head:at+.12f side:side], aft = [path head:at-.12f side:side];
                    simd_float2 center = truck.center+truck.travel*offset+across*(art.halfGauge*(side ? 1 : -1));
                    simd_float2 span = fore-aft;
                    simd_float2 closest = aft+span*simd_clamp(simd_dot(center-aft,span)/simd_dot(span,span),0.f,1.f);
                    worst = fmaxf(worst,simd_distance(center,closest));
                }
            }
        }
    }
    ReviewRequire(worst<.05f,[NSString stringWithFormat:@"District wheel tread misses rail by %g m",worst]);
    printf("District wheel contact: maximum lateral offset %g m.\n",worst);
    CheckSteel(game,rail);
    NSMutableDictionary *origins = [NSMutableDictionary dictionary];
    for (HCar *car in world.cars) {
        if (car.flow && simd_distance(car.position,world.player.position)<110) origins[car.identifier] = HBox(car.position);
    }
    Tick(world,(HarborInput){.interact=true});
    for (int i=0;i<420 && world.carTransition;++i) Tick(world,(HarborInput){0});
    ReviewRequire([world.occupiedCar isEqualToString:@"parked-0"],@"District playtest could not enter the starter car");
    simd_float2 start = world.player.position;
    for (int i=0;i<120;++i) Tick(world,(HarborInput){.gas=1});
    BOOL traffic = NO;
    for (HCar *car in world.cars) {
        NSValue *origin = origins[car.identifier];
        if (origin && simd_distance(HVec(origin),car.position)>3) traffic = YES;
    }
    ReviewRequire(simd_distance(start,world.player.position)>6 && traffic,@"District playtest could not move both the player and street traffic");
    puts("PASS: District loads, rail footings collide, the starter car boards and drives, and nearby traffic advances.");
}

static void SetReviewShadow(SCNNode *sun,CGFloat scale,CGFloat distance,CGFloat zFar,CGFloat opacity) {
    sun.light.orthographicScale = scale;
    sun.light.maximumShadowDistance = distance;
    sun.light.zFar = zFar;
    sun.light.shadowColor = [NSColor.blackColor colorWithAlphaComponent:opacity];
}

static void ReviewWindow(LCElevation e,LCMeshBatch *batch,LCFacadeCut cut,NSInteger room) {
    LCFacadeRect r = cut.rect;
    LCLining(e,cut,batch,LCBlindWallSlot(e.plan),0,.28f,nil);
    LCPanelMesh(e,batch,LCMeshFittedWindowStart()+LCPlanFacadeImage(e.plan),r.l,r.r,r.b,r.t,cut.depth,
                LC2(.75f,.75f),LC2(room+.125f,.125f),LCWHITE);
}

static void FacadeCuts(LCCityMap *city,SCNScene *scene,SCNNode *camera,SCNNode *sun,NSArray *palette,ReviewSave save) {
    for (NSInteger key=0;key<LCSurveyGridCount(city.grid);++key) @autoreleasepool {
        NSError *error;
        NSArray<LCRegionalBuilding *> *plans = [city.architecture plansForKey:key error:&error];
        ReviewRequire(plans!=nil,error.localizedDescription);
        for (LCRegionalBuilding *plan in plans) {
            if (plan.style!=LCBuildingStyleTenement && plan.style!=LCBuildingStyleHistoric) continue;
            for (LCBuildingWall *wall in plan.walls) {
                if (wall.width<12 || wall.front || wall.top-wall.base<=8 || wall.base>=1) continue;
                LCMeshBatch *batch = [LCMeshBatch new];
                LCElevation e = ReviewElevation(plan,wall,LCBuildingDetailClose,batch,batch,nil);
                const LCFacadeCut cuts[] = {{{0,1,1,3},.22f,NO},{{2,4,0,3},2.55f,YES},{{5,9,0,3},11.5f,NO}};
                LCFacadeRect band = {0,10,0,4};
                for (int i=0;i<3;++i) LCSubtractOpening(e,cuts[i],&band,0);
                LCFacadePanel(e,band.l,band.r,band.b,band.t,0);
                ReviewWindow(e,batch,cuts[0],3);
                LCLining(e,cuts[1],batch,8,0,0,nil);
                LCLining(e,cuts[2],batch,8,0,.28f,nil);
                LCPlainPanel(e,batch,8,5,9,0,3,11.5f);
                LCFacadePanel(e,-5,0,0,4,0);
                LCFacadePanel(e,10,16,0,4,0);
                LCFacadeRect upper = {-5,16,4,8};
                for (int i=-2;i<=6;++i) {
                    float x = i*2;
                    LCFacadeCut cut = {{x,x+1.15f,4.65f,6.95f},.22f,NO};
                    LCSubtractOpening(e,cut,&upper,0);
                    ReviewWindow(e,batch,cut,i+5);
                }
                LCFacadePanel(e,upper.l,upper.r,upper.b,upper.t,0);
                LCLedge(e,batch,-5,16,4,.19f,.13f,0,LCMeshStone,nil);
                LCLedge(e,batch,-5,16,7.85f,.32f,.2f,0,LCMeshStone,nil);
                LCSlab(e,batch,8,-50,50,-.01f,-20,50,LCUNIT);
                LCMesh *mesh = batch.mesh;
                ReviewRequire(mesh!=nil,@"Empty facade-cut review");
                [scene.rootNode addChildNode:LCSceneMeshNode(mesh,palette)];
                SetReviewShadow(sun,14,60,65,.82);
                simd_float3 origin = LCOrigin(e);
                sun.simdPosition = origin+LCWorld(e,LC3(24,20,-11));
                [sun simdLookAt:origin+LCWorld(e,LC3(4,2,0))];
                const simd_float3 eye[] = {{10.5f,2.4f,-12.4f},{6.9f,1.35f,-5.8f}};
                const simd_float3 target[] = {{4.9f,3.87f,0},{2.45f,1.84f,0}};
                for (int i=0;i<2;++i) {
                    camera.simdPosition = origin+LCWorld(e,eye[i]);
                    [camera simdLookAt:origin+LCWorld(e,target[i])];
                    camera.camera.fieldOfView = i ? 34 : 42;
                    save(i ? @"Arch.png" : @"Facade.png",CGSizeMake(1600,1000));
                }
                return;
            }
        }
    }
    ReviewRequire(NO,@"No surveyed wall for the facade-cut review");
}

static void FixtureBytes(NSMutableData *data,const uint8_t *bytes,NSUInteger count) {
    [data appendBytes:bytes length:count];
}
static void FixtureFloats(NSMutableData *data,const float *floats,NSUInteger count) {
    [data appendBytes:floats length:count*sizeof(float)];
}
#define BYTES(data,...) FixtureBytes(data,(const uint8_t[]){__VA_ARGS__},sizeof((const uint8_t[]){__VA_ARGS__}))
#define FLOATS(data,...) FixtureFloats(data,(const float[]){__VA_ARGS__},sizeof((const float[]){__VA_ARGS__})/sizeof(float))

static LCRegionalBuilding *MarqueePlan(NSString *sample) {
    BOOL hotel = [sample isEqualToString:@"hotel"], deli = [sample isEqualToString:@"deli"];
    BOOL market = [sample isEqualToString:@"market"], theatre = [sample isEqualToString:@"theatre"];
    float width = hotel ? 24 : deli ? 7 : 16;
    NSData *trade = [sample.capitalizedString dataUsingEncoding:NSUTF8StringEncoding];
    NSInteger kind = hotel ? LCBuildingShopHotel : theatre || [sample isEqualToString:@"cinema"] ? LCBuildingShopServices : LCBuildingShopRetail;
    NSMutableData *data = [NSMutableData data];
    FLOATS(data,-.2f,16,0);
    BYTES(data,theatre ? 2 : 1,0,0,0,market ? LCBuildingStyleWeathered : LCBuildingStyleHistoric,4,0,
          (hotel ? LCBuildingUseHotel : LCBuildingUseRetail)|64,1,0,2,0);
    BYTES(data,0,212,212,212,0,1,kind,trade.length);
    FLOATS(data,1);
    [data appendData:trade];
    BYTES(data,4,0);
    FLOATS(data,0,0,width,0,width,14,0,14);
    FLOATS(data,0,0,width,0,-.2f,16);
    BYTES(data,1,255,255,255,255);
    FLOATS(data,0,0,2.52f);
    BYTES(data,0,0);
    FLOATS(data,0);
    int pairs = (int)(width/6);
    float pitch = (width-2.2f)/(2*pairs);
    BYTES(data,2*pairs+1,0);
    for (int i=0;i<=2*pairs;++i) {
        BOOL door = i==pairs;
        float x = MIN(i,pairs)*pitch+(i>pairs ? 2.2f+(i-pairs-1)*pitch : 0);
        FLOATS(data,x+.12f,x+(door ? 2.2f : pitch)-.12f,door ? .1f : .32f);
        BYTES(data,door ? hotel ? 34 : 13 : 3,i,i,55);
    }
    int count = (int)(width/3);
    FLOATS(data,0,width);
    BYTES(data,count,0);
    for (int i=0;i<count;++i) BYTES(data,210);
    FLOATS(data,width,0,width,14,-.2f,16);
    BYTES(data,2,255,255,255,255);
    FLOATS(data,0,14);
    BYTES(data,4,0,160,160,160,160,160,160,160,160);
    LCMeshReader reader = {.data=data};
    LCRegionalBuilding *plan = [[LCRegionalBuilding alloc] initWithReader:&reader];
    ReviewRequire(plan!=nil,[NSString stringWithFormat:@"Invalid %@ marquee fixture",sample]);
    return plan;
}

static void Marquees(NSArray<NSString *> *selection,SCNScene *scene,SCNNode *camera,SCNNode *sun,NSArray *palette,ReviewSave save) {
    NSArray *samples = @[@"cinema",@"theatre",@"deli",@"hotel",@"market"];
    scene.background.contents = [NSColor colorWithCalibratedRed:.62 green:.74 blue:.8 alpha:1];
    SetReviewShadow(sun,16,60,65,.78);
    for (NSString *sample in (selection.count ? selection : samples)) @autoreleasepool {
        ReviewRequire([samples containsObject:sample],[NSString stringWithFormat:@"Unknown marquee %@",sample]);
        LCRegionalBuilding *plan = MarqueePlan(sample);
        SCNNode *root = [SCNNode node];
        [scene.rootNode addChildNode:root];
        LCSceneInstallBuilding(LCBuildingGenerateAtDetail(@[plan],LCBuildingDetailClose),root,palette);
        LCMeshBatch *floor = [LCMeshBatch new];
        LCElevation e = ReviewElevation(plan,plan.walls[0],LCBuildingDetailClose,floor,floor,nil);
        LCSlab(e,floor,LCMeshPavers,-25,45,0,-25,25,LCUNIT);
        [root addChildNode:LCSceneMeshNode(floor.mesh,palette)];
        simd_float3 center = {plan.walls[0].width/2,2.62f,-2.35f};
        sun.simdPosition = center+LC3(13,19,-18);
        [sun simdLookAt:center];
        BOOL corner = [sample isEqualToString:@"deli"];
        camera.simdPosition = corner ? LC3(14,1.7f,-8) : center+LC3(6,-.97f,-11.2f);
        [camera simdLookAt:corner ? LC3(5.4f,2.55f,.9f) : center];
        camera.camera.fieldOfView = [sample isEqualToString:@"market"] ? 26 : 36;
        save([sample stringByAppendingPathExtension:@"png"],CGSizeMake(1440,840));
        [root removeFromParentNode];
    }
}

static void MuralViews(LCCityMap *city,simd_float2 center,ReviewShot shot) {
    float streetDistance = INFINITY, roofDistance = INFINITY, largeDistance=INFINITY;
    simd_float3 streetEye = {0}, streetTarget = {0}, roofEye = {0}, roofTarget = {0}, groundEye = {0}, groundTarget = {0};
    simd_float3 largeEye={0},largeTarget={0};
    NSUInteger roofs = 0,streets = 0,large=0;
    NSMutableIndexSet *pieces = [NSMutableIndexSet indexSet];
    BOOL ground = NO;
    for (NSInteger key=0;key<LCSurveyGridCount(city.grid);++key) @autoreleasepool {
        NSError *error;
        NSArray<LCRegionalBuilding *> *plans = [city.architecture plansForKey:key error:&error];
        ReviewRequire(plans!=nil,error.localizedDescription);
        for (LCRegionalBuilding *plan in plans) {
            for (LCBuildingWall *wall in plan.walls) {
                LCBuildingMural art;
                if (!LCBuildingWallMural(wall,plan,&art)) continue;
                ReviewRequire(art.width>=4 && art.width<=8,@"Painted width outside 4–8 m");
                BOOL roof = wall.facingRoof || wall.base>plan.street+1;
                if (roof) ++roofs;
                else ++streets;
                BOOL throwup=!roof && art.width>=7.f;
                if (throwup) ++large;
                [pieces addIndex:art.index];
                simd_float2 p = wall.start+wall.along*(art.left+art.width/2);
                simd_float2 n = {wall.along.y,-wall.along.x};
                simd_float2 eye = p+n*8+wall.along*2;
                float distance = simd_distance(p,center);
                if (roof && distance<roofDistance) {
                    roofDistance = distance;
                    roofEye = LCAtHeight(eye,art.bottom+2.7f);
                    roofTarget = LCAtHeight(p,art.bottom+art.height/2);
                    ground = NO;
                    for (LCBuildingWall *front in plan.walls) {
                        if (!front.mainFront) continue;
                        simd_float2 door = front.start+front.along*(front.width/2);
                        simd_float2 q = door+(simd_float2){front.along.y,-front.along.x}*7+front.along*2;
                        groundEye = LCAtHeight(q,[city bed:q]+1.70f);
                        groundTarget = LCAtHeight(door,plan.street+2.5f);
                        ground = YES;
                        break;
                    }
                } else if (!roof && (distance<streetDistance || (throwup && distance<largeDistance))) {
                    BOOL blocked = NO;
                    for (int i=1;i<=12 && !blocked;++i) blocked = CityBlocks(city,p+n*i,.6f);
                    if (blocked) continue;
                    if (distance<streetDistance) {
                        streetDistance = distance;
                        streetEye = LCAtHeight(eye,[city bed:eye]+1.7f);
                        streetTarget = LCAtHeight(p,art.bottom+art.height/2);
                    }
                    if (throwup && distance<largeDistance) {
                        largeDistance=distance;
                        largeEye=LCAtHeight(eye,[city bed:eye]+1.7f);
                        largeTarget=LCAtHeight(p,art.bottom+art.height/2);
                    }
                }
            }
        }
    }
    printf("Street pieces %lu (%lu at least 7m wide), roofs %lu, prints %lu\n",streets,large,roofs,pieces.count);
    ReviewRequire(isfinite(streetDistance) && isfinite(roofDistance),@"Missing street or roof mural");
    printf("Street [%g,%g,%g], roof [%g,%g,%g]\n",streetTarget.x,streetTarget.y,streetTarget.z,roofTarget.x,roofTarget.y,roofTarget.z);
    shot(@"Street",streetEye,streetTarget,42);
    if (isfinite(largeDistance)) shot(@"Throwup",largeEye,largeTarget,52);
    shot(@"Roof",roofEye,roofTarget,42);
    if (ground) shot(@"Ground",groundEye,groundTarget,56);
}

// Select camera positions from actual surveyed fixture records, not from
// hard-coded streets. The ray must leave the paired bin envelope without
// passing through another solid, and the eye must stand on usable ground.
static BOOL WasteCamera(LCCityMap *city,simd_float3 target,simd_float2 forward,float distance,float side,simd_float3 *eye) {
    simd_float2 right={forward.y,-forward.x};
    simd_float2 p=target.xz+forward*distance+right*side;
    float floor=[city bed:p];
    if (floor<0 || [city blocks:p radius:.4f altitude:floor+1.65f travelHeight:nil]) return NO;
    *eye=LCAtHeight(p,floor+1.85f);
    for (float t=.12f;t<=.70f;t+=.08f) {
        simd_float3 q=simd_mix(*eye,target,(simd_float3){t,t,t});
        if ([city blocks:q.xz radius:.18f altitude:q.y travelHeight:nil]) return NO;
    }
    return YES;
}

static void WasteViews(HWorld *world,ReviewShot shot) {
    LCCityMap *city=(LCCityMap *)world.city;
    NSMutableArray<LCFixture *> *green=[NSMutableArray array],*blue=[NSMutableArray array],*home=[NSMutableArray array];
    for (LCFixture *f in city.fixtures) {
        if (f.kind!=LCFixtureDecoration) continue;
        if ([f.decorationName isEqual:@"dumpster"]) [green addObject:f];
        else if ([f.decorationName isEqual:@"recycleDumpster"]) [blue addObject:f];
        else if ([f.decorationName isEqual:@"wheelieBin"]) [home addObject:f];
    }
    printf("Waste fixtures: %lu commercial, %lu recycling, %lu household.\n",
           (unsigned long)green.count,(unsigned long)blue.count,(unsigned long)home.count);
    simd_float3 pairEye={0},pairTarget={0},homeEye={0},homeTarget={0};
    float pairScore=INFINITY,homeScore=INFINITY;
    for (LCFixture *a in green) for (LCFixture *b in blue) {
        float gap=simd_distance(a.position.xz,b.position.xz);
        if (gap<1.98f || gap>2.65f || cosf(a.yaw-b.yaw)<.98f) continue;
        simd_float3 target=(a.position+b.position)*.5f+(simd_float3){0,.77f,0};
        simd_float2 forward={sinf(a.yaw),cosf(a.yaw)};
        float score=simd_distance(target.xz,world.player.position);
        if (score>=pairScore) continue;
        simd_float3 eye;
        if (WasteCamera(city,target,forward,6.1f,2.2f,&eye) || WasteCamera(city,target,forward,6.1f,-2.2f,&eye)) {
            pairEye=eye;pairTarget=target;pairScore=score;
        }
    }
    for (LCFixture *bin in home) {
        simd_float3 target=bin.position+(simd_float3){0,.62f,0};
        simd_float2 forward={sinf(bin.yaw),cosf(bin.yaw)};
        float score=simd_distance(target.xz,world.player.position);
        if (score>=homeScore) continue;
        simd_float3 eye;
        if (WasteCamera(city,target,forward,3.8f,1.4f,&eye) || WasteCamera(city,target,forward,3.8f,-1.4f,&eye)) {
            homeEye=eye;homeTarget=target;homeScore=score;
        }
    }
    ReviewRequire(isfinite(pairScore) && isfinite(homeScore),@"Missing visible commercial collection pair or domestic bin");
    printf("Waste collection [%g,%g,%g], household [%g,%g,%g]\n",pairTarget.x,pairTarget.y,pairTarget.z,
           homeTarget.x,homeTarget.y,homeTarget.z);
    shot(@"WasteCollection",pairEye,pairTarget,50);
    shot(@"HouseholdWaste",homeEye,homeTarget,43);
}

static void RailViews(LCCityMap *city,HRenderer *game,NSString *mode,ReviewShot shot) {
    NSDictionary *rail = city.elevatedRail;
    NSArray *stations = rail[@"stations"];
    NSDictionary *stair = [stations.firstObject[@"stairs"] firstObject];
    ReviewRequire(stair!=nil,@"No station stair to review");
    CheckSteel(game,rail);
    NSDictionary *station = stations[stations.count/2], *deck = [station[@"platforms"] firstObject];
    simd_float2 center = LCJSONRenderPoint(station[@"center"]), along = LCJSONRenderPoint(station[@"along"]);
    float height = [rail[@"height"] floatValue], start = [deck[@"start"] floatValue], offset = [deck[@"offset"] floatValue];
    simd_float3 (^platform)(float,float,float) = ^simd_float3(float x,float y,float z) {
        return LCAtHeight(center+along*z+(simd_float2){along.y,-along.x}*x,height+1.02f+y);
    };
    BOOL stores = [mode isEqualToString:@"--storefronts"], murals = [mode isEqualToString:@"--murals"];
    BOOL facades = [mode isEqualToString:@"--facades"];
    if (stores || murals) shot(@"Overview",platform(-15,12,start-13),platform(0,0,-8),48);
    if (stores || facades) {
        shot(@"Shops",platform(-9,0,start-5),platform(-17,-4,start+12),48);
        if (facades) shot(@"Upper",platform(-7.5f,2,-20),platform(-17,2,0),43);
        else shot(@"Row",platform(-9.5f,-2,start-76),platform(-17,-3,start-53),46);
        return;
    }
    if (murals) {
        MuralViews(city,center,shot);
        return;
    }
    simd_float2 foot = LCJSONRenderPoint(stair[@"low"]);
    simd_float2 axis = simd_normalize(LCJSONRenderPoint(stair[@"high"])-foot);
    simd_float3 (^entrance)(float,float,float) = ^simd_float3(float x,float y,float z) {
        return LCAtHeight(foot+axis*z+(simd_float2){axis.y,-axis.x}*x,y);
    };
    shot(@"Entrance",entrance(.55f,1.64f,-3.85f),entrance(0,2.03f,1.2f),56);
    shot(@"Tile",entrance(-7.3f,1.68f,3.1f),entrance(0,2.52f,5.1f),50);
    shot(@"Platform",platform(offset,1.62f,start+13),platform(0,1.32f,start-3),49);
    shot(@"Canopy",platform(offset,1.6f,-7),platform(offset*.78f,1.57f,5),55);
    shot(@"Overview",platform(-15,12,start-13),platform(0,0,-8),48);
}

static void StreetViews(HWorld *world,ReviewShot shot) {
    LCCityMap *city = (LCCityMap *)world.city;
    simd_float2 p = world.player.position, q = p+HForward(world.player.yaw)*24;
    float ground = [city bed:p];
    shot(@"Street",LCAtHeight(p,ground+2),LCAtHeight(q,ground+4),62);
    NSDictionary *station = [city.elevatedRail[@"stations"] firstObject];
    if (station) {
        simd_float2 target = LCJSONRenderPoint(station[@"center"]), eye = target-LCJSONRenderPoint(station[@"along"])*52;
        shot(@"Station",LCAtHeight(eye,2),LCAtHeight(target,6),62);
        shot(@"District",LCAtHeight(p,145),LCAtHeight(target,0),62);
    }
}

// A repeatable street-level capture can use arbitrary map coordinates:
//   MAP --view OUTPUT east-north-block ex ey ez tx ty tz  [NAME ex ey ez tx ty tz ...]
// Eye and target use the same metre/Y-up convention as the runtime camera.
static void CaptureViews(NSArray<NSString *> *args,LCCityMap *city,ReviewShot shot) {
    NSMutableSet *saved=[NSMutableSet set];
    for (NSUInteger i=4; i<args.count; i+=7) {
        NSString *name=args[i];
        NSCharacterSet *safe=[NSCharacterSet characterSetWithCharactersInString:
                             @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-"];
        ReviewRequire(name.length && ![saved containsObject:name] &&
                      [name rangeOfCharacterFromSet:safe.invertedSet].location==NSNotFound,@"Invalid or duplicate view name");
        [saved addObject:name];
        float f[6];
        for (int j=0;j<6;++j) {
            NSScanner *number=[NSScanner scannerWithString:args[i+1+j]];
            ReviewRequire([number scanFloat:&f[j]] && number.isAtEnd && isfinite(f[j]),@"Expected finite view coordinates");
        }
        simd_float3 eye=LC3(f[0],f[1],f[2]),target=LC3(f[3],f[4],f[5]);
        ReviewRequire([city contains:eye.xz margin:0] && simd_distance(eye.xz,target.xz)>.01,@"Invalid map viewpoint");
        shot(name,eye,target,58);
    }
}

static void CaptureSurvey(NSArray<NSString *> *args,HWorld *world,LCCityMap *city,SCNRenderer *renderer) {
    NSString *mode=args[2];
    BOOL marquees = [mode isEqualToString:@"--marquees"];
    BOOL views = [mode isEqualToString:@"--view"];
    BOOL waste = [mode isEqualToString:@"--waste"];
    if (views) ReviewRequire(args.count>=11 && (args.count-4)%7==0,@"Expected OUTPUT and NAME eye-x eye-y eye-z target-x target-y target-z per view");
    else ReviewRequire(args.count==4 || (args.count>4 && marquees),@"Expected an output directory");
    NSURL *output = [NSURL fileURLWithPath:args[3] isDirectory:YES];
    ReviewSave save = ^(NSString *file,CGSize size) { @autoreleasepool {
        NSImage *image = [renderer snapshotAtTime:0 withSize:size antialiasingMode:SCNAntialiasingModeMultisampling4X];
        NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithData:image.TIFFRepresentation];
        ReviewSavePNG(bitmap,[output URLByAppendingPathComponent:file]);
    }};
    if (marquees || [mode isEqualToString:@"--facade-cuts"]) {
        SCNScene *scene = [SCNScene scene];
        SCNNode *camera = [SCNNode node], *sun = [SCNNode node], *fill = [SCNNode node];
        camera.camera = [SCNCamera camera];
        camera.camera.zFar = 4000;
        sun.light = [SCNLight light];
        sun.light.type = SCNLightTypeDirectional;
        sun.light.intensity = 1150;
        sun.light.castsShadow = YES;
        sun.light.shadowMapSize = CGSizeMake(4096,4096);
        sun.light.shadowRadius = 2;
        sun.light.automaticallyAdjustsShadowProjection = NO;
        SetReviewShadow(sun,790,2500,3000,.55);
        sun.simdPosition = LC3(-520,1300,360);
        [sun simdLookAt:LC3(0,0,0)];
        fill.light = [SCNLight light];
        fill.light.type = SCNLightTypeAmbient;
        fill.light.intensity = 610;
        for (SCNNode *node in @[camera,sun,fill]) [scene.rootNode addChildNode:node];
        renderer.scene = scene;
        renderer.pointOfView = camera;
        NSArray *palette = ReviewPalette(city);
        if (marquees) Marquees([args subarrayWithRange:NSMakeRange(4,args.count-4)],scene,camera,sun,palette,save);
        else FacadeCuts(city,scene,camera,sun,palette,save);
        return;
    }
    WorldScene *worldScene;
    HRenderer *game = ReviewRenderer(world,&worldScene);
    renderer.scene = game.scene;
    renderer.pointOfView = game.camera;
    // A command-line renderer has no AppKit frame pool. Retire each shot before the next section streams in.
    ReviewShot shot = ^(NSString *name,simd_float3 eye,simd_float3 target,CGFloat fov) { @autoreleasepool {
        CGSize size = CGSizeMake(1600,960);
        SCNNode *view = [SCNNode node];
        view.simdPosition = eye;
        [view simdLookAt:target up:LC3(0,1,0) localFront:LC3(0,0,-1)];
        simd_float4x4 pose = view.simdTransform;
        game.camera.camera.fieldOfView = fov;
        if (views || waste) {
            // Vehicle/pedestrian streaming follows the observer, not the debug camera.
            world.photoMode=YES;
            world.player.position=eye.xz;
            for (int j=0;j<20;++j) Tick(world,(HarborInput){0});
        }
        for (int i=0;i<300;++i) @autoreleasepool {
            [game updateWorld:world dt:1.f/60 viewport:size cameraPose:&pose];
            LCCityScenery *scenery = (LCCityScenery *)worldScene.renderer;
            if ([scenery isKindOfClass:LCCityScenery.class] && scenery.buildingsReady) {
                save([name stringByAppendingPathExtension:@"png"],size);
                return;
            }
            [NSThread sleepForTimeInterval:.02];
        }
        ReviewRequire(NO,[NSString stringWithFormat:@"Building stream timed out before %@",name]);
    }};
    if (views) CaptureViews(args,city,shot);
    else if (waste) WasteViews(world,shot);
    else if ([mode isEqualToString:@"--garages"]) CheckGarages(world,shot);
    else if ([mode isEqualToString:@"--streets"]) StreetViews(world,shot);
    else if ([@[@"--stations",@"--murals",@"--storefronts",@"--facades"] containsObject:mode]) RailViews(city,game,mode,shot);
    else ReviewRequire(NO,[NSString stringWithFormat:@"Unknown review mode %@",mode]);
}

static void RunSurvey(NSArray<NSString *> *args) {
    ReviewRequire(args.count>=3,@"Expected a map directory and review mode");
    NSURL *directory = [NSURL fileURLWithPath:args[1] isDirectory:YES];
    HWorld *world = ReviewWorld(directory);
    LCCityMap *city = (LCCityMap *)world.city;
    ReviewRequire(HCityReadChart(city,nil),@"Cannot load city chart");
    NSString *mode = args[2];
    if ([mode isEqualToString:@"--drive"]) {
        CheckDrive(world);
        CheckGarages(ReviewWorld(directory),nil);
        return;
    }
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    ReviewRequire(device!=nil,@"Cannot open Metal device");
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];
    @try {
        @autoreleasepool { CaptureSurvey(args,world,city,renderer); }
    } @finally {
        renderer.pointOfView=nil;
        renderer.scene=nil;
        [SCNTransaction flush];
    }
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        @try {
            RunSurvey(NSProcessInfo.processInfo.arguments);
        } @catch (NSException *exception) {
            fprintf(stderr,"%s\n",exception.reason.UTF8String);
            return 1;
        }
    }
    return 0;
}
