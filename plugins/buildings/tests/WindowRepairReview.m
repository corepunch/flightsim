#import "../src/LCBuilding.h"

static void Check(BOOL pass,NSString *message) {
    if(!pass)[NSException raise:@"WindowRepairReview" format:@"%@",message];
}
static NSArray *Vec3(vector_float3 p) {return @[@(p.x),@(p.y),@(p.z)];}
static float Area(LCFacadeRect r) {return LCFacadeRectWidth(r)*LCFacadeRectHeight(r);}
static NSUInteger Triangles(LCMesh *mesh,NSInteger slot) {
    NSUInteger count=0;for(LCMeshGroup *group in mesh.groups)if(group.slot==slot)count+=group.indices.length/(sizeof(uint32_t)*3);return count;
}
static void AuditUnboundedProceduralOpenings(LCRegionalBuilding *plan,LCBuildingWall *wall) {
    LCFacadeRect area={0,wall.width,wall.base,wall.top};LCPlate *plate=[LCPlate new];
    plate.photo=(LCPlatePhoto){LCMeshBrick,LCZERO,LC2(1,1)};
    for(NSUInteger i=0;i<13;i++) {
        float x=.12f+(wall.width-.24f)*(i+.5f)/13.f,y=wall.base+.35f;
        LCWindowBay bay={.measured=YES,.rect={x-.07f,x+.07f,y,y+.24f}};
        [plate insertBay:bay photo:(LCPlatePhoto){LCMeshStreetWindow,LCZERO,LC2(1,1)} lining:NSNotFound area:area];
    }
    LCMeshBatch *shell=[LCMeshBatch new],*upper=[LCMeshBatch new],*street=[LCMeshBatch new];
    LCElevation e={.plan=plan,.wall=wall,.shell=shell,.upper=upper,.street=street,.balconies=[LCMeshBatch new],
        .detail=LCBuildingDetailClose,.facadeRenderStyle=LCBuildingFacadeRenderStyleProceduralUpper};
    LCUpperPhotoSurface(e,plate,area);
    Check(plate.openings.length==13*sizeof(LCPlateOpening),@"Synthetic plate did not retain all 13 openings");
    Check(Triangles(upper.mesh,LCMeshStreetWindow)==26,@"Procedural backing dropped one of 13 measured openings");
}
static void AuditRepair(LCRegionalBuilding *p,LCBuildingWall *wall,LCWindowBay bay,NSInteger floor,
                        NSMutableArray *examples) {
    LCFacadeRect r=bay.rect;
    LCWindowBay hit;
    Check(LCBuildingWallWindow(wall,LCFacadeRectCenter(r),p,&hit)&&hit.finish==bay.finish&&
          [LCFacadeRectKey(hit.rect)isEqual:LCFacadeRectKey(r)],@"Damage and render opening disagree");
    Check(r.b>=[p floorBase:floor]-.002f && r.t<=[p floorBase:floor+1]+.002f,@"Window straddles the floor line");
    Check(p.use!=LCBuildingUseVilla && p.use!=LCBuildingUseHotel && !wall.facingRoof && bay.depth>0,@"Protected opening");
    if(!floor)for(LCBuildingOpening *door in wall.front.openings)Check(door.right<=r.l || door.left>=r.r,@"Touches a real door");
    NSData *lights=LCWindowBayPanes(bay);
    const LCFacadeRect *panes=lights.bytes;
    NSSet *broken=nil;
    if(bay.finish==LCWindowBoarded)Check(!lights.length,@"Timber must not produce glass shards");
    else {
        Check(lights.length==2*sizeof(LCFacadeRect),@"Refitted joinery should have two actual lights");
        __block float area=0;
        LCWindowBayBars(bay,^(LCFacadeRect frame,BOOL stile){(void)stile;area+=Area(frame);});
        for(NSUInteger i=0;i<2;i++)area+=Area(panes[i]);
        Check(fabsf(area-Area(r))<.003f,@"Frame/panes gap or duplicate coverage");
        broken=[NSSet setWithObject:LCFacadeRectKey(panes[0])];
    }
    for(LCBuildingDetail level=LCBuildingDetailSkyline;level<=LCBuildingDetailClose;level++) {
        LCMeshBatch *batch=[LCMeshBatch new];
        LCElevation e={.plan=p,.wall=wall,.shell=batch,.upper=batch,.street=batch,.balconies=batch,.detail=level};
        LCDrawWindowRepair(e,batch,bay,LCClose(e)?bay.depth:0,broken);
        LCMesh *mesh=batch.mesh;
        Check(mesh.vertices.length>0,@"Missing repair mesh");
        const float *v=mesh.vertices.bytes;
        vector_float2 in=LC2(-wall.along.y,wall.along.x);
        NSUInteger nv=mesh.vertices.length/LCMeshStride;NSInteger wood=0,glass=0,dark=0;
        for(NSUInteger i=0;i<nv;i++) {
            const float *a=v+8*i;
            float x=simd_dot(LC2(a[0],a[2])-wall.start,wall.along);
            float z=simd_dot(LC2(a[0],a[2])-wall.start,in);
            Check(x>=r.l-.001f&&x<=r.r+.001f&&a[1]>=r.b-.001f&&a[1]<=r.t+.001f&&z>=-.001f&&z<=bay.depth+.001f,@"Finish escapes original reveal");
            Check(isfinite(a[6])&&isfinite(a[7])&&fabsf(simd_length(LC3(a[3],a[4],a[5]))-1)<.001f,@"Missing normal/UV");
        }
        for(LCMeshGroup *g in mesh.groups) {
            NSUInteger tris=g.indices.length/(sizeof(uint32_t)*3);const uint32_t *idx=g.indices.bytes;
            if(LCMeshIsFittedFacade(g.slot))glass+=tris;
            else if(g.slot==LCMeshWoodWalk||g.slot==LCArchitecturePanelNamed(@"weathered-blue-siding"))wood+=tris;
            else if(g.slot==LCMeshWindowRecess)dark+=tris;
            else Check(g.slot==LCMeshJoint || g.slot==LCMeshPlasterTrim(),@"Unexpected repair material");
            for(NSUInteger t=0;t<tris;t++) {
                Check(idx[t*3]<nv&&idx[t*3+1]<nv&&idx[t*3+2]<nv,@"Invalid index");
                const float *a=v+8*idx[t*3],*b=v+8*idx[t*3+1],*c=v+8*idx[t*3+2];
                vector_float3 A=LC3(a[0],a[1],a[2]),B=LC3(b[0],b[1],b[2]),C=LC3(c[0],c[1],c[2]);
                Check(simd_dot(simd_cross(B-A,C-A),LC3(a[3],a[4],a[5]))>.0000001f,@"Inverted or degenerate face");
            }
        }
        if(bay.finish==LCWindowBoarded)Check(wood>0&&glass==0,@"Uncovered/emissive glazing at boarded bay");
        else Check(wood==0&&glass==2&&dark==2,@"One damaged pane must not break the second");
    }
    vector_float2 point=wall.start+wall.along*LCFacadeRectCenter(r).x;
    vector_float2 outward=LC2(wall.along.y,-wall.along.x);
    vector_float3 target=LC3(point.x,LCFacadeRectCenter(r).y,point.y);
    float d=LCDetachedUse(p.use)?7.4f:10.4f;
    vector_float2 eye=point+outward*d+wall.along*d*.27f;
    [examples addObject:@{@"district":LCDistrictArtProfile(p.districtArt)[@"name"],@"seed":@(p.seed),
        @"finish":bay.finish==LCWindowBoarded?@"boarded":@"refitted",@"house":@(LCDetachedUse(p.use)),@"floor":@(floor),
        @"camera":Vec3(LC3(eye.x,p.street+1.86f,eye.y)),@"target":Vec3(target),
        @"normal":@[@(outward.x),@(outward.y)],@"front":@(wall.mainFront),@"width":@(LCFacadeRectWidth(r)),@"height":@(LCFacadeRectHeight(r))}];
}

int main(int argc,const char *argv[]) {@autoreleasepool {
    Check(argc>=2&&argc<=3,@"Expected buildings.plan [report.json]");
    NSError *err=nil; LCRegionalPlans *plans=[[LCRegionalPlans alloc]initWithData:[NSData dataWithContentsOfFile:@(argv[1])] error:&err];
    LCSurveyGrid grid={0}; Check(plans&&LCSurveyGridInit(&grid,plans.low),@"Cannot read packaged plans");
    NSMutableDictionary *counts=[NSMutableDictionary dictionary];NSMutableArray *examples=[NSMutableArray array];
    NSUInteger buildings=0,upper=0,houses=0,boards=0,refits=0,unboundedCases=0;
    for(NSInteger k=0;k<LCSurveyGridCount(grid);k++) @autoreleasepool {
        NSArray *rows=[plans plansForKey:k error:&err];Check(rows&&!err,@"Cannot decode cell");
        for(LCRegionalBuilding *p in rows) {
            buildings++;
            NSString *name=LCDistrictArtProfile(p.districtArt)[@"name"]?:@"legacy";
            NSMutableArray<NSNumber *> *n=counts[name];
            if(!n)counts[name]=n=[@[@0,@0,@0] mutableCopy];
            __block NSUInteger total=0,planks=0,sashes=0;
            void (^record)(LCWindowBay,NSInteger,LCBuildingWall *)=^(LCWindowBay bay,NSInteger floor,LCBuildingWall *w){
                total++;planks+=bay.finish==LCWindowBoarded;sashes+=bay.finish==LCWindowRefitted;
                if(bay.finish)AuditRepair(p,w,bay,floor,examples);
            };
            BOOL checkedUnbounded=NO;
            for(LCBuildingWall *wall in p.walls) {
                NSInteger wallFinish=LCBlindWallSlot(p);
                if(!checkedUnbounded&&!wall.plate&&wall.width>3.5f&&wall.top-wall.base>1.0f&&
                   (wallFinish==8||wallFinish==LCMeshBrick||wallFinish==LCMeshWeatheredPlaster())) {
                    AuditUnboundedProceduralOpenings(p,wall);checkedUnbounded=YES;unboundedCases++;
                }
                if(LCDetachedUse(p.use)) {
                    for(NSInteger f=0;f<p.floors;f++)LCHouseWindowBays(p,wall,f,^(LCWindowBay bay,NSUInteger seq){(void)seq;record(bay,f,wall);});
                    continue;
                }
                if(p.open||p.use==LCBuildingUseGarage||p.use==LCBuildingUseSkybridge)continue;
                LCWindowRepairRun job=LCWindowRepairForWall(p,wall);
                for(LCBuildingRun *run in wall.runs)if(run.count)
                for(NSInteger f=MAX(1,[wall firstFloor:p]);f<p.floors;) {
                    NSRange range=[wall exposure:p floor:f];
                    if(range.location==NSNotFound||!range.length){f++;continue;}
                    for(LCPhotoTile *tile in LCPhotoElevationTiles(p,run,range)) {
                        NSInteger course=[p floorIndexAt:LCFacadeRectCenter(tile.area).y];
                        LCPlate *near=LCPhotoElevationPlateForWall(tile,LCBuildingDetailClose,job,course);
                        LCPlate *far=LCPhotoElevationPlateForWall(tile,LCBuildingDetailSkyline,job,course);
                        LCPlate *base=LCPhotoElevationPlate(tile,LCBuildingDetailClose);
                        Check(base.openings.length==near.openings.length,@"Window count changed");
                        const LCPlateOpening *all=near.openings.bytes,*original=base.openings.bytes,*sky=far.openings.bytes;
                        NSUInteger count=0;
                        for(NSUInteger i=0;i<near.openings.length/sizeof(*all);i++) {
                            LCWindowBay b=all[i].bay;
                            Check([LCFacadeRectKey(b.rect)isEqual:LCFacadeRectKey(original[i].bay.rect)]&&b.depth==original[i].bay.depth,@"Surveyed opening geometry changed");
                            record(b,course,wall);
                            if(b.finish) {
                                Check(count<far.openings.length/sizeof(*sky)&&sky[count].bay.finish==b.finish&&
                                      [LCFacadeRectKey(sky[count].bay.rect)isEqual:LCFacadeRectKey(b.rect)],@"Far LOD drops or shifts a repair");
                                count++;
                            }
                        }
                        Check(count==far.openings.length/sizeof(*sky),@"Unexpected skyline repair");
                    }
                    f=NSMaxRange(range);
                }
            }
            if(LCDetachedUse(p.use))houses+=total;else upper+=total;
            n[0]=@(n[0].unsignedIntegerValue+total);n[1]=@(n[1].unsignedIntegerValue+planks);n[2]=@(n[2].unsignedIntegerValue+sashes);
            boards+=planks;refits+=sashes;
            Check(planks+sashes<=5 && !(planks&&sashes),@"Scattershot repair rather than single tenant frontage");
            if(!LCDistrictArtProfile(p.districtArt)[@"windowRepair"]) Check(!planks&&!sashes,@"Unconfigured district was modified");
        }
    }
    Check(buildings>1400&&upper>20000&&houses>1000&&boards>=5&&refits>=5&&boards+refits<(upper+houses)*.025&&unboundedCases>0,@"Missing or excessive repairs or procedural opening coverage");
    NSDictionary *report=@{@"buildings":@(buildings),@"upperBays":@(upper),@"detachedBays":@(houses),@"boarded":@(boards),@"refitted":@(refits),@"districts":counts,@"windows":examples};
    if(argc==3)Check([[NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingSortedKeys error:&err] writeToFile:@(argv[2]) atomically:YES],@"Report write failed");
    printf("PASS %lu buildings: %lu upper photo + %lu detached measured bays; %lu boarded, %lu refitted. Fit, glass, all 3 detail levels and district policy checked.\n",buildings,upper,houses,boards,refits);
    return 0;
}}
