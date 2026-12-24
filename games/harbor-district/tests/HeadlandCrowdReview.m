#import "Checks.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>

// A real gameplay crowd study at the actual cooked promenade goals. Only
// the player is relocated for this QA camera; no resident, agenda, trip,
// activation budget, dwell or time of day is invented or overridden here.
static uint32_t Read32(const uint8_t **p) {
    uint32_t v;memcpy(&v,*p,4);*p+=4;return CFSwapInt32LittleToHost(v);
}
@interface HWalkAgenda (HeadlandReview)
@property(nonatomic,readonly) NSInteger goal;
@end

static NSDictionary<NSNumber *,NSValue *> *WaitPoints(LCCityMap *city,NSDictionary *site) {
    NSDictionary *packed=city.pedestrianNetwork;
    NSData *encoded=[[NSData alloc] initWithBase64EncodedString:packed[@"packed"] options:0];
    NSData *raw=[encoded decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil];
    HCheck(raw.length>=16&&!memcmp(raw.bytes,"PWN1",4));
    const uint8_t *read=(const uint8_t *)raw.bytes+4;
    uint32_t n=Read32(&read),e=Read32(&read),p=Read32(&read);
    HCheck(raw.length==16+8*(NSUInteger)n+13*(NSUInteger)e+5*(NSUInteger)p);
    const uint8_t *coordinates=read;
    NSMutableSet<NSString *> *focuses=[NSMutableSet set];
    NSMutableArray *foci=[NSMutableArray arrayWithArray:site[@"shadeSeats"]?:@[]];
    for(NSDictionary *facility in site[@"facilities"]) if([@[@"parkPergola",@"picnicTable",@"beachShower",@"beachChanging"] containsObject:facility[@"kind"]])
        [foci addObject:facility[@"point"]];
    for(NSArray *focus in foci)[focuses addObject:[NSString stringWithFormat:@"%.3f/%.3f",[focus[0] floatValue],[focus[1] floatValue]]];
    NSMutableDictionary *goals=[NSMutableDictionary dictionary];
    for(NSArray *row in packed[@"dwell"][@"anchors"]) {
        if([row[1] integerValue]!=HWalkPark || ![focuses containsObject:[NSString stringWithFormat:@"%.3f/%.3f",[row[2] floatValue],[row[3] floatValue]]])continue;
        NSUInteger i=[row[0] unsignedIntegerValue];HCheck(i<n);
        const uint8_t *s=coordinates+8*i;
        simd_float2 point;
        for(int axis=0;axis<2;++axis){uint32_t bits=Read32(&s);float value;memcpy(&value,&bits,4);point[axis]=value;}
        goals[@(i)]=HBox(point);
    }
    HCheck(goals.count>=2);
    return goals.copy;
}

static void Save(SCNRenderer *renderer,NSURL *file,float time,CGSize size) {
    [SCNTransaction flush];
    NSImage *image=[renderer snapshotAtTime:time withSize:size antialiasingMode:SCNAntialiasingModeMultisampling2X];
    NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithData:image.TIFFRepresentation];
    NSData *png=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    HCheck(png.length&&[png writeToURL:file atomically:YES]);
}

static void Observe(NSDictionary *site,NSURL *output,BOOL square,BOOL baseline) {
    BOOL north=[site[@"name"] isEqual:@"North Headland"];
    // These are actual outer promenade shoulders, clear of the new waiting
    // leaves and the through centreline. The player watches the actual site
    // while all residents keep their ordinary world schedules and routes.
    simd_float2 stance=north?LC2(878,-208.1f):LC2(880,98.9f);
    simd_float2 target=north?LC2(906,-193):LC2(905,112);
    if(square){stance=LC2(-464.25f,71.5f);target=LC2(-467.f,56.f);}
    HWorld *world=HTestWorld();world.checkpointingEnabled=NO;
    LCCityMap *city=(LCCityMap *)world.city;NSDictionary *goals=baseline?@{}:WaitPoints(city,site);
    if(square){
        simd_int2 ij=[city cell:target];NSInteger key=LCSurveyGridKey(city.grid,ij.x,ij.y);
        NSUInteger counts[2]={0};
        // detail:YES means the separate road sign/stamp overlay. Count the
        // main tile mesh and the overlay rather than mislabeling the latter.
        for(int detail=0;detail<=1;detail++){
            NSError *error=nil;LCMesh *tile=[city terrainMesh:key detail:detail error:&error];
            HCheck(tile&&!error);
            for(LCMeshGroup *group in tile.groups){HCheck(group.indices.length%12==0);counts[detail]+=group.indices.length/12;}
        }
        printf("Square tile %d,%d native ground %lu and road-detail %lu triangles.\n",ij.x,ij.y,(unsigned long)counts[0],(unsigned long)counts[1]);
        for(NSDictionary *room in site[@"rooms"]){
            NSArray *entry=room[@"entry"],*goal=room[@"goal"];
            simd_float2 a=LC2([entry[0] floatValue],[entry[1] floatValue]),b=LC2([goal[0] floatValue],[goal[1] floatValue]);
            for(int j=0;j<=32;j++){
                simd_float2 p=a+(b-a)*((float)j/32);float y=[city surface:p from:nil];
                HCheck(isfinite(y)&&![city blocks:p radius:.38f altitude:y travelHeight:nil]);
            }
            for(NSArray *point in room[@"sites"]){
                simd_float2 p=LC2([point[0] floatValue],[point[1] floatValue]);BOOL found=NO;
                for(LCFixture *q in city.fixtures)if(q.kind==LCFixtureDecoration&&simd_distance(q.position.xz,p)<.01f){
                    HCheck(fabsf(q.position.y-[city surface:p from:nil])<.025f);found=YES;break;
                }HCheck(found);
            }
        }
    }
    // If a real pole occupies the outer shoulder, use the corresponding
    // original cooked through-node (not a waiting leaf or sand location).
    if(!square && [city blocks:stance radius:.38f altitude:[city surface:stance from:nil] travelHeight:nil])
        stance=north?LC2(878,-207):LC2(880,100);
    HCheck(world.ambientPopulationEnabled&&![city blocks:stance radius:.38f altitude:[city surface:stance from:nil] travelHeight:nil]);
    [world.player enter:HActivityOnFoot vehicle:nil at:stance];world.cameraYaw=HBearing(target-stance);
    HRenderer *view=HTestRenderer(world);
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();HCheck(view&&device);
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];
    renderer.scene=view.scene;renderer.pointOfView=view.camera;renderer.playing=YES;
    CGSize size=CGSizeMake(1280,720);
    NSURL *file=[output URLByAppendingPathComponent:square?@"square-visit.png":(north?@"north-headland.png":@"south-headland.png")];
    NSMutableSet<NSString *> *arrivals=[NSMutableSet set],*visitors=[NSMutableSet set],*everTargeting=[NSMutableSet set];
    NSUInteger peakDwell=0,peakTargeting=0,peakNearby=0,samples=0,neighborhoodSum=0;
    NSInteger captureDwell=-1,captureTargeting=-1,captureNear=-1;
    float firstArrival=-1,captureTime=0;
    const int frames=(baseline?30:(square?300:180))*60;
    for(int i=1;i<=frames;i++) @autoreleasepool {
        [world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
        // Presentation updates are genuine elapsed frame time, but the
        // study need not render every one of its 10800 simulation ticks.
        if(i%30)continue;
        [view updateWorld:world dt:.5f viewport:size];
        if(square && i==1800)Save(renderer,[output URLByAppendingPathComponent:@"square-play.png"],world.elapsed,size);
        NSUInteger dwell=0,heading=0,nearby=0;
        for(HPerson *person in world.npcs) {
            if(person.activity!=HActivityOnFoot)continue;
            if(simd_distance(person.position,world.player.position)<60)nearby++;
            HWalkAgenda *agenda=person.agenda;
            if(!agenda || agenda.destination!=HWalkPark)continue;
            NSValue *goal=goals[@(agenda.goal)];if(!goal)continue;
            heading++;[everTargeting addObject:person.identifier];
            // Arrival is witnessed at an exact cooked leaf with positive
            // runtime dwell remaining and a stationary real resident.
            if(agenda.dwellUntil<=world.elapsed+.05f || person.speed>.05f || simd_distance(person.position,HVec(goal))>.35f)continue;
            dwell++;[visitors addObject:person.identifier];
            [arrivals addObject:[NSString stringWithFormat:@"%@/%lu",person.identifier,(unsigned long)agenda.completedTrips]];
            if(firstArrival<0)firstArrival=world.elapsed;
        }
        samples++;neighborhoodSum+=nearby;
        peakDwell=MAX(peakDwell,dwell);peakTargeting=MAX(peakTargeting,heading);peakNearby=MAX(peakNearby,nearby);
        // A genuine observed strongest moment, not a series of staged
        // actors. If no one visits, still save the empty real scene and
        // expose the zero in the logs so it can be diagnosed.
        if(!baseline && i>=1200 && ((NSInteger)dwell>captureDwell || ((NSInteger)dwell==captureDwell && (NSInteger)heading>captureTargeting) ||
            ((NSInteger)dwell==captureDwell && (NSInteger)heading==captureTargeting && (NSInteger)nearby>=captureNear+4))) {
            Save(renderer,file,world.elapsed,size);captureDwell=dwell;captureTargeting=heading;captureNear=nearby;captureTime=world.elapsed;
        }
    }
    HCheck(samples&&(baseline||captureDwell>=0));
    printf("Ambient %s: %lu real leaves, %lu distinct natural targeters, %lu actual visits by %lu residents, peak simultaneous dwell %lu, peak targeting %lu, nearby60 mean %.1f peak %lu, first arrival %.1fs, best native capture %.1fs (dwell %ld,targeting %ld,near %ld).\n",
           [site[@"name"] UTF8String],(unsigned long)goals.count,(unsigned long)everTargeting.count,(unsigned long)arrivals.count,(unsigned long)visitors.count,
           (unsigned long)peakDwell,(unsigned long)peakTargeting,(double)neighborhoodSum/samples,(unsigned long)peakNearby,firstArrival,captureTime,
           (long)captureDwell,(long)captureTargeting,(long)captureNear);
    fflush(stdout);
    if(square&&!baseline)HCheck(arrivals.count>0 && visitors.count>0);
}

int main(int argc,const char *argv[]) {@autoreleasepool {
    if(argc==3){
        NSString *mode=@(argv[1]);BOOL baseline=[mode isEqual:@"--square-before"];HCheck(baseline||[mode isEqual:@"--square-after"]);
        NSURL *dir=HTestMapDirectory();HCheck(dir);
        NSData *bytes=[NSData dataWithContentsOfURL:[dir URLByAppendingPathComponent:@"layout.json"]];HCheck(bytes);
        NSDictionary *layout=[NSJSONSerialization JSONObjectWithData:bytes options:0 error:NULL];
        NSArray *sites=layout[@"publicSquares"];
        HCheck(baseline?!sites:sites.count==1);NSArray *rooms=baseline?@[]:sites[0][@"rooms"];
        Observe(@{@"name":@"Old Town Fountain Gardens", @"rooms":rooms, @"shadeSeats":[rooms valueForKey:@"focus"]},
                [NSURL fileURLWithPath:@(argv[2]) isDirectory:YES],YES,baseline);return 0;
    }
    HCheck(argc==2);NSData *data=[NSData dataWithContentsOfFile:@"games/harbor-district/maps/Smena.json"];HCheck(data);
    NSDictionary *plan=[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    NSArray *sites=plan[@"waterfront"][@"headlandAmenities"];HCheck(sites.count==2);
    NSURL *output=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    for(NSDictionary *site in sites) @autoreleasepool {Observe(site,output,NO,NO);}
    return 0;
}}
