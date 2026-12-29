#import "Checks.h"

typedef struct {
    NSInteger key, opening;
    __unsafe_unretained LCRegionalBuilding *plan;
    __unsafe_unretained LCBuildingWall *wall;
    LCWindowBay bay;
    LCFacadeRect piece;
    simd_float2 near, axle, normal;
} GlassSite;

// Return the owning plan as well as the measured opening in the starting district.
static LCRegionalBuilding *FindWindow(HWorld *world, GlassSite *site) {
    LCCityMap *map = (LCCityMap *)world.city;
    simd_int2 cell = [map cell:world.player.position];
    float half = HCarModel.sedan.halfSize.y;
    for (int dz = -1; dz <= 1; ++dz) for (int dx = -1; dx <= 1; ++dx) {
        int x = cell.x+dx, y = cell.y+dz;
        if (x<0 || y<0 || x>=map.grid.columns || y>=map.grid.rows) continue;
        NSInteger key = LCSurveyGridKey(map.grid,x,y);
        NSArray *plans = [map.architecture plansForKey:key error:NULL];
        HCheck(plans);
        for (LCRegionalBuilding *plan in plans) for (LCBuildingWall *wall in plan.walls) {
            if (!wall.front || ![wall hasBase:plan]) continue;
            simd_float2 normal = {wall.along.y,-wall.along.x};
            NSData *data = LCStreetTiles(plan,wall);
            const LCStreetTile *tiles = data.bytes;
            for (NSUInteger index = 0; index < data.length/sizeof(*tiles); ++index) {
                LCWindowBay bay = tiles[index].window;
                if (!bay.measured) continue;
                NSData *pieces = LCWindowBayPanes(bay);
                const LCFacadeRect *panes = pieces.bytes;
                if (pieces.length<=sizeof(*panes)) continue;
                for (NSUInteger i = 0; i < pieces.length/sizeof(*panes); ++i) {
                    LCFacadeRect pane = panes[i];
                    float center = LCFacadeRectCenter(pane).x;
                    // Both bumpers must stay on the same straight wall for nine frames at 12 m/s.
                    if (LCFacadeRectWidth(pane)<=.35f || center<half || wall.width-center<half+12.f*9/60) continue;
                    simd_float2 contact = wall.start+wall.along*center+normal*LCStreetProjection(plan,wall);
                    simd_float2 near = contact+normal*.57f, axle = contact+normal*2.39f;
                    if (![world clear:near radius:.38f] || ![world clear:axle radius:1.04f] ||
                        ![world clear:axle-normal*1.43f radius:.9f] || ![world clear:axle+normal*1.43f radius:.9f] ||
                        !LCFacadeRectContains(pane,(simd_float2){center,[map bed:near]+1.32f}) ||
                        !LCFacadeRectContains(pane,(simd_float2){center,[map bed:axle]+1.05f})) continue;
                    *site = (GlassSite){key,index,plan,wall,bay,pane,near,axle,normal};
                    return plan;
                }
            }
        }
    }
    NSCAssert(NO, @"Missing accessible split window");
    return nil;
}

static LCMeshGroup *Group(LCMesh *mesh, NSInteger slot) {
    for (LCMeshGroup *group in mesh.groups) if (group.slot==slot) return group;
    return nil;
}

static simd_float3 Position(const float *v, uint32_t i) {
    return (simd_float3){v[i*8],v[i*8+1],v[i*8+2]};
}

// Measure the triangles of one wall with a window, an open arch and a garage.
static void CheckCuts(GlassSite site) {
    LCMeshBatch *batch = [LCMeshBatch new];
    LCElevation e = {.plan=site.plan,.wall=site.wall,.detail=LCBuildingDetailClose,
                     .shell=batch,.upper=batch,.street=batch};
    LCFacadeRect band = {0,10,0,4};
    LCFacadeCut cuts[] = {{{0,1,1,3},.22f,NO},{{2,4,0,3},2.55f,YES},{{5,9,0,3},11.5f,NO}};
    for (int i = 0; i < 3; ++i) {
        LCSubtractOpening(e,cuts[i],&band,0);
        LCLining(e,cuts[i],batch,8,0,1,nil);
    }
    LCBlindPanel(e,LCMasonrySlot(e),band.l,band.r,band.b,band.t,0);
    LCMesh *mesh = batch.mesh;
    const float *v = mesh.vertices.bytes;
    float front = 0, lining = 0;
    for (LCMeshGroup *group in mesh.groups) {
        const uint32_t *ids = group.indices.bytes;
        for (NSUInteger i = 0; i < group.indices.length/sizeof(*ids); i+=3) {
            simd_float3 a = Position(v,ids[i]);
            simd_float3 cross = simd_cross(Position(v,ids[i+1])-a,Position(v,ids[i+2])-a);
            simd_float3 normal = {v[8*ids[i]+3],v[8*ids[i]+4],v[8*ids[i]+5]};
            HCheck(simd_dot(cross,normal)>0);
            if (normal.x==site.wall.along.y && normal.z==-site.wall.along.x) {
                HCheck(group.slot==LCBlindWallSlot(site.plan));
                front += simd_length(cross)/2;
            } else lining += simd_length(cross)/2;
        }
    }
    float archArea = 6*sinf(M_PI/12), archLength = 24*sinf(M_PI/24);
    HCheck(fabsf(front-(40-2-4-archArea-12))<.003f);
    HCheck(fabsf(lining-(6*.22f+(6+archLength)*2.55f+14*11.5f))<.01f);
}

static HEffects Step(HWorld *world, HarborInput input) {
    return [world tick:input dt:1.f/60 aspect:16.f/9];
}

static void Advance(HWorld *world, int frames) {
    for (int i = 0; i < frames; ++i) Step(world,(HarborInput){0});
}

static void Tap(HWorld *world, BOOL jump) {
    Step(world,(HarborInput){.shutter=true,.jump=jump});
    Advance(world,26);
}

static void CheckImpact(GlassSite site, NSData *key) {
    HWorld *world = HTestWorld();
    LCCityMap *map = (LCCityMap *)world.city;
    HCar *car = [[HCar alloc] initWithID:@"kuruma" position:site.axle yaw:HBearing(-site.normal) style:0 model:HCarModel.sedan];
    world.cars = @[car];
    [world.player enter:HActivityDriving vehicle:car.identifier at:site.axle];
    car.speed = 2;
    Advance(world,4);
    HCheck(!map.windowHitCount);
    car.position = site.axle;
    car.speed = 9;
    Advance(world,1);
    HCheck(car.speed<0 && [[map damageForKey:site.key][key] isEqualToSet:[NSSet setWithObject:LCFacadeRectKey(site.piece)]]);
    simd_float2 along = site.wall.along, scrape = site.near+site.normal*.49f;
    car.position = scrape;
    car.yaw = HBearing(along-site.normal*.1f);
    car.speed = 12;
    Advance(world,9);
    simd_float2 travel = car.position-scrape;
    HCheck(simd_dot(travel,along)>1.5f && simd_dot(travel,site.normal)>-.025f && car.speed>10);
}

static void CheckGlass(void) {
    HWorld *world = HTestWorld();
    LCCityMap *map = (LCCityMap *)world.city;
    GlassSite site;
    __attribute__((objc_precise_lifetime)) LCRegionalBuilding *plan = FindWindow(world,&site);
    CheckCuts(site);
    NSData *split = LCWindowBayPanes((LCWindowBay){{0,2,0,1.6f},1,YES});
    HCheck(split.length==2*sizeof(LCFacadeRect));
    for (int i = 0; i < 2; ++i)
        HCheck(!LCFacadeRectContains(((const LCFacadeRect *)split.bytes)[i],(simd_float2){1,.8f}));
    world.player.position = site.axle;
    world.cameraYaw = HBearing(-site.normal);
    Tap(world,NO);
    HCheck(!map.windowHitCount);
    world.player.position = site.near;
    world.cameraYaw = HBearing(site.normal);
    Tap(world,NO);
    world.cameraYaw = HBearing(-site.normal);
    world.photoMode = YES;
    HCheck(Step(world,(HarborInput){.shutter=true}).photoTaken);
    world.photoMode = NO;
    Tap(world,YES);
    HCheck(world.player.jumpElapsed && !world.player.swingAge && !map.windowHitCount);
    // The authored jump can outlast the old fixed delay. Bound the wait by its clock.
    int frames = (int)ceilf(world.player.jumpDuration * 60);
    for (int i = 0; i < frames && world.player.jumpElapsed; ++i) Step(world,(HarborInput){0});
    HCheck(!world.player.jumpElapsed && !map.windowHitCount);
    Step(world,(HarborInput){.shutter=true});
    HCheck(world.player.swingAge && !map.windowHitCount);
    Advance(world,26);
    NSData *key = LCWindowBayKey(site.bay,site.wall);
    LCBuildingDamage *damage = [map damageForKey:site.key];
    HCheck([damage[key] isEqualToSet:[NSSet setWithObject:LCFacadeRectKey(site.piece)]] && map.windowHitCount==1);
    Tap(world,NO);
    HCheck(map.windowHitCount==1 && !world.player.swingAge);
    LCMesh *chips = [map debrisAt:[map windowHitTime:0]+.16f];
    HCheck(chips.groups.firstObject.indices.length==24*2*12);
    NSData *data = LCStreetTiles(plan,site.wall);
    NSInteger slot = ((const LCStreetTile *)data.bytes)[site.opening].slot;
    for (LCBuildingDetail level = LCBuildingDetailFlat; level <= LCBuildingDetailClose; ++level) {
        LCBuildingOutput *intact = LCBuildingGenerateAtDetail(@[plan],level);
        LCBuildingOutput *broken = LCBuildingGenerate(@[plan],@[@(level)],damage,nil);
        HCheck(Group(intact.shell,slot) && !Group(intact.street,slot));
        HCheck(Group(broken.street,LCMeshWindowRecess) && Group(broken.street,slot));
        HCheck(![broken.street.vertices isEqual:intact.street.vertices]);
    }
    NSData *panes = LCWindowBayPanes(site.bay);
    const LCFacadeRect *pieces = panes.bytes;
    LCFacadeRect adjacent = {0};
    for (NSUInteger i = 0; i < panes.length/sizeof(*pieces); ++i) {
        if (memcmp(&pieces[i],&site.piece,sizeof(site.piece)) && LCFacadeRectWidth(pieces[i])>.05f &&
            LCFacadeRectHeight(pieces[i])>.05f) { adjacent = pieces[i]; break; }
    }
    HCheck(LCFacadeRectWidth(adjacent)>0);
    simd_float2 center = LCFacadeRectCenter(adjacent);
    simd_float2 start = site.near+site.wall.along*(center.x-LCFacadeRectCenter(site.piece).x);
    [map strike:start direction:-site.normal reach:.95f height:center.y time:world.elapsed];
    NSSet *both = [NSSet setWithObjects:LCFacadeRectKey(site.piece),LCFacadeRectKey(adjacent),nil];
    HCheck([[map damageForKey:site.key][key] isEqualToSet:both]);
    NSArray *reloaded = [map.architecture plansForKey:site.key error:NULL];
    NSMutableArray *levels = [NSMutableArray arrayWithCapacity:reloaded.count];
    for (NSUInteger i = 0; i < reloaded.count; ++i) [levels addObject:@(LCBuildingDetailClose)];
    LCBuildingOutput *reload = LCBuildingGenerate(reloaded,levels,[map damageForKey:site.key],nil);
    HCheck(Group(reload.street,LCMeshWindowRecess));
    CheckImpact(site,key);
    printf("PASS: range, frame, two panes, repeat, photo, jump, LODs, reload and car at (%g, %g)\n",site.near.x,site.near.y);
}

static void CheckSecondaryGroundFloors(NSArray<LCRegionalBuilding *> *plans) {
    BOOL checked = NO;
    for (LCRegionalBuilding *plan in plans) {
        for (LCBuildingWall *wall in plan.walls) {
            if (wall.streetFront || wall.front || !wall.runs.count) continue;
            NSData *data = LCStreetTiles(plan,wall);
            if (![wall hasBase:plan]) {
                HCheck(!data.length);
                continue;
            }
            const LCStreetTile *tiles = data.bytes;
            BOOL door = NO, glass = NO;
            for (NSUInteger i = 0; i < data.length/sizeof(*tiles); i++) {
                LCStreetTile tile = tiles[i];
                LCWindowBay hit;
                if (tile.slot == LCMeshEntrance) {
                    HCheck(!LCBuildingWallWindow(wall,LCFacadeRectCenter(tile.area),plan,&hit));
                    door = YES;
                } else {
                    HCheck(tile.window.measured && LCBuildingWallWindow(wall,LCFacadeRectCenter(tile.window.rect),plan,&hit));
                    HCheck([LCFacadeRectKey(hit.rect) isEqual:LCFacadeRectKey(tile.window.rect)]);
                    glass = YES;
                }
            }
            HCheck(!door && glass); // No mapped entrance on this return.
            checked = YES;
        }
    }
    HCheck(checked);
}

void HCheckInteriors(void) {
    CheckGlass();
    LCCityMap *map=HTestCity();
    simd_int2 cell=[map cell:(simd_float2){150,50}];
    NSArray *plans=[map.architecture plansForKey:LCSurveyGridKey(map.grid,cell.x,cell.y) error:NULL];
    CheckSecondaryGroundFloors(plans);
    for (LCBuildingDetail level = LCBuildingDetailFlat; level <= LCBuildingDetailClose; ++level) {
        LCBuildingOutput *output = LCBuildingGenerateAtDetail(plans,level);
        LCMesh *parts[] = {output.upper,output.shell};
        BOOL photos = NO;
        for (NSUInteger part = 0; part < 2; part++) {
            const float *v = parts[part].vertices.bytes;
            for (LCMeshGroup *group in parts[part].groups) {
                if (part == 0) {
                    HCheck(!LCMeshIsFittedWindow(group.slot));
                    HCheck(group.slot!=(level==LCBuildingDetailClose ? LCMeshWindowRecess : 45));
                }
                if (!LCMeshIsElevation(group.slot)) continue;
                if (part == 0 || level == LCBuildingDetailFlat) photos = YES;
                const uint32_t *ix = group.indices.bytes;
                for (NSUInteger i = 0; i < group.indices.length/sizeof(*ix); ++i) {
                    const float *uv = v+ix[i]*8+6;
                    HCheck(uv[0]>=-.0001f && uv[0]<=1.0001f && uv[1]>=-.0001f && uv[1]<=1.0001f);
                }
            }
        }
        HCheck(photos);
    }
}
