// Audit only: sample the same settled native scene and the same packed plans
// as CrowdReview. A projected center is a candidate until a real SceneKit ray
// confirms the surface; a partial/occluded sign is deliberately not counted.
#import "Checks.h"

static BOOL Probe(SCNRenderer *r,simd_float3 eye,simd_float3 p,CGSize size,simd_float2 *pixel) {
    SCNVector3 screen=[r projectPoint:SCNVector3FromFloat3(p)];
    if(screen.z<=0||screen.z>=1||screen.x<0||screen.y<0||screen.x>=size.width||screen.y>=size.height)return NO;
    *pixel=(simd_float2){screen.x,screen.y};
    simd_float3 end=p+simd_normalize(p-eye)*.45f;
    NSArray<SCNHitTestResult *> *hits=[r.scene.rootNode hitTestWithSegmentFromPoint:SCNVector3FromFloat3(eye)
        toPoint:SCNVector3FromFloat3(end) options:@{SCNHitTestOptionSearchMode:@(SCNHitTestSearchModeClosest),SCNHitTestIgnoreHiddenNodesKey:@YES}];
    return hits.count && simd_distance(SCNVector3ToFloat3(hits.firstObject.worldCoordinates),p)<.55f;
}

void HAuditFacadeIdentity(NSString *label,LCCityMap *city,SCNRenderer *r,NSURL *dir,CGSize size) {
    simd_float3 eye=r.pointOfView.presentationNode.simdWorldPosition;
    NSArray *bays=LCArchitectureCatalog()[@"bays"];
    NSMutableArray *rows=[NSMutableArray array];
    simd_int2 center=[city cell:eye.xz]; LCSurveyGrid g=city.grid;
    for(NSInteger x=MAX(0,center.x-3);x<MIN(g.columns,center.x+4);x++)for(NSInteger z=MAX(0,center.y-3);z<MIN(g.rows,center.y+4);z++) @autoreleasepool {
        NSInteger key=LCSurveyGridKey(g,x,z);NSError *err=nil;
        NSArray<LCRegionalBuilding *> *plans=[city.architecture plansForKey:key error:&err];HCheck(!err);
        for(NSUInteger k=0;k<plans.count;k++) {
            LCRegionalBuilding *p=plans[k];float distance=simd_distance(eye,simd_clamp(eye,p.low,p.high));
            if(distance>170)continue;
            for(NSUInteger j=0;j<p.walls.count;j++){
                LCBuildingWall *w=p.walls[j];
                if(w.width<.01f)continue;
                NSArray<LCBuildingShop *> *shops=w.mainFront?p.facade.shops:w.shops;
                void (^record)(LCFacadeRect,NSString *,NSString *,BOOL,float)=^(LCFacadeRect box,NSString *kind,NSString *name,BOOL corner,float projection){
                    simd_float2 mid=LCFacadeRectCenter(box),xz=w.start+mid.x*w.along+projection*LC2(w.along.y,-w.along.x);
                    simd_float2 pixel={-1,-1};
                    BOOL confirmed=Probe(r,eye,(simd_float3){xz.x,mid.y,xz.y},size,&pixel);
                    if(!confirmed && (pixel.x<0 || ![kind isEqual:@"sign"]))return;
                    // Projected-only candidates are labelled separately. Compare against
                    // the actual snapshot; a geometric projection is not a visibility test.
                    if(!confirmed)kind=@"projected-sign";
                    NSUInteger lease=0;
                    while(lease+1<shops.count && mid.x>w.width*shops[lease].end)lease++;
                    LCBuildingShop *s=shops.count?shops[lease]:nil;
                    NSString *trade=s.kind==LCBuildingShopHotel?@"lobby":s.name?:@"";
                    [rows addObject:@{@"cell":@(key),@"building":@(k),@"seed":@(p.seed),@"use":@(p.use),@"style":@(p.style),
                      @"floors":@(p.floors),@"wall":@(j),@"street":@(w.streetFront),@"leaseIndex":@(lease),@"trade":trade,@"tenantName":(s.name?:@""),
                      @"cornerMiter":@(corner),@"kind":kind,@"photo":name,@"x":@(xz.x),@"z":@(xz.y),@"px":@(pixel.x),@"py":@(pixel.y),
                      @"distance":@(distance),@"coldLOD":@(LCBuildingDetailLevel(LCBuildingDetailSkyline,distance))}];
                };
                if(w.streetFront) {
                    NSData *tiles=LCStreetTiles(p,w);const LCStreetTile *t=tiles.bytes;
                    for(NSUInteger i=0;i<tiles.length/sizeof(*t);i++){
                        NSInteger n=t[i].slot-LCMeshBayStart();
                        if(n<0||n>=(NSInteger)bays.count)continue;
                        NSString *name=bays[n][@"name"];
                        if([name hasPrefix:@"cc0-hotel-"])
                            record(t[i].area,@"hotel-entry",name,NO,LCStreetProjection(p,w));
                        if(t[i].marquee.depth<=0)continue;
                        record(t[i].marquee.rect,@"sign",bays[n][@"name"],simd_length_squared(t[i].marquee.miter)>.00001f,LCStreetProjection(p,w)+t[i].marquee.depth);
                    }
                }
                if(LCDetachedUse(p.use)||p.open)continue;
                for(LCBuildingRun *run in w.runs)for(NSInteger f=MAX(1,[w firstFloor:p]);run.count&&f<p.floors;){
                    NSRange fr=[w exposure:p floor:f]; if(fr.location==NSNotFound||!fr.length){f++;continue;}
                    for(LCPhotoTile *tile in LCPhotoElevationTiles(p,run,fr))record(tile.area,@"upper",LCPhotoSeries(tile.source.record.name),NO,0);
                    f=MAX(f+1,(NSInteger)NSMaxRange(fr));
                }
            }
        }
    }
    NSError *err=nil;NSData *json=[NSJSONSerialization dataWithJSONObject:rows options:0 error:&err];HCheck(json&&!err);
    HCheck([json writeToURL:[dir URLByAppendingPathComponent:[label stringByAppendingPathExtension:@"json"]] atomically:YES]);
    printf("ACTUAL settled %s: %lu ray-visible center samples (signs and photo upper tiles)\n",label.UTF8String,(unsigned long)rows.count);
}
