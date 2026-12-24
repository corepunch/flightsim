#import "Checks.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>

// Genuine live industrial work-arrival study. The QA observer is across
// the carriageway, never inside the worker/freight route. No residents,
// routes, destinations or activation budgets are fabricated.
@interface HWalkAgenda (IndustrialWorkReview)
@property(nonatomic,readonly) NSInteger goal;
@property(nonatomic,readonly) BOOL visiting;
@end

static void Save(SCNRenderer *renderer,NSURL *file,float time,CGSize size) {
    [SCNTransaction flush];
    NSImage *image=[renderer snapshotAtTime:time withSize:size antialiasingMode:SCNAntialiasingModeMultisampling2X];
    NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithData:image.TIFFRepresentation];
    NSData *png=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    HCheck(png.length&&[png writeToURL:file atomically:YES]);
}

static void Observe(NSString *key,NSDictionary *visit,simd_float2 stance,simd_float2 fallback,NSURL *output) {
    HWorld *world=HTestWorld();world.checkpointingEnabled=NO;
    LCCityMap *city=(LCCityMap *)world.city;
    NSArray *xy=visit[@"point"];NSInteger goal=[visit[@"node"] integerValue];
    HCheck(xy.count==2&&goal>=0);
    simd_float2 target={[xy[0] floatValue],[xy[1] floatValue]};
    if([city blocks:stance radius:.38f altitude:[city surface:stance from:nil] travelHeight:nil])stance=fallback;
    HCheck(world.ambientPopulationEnabled&&simd_distance(stance,target)>12&&
           ![city blocks:stance radius:.38f altitude:[city surface:stance from:nil] travelHeight:nil]);
    [world.player enter:HActivityOnFoot vehicle:nil at:stance];world.cameraYaw=HBearing(target-stance);
    HRenderer *view=HTestRenderer(world);
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();HCheck(view&&device);
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];
    renderer.scene=view.scene;renderer.pointOfView=view.camera;renderer.playing=YES;
    CGSize size=CGSizeMake(1280,720);
    NSURL *file=[output URLByAppendingPathComponent:[key stringByAppendingPathExtension:@"png"]];
    NSMutableSet<NSString *> *targeters=[NSMutableSet set],*arrivals=[NSMutableSet set],*visitors=[NSMutableSet set];
    NSUInteger peakTargeting=0,peakNearby=0,neighborhoodSum=0,samples=0;
    float firstArrival=-1,firstTarget=-1,bestNear=INFINITY,captureTime=0;
    NSInteger capturedArrival=-1,capturedHeading=-1,capturedNearby=-1;
    int lastView=0;
    const int frames=180*60;
    for(int i=1;i<=frames;i++) @autoreleasepool {
        [world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
        NSUInteger heading=0,nearby=0,arrived=0;
        float nearest=INFINITY;
        // A zero-dwell visit exists for only one simulation step; inspect
        // every tick, not once per rendered snapshot.
        for(HPerson *person in world.npcs) {
            if(person.activity!=HActivityOnFoot)continue;
            if(simd_distance(person.position,target)<60)nearby++;
            HWalkAgenda *agenda=person.agenda;
            if(!agenda||agenda.destination!=HWalkWork||agenda.goal!=goal)continue;
            heading++;nearest=fminf(nearest,simd_distance(person.position,target));
            [targeters addObject:person.identifier];if(firstTarget<0)firstTarget=world.elapsed;
            // A genuine logical resident at the actual goal with a newly
            // completed route. Authored zero dwell means we must never
            // mistake a through walker or a prolonged nearby idle for work.
            if(!agenda.visiting||!agenda.completedTrips||simd_distance(person.position,target)>.05f||
               agenda.dwellUntil>world.elapsed+.05f)continue;
            arrived++;[visitors addObject:person.identifier];
            [arrivals addObject:[NSString stringWithFormat:@"%@/%lu",person.identifier,(unsigned long)agenda.completedTrips]];
            if(firstArrival<0)firstArrival=world.elapsed;
        }
        peakTargeting=MAX(peakTargeting,heading);peakNearby=MAX(peakNearby,nearby);
        if(i%30==0){samples++;neighborhoodSum+=nearby;}
        // Capture the first genuine arrival if one occurs. Otherwise retain
        // a real approaching resident or the strongest visible ordinary
        // street moment, including an honest zero-arrival result.
        BOOL candidate=(arrived>0&&capturedArrival<1) ||
            (i>=1200&&capturedArrival<1&&heading>0&&nearest+2<bestNear) ||
            (i>=1200&&capturedArrival<1&&capturedHeading<=0&&heading==0&&(capturedNearby<0||(NSInteger)nearby>=capturedNearby+4));
        if(i%30==0||candidate) {
            [view updateWorld:world dt:(i-lastView)/60.f viewport:size];
            lastView=i;
        }
        if(candidate) {
            Save(renderer,file,world.elapsed,size);captureTime=world.elapsed;capturedArrival=(NSInteger)arrived;
            capturedHeading=(NSInteger)heading;capturedNearby=(NSInteger)nearby;bestNear=nearest;
        }
    }
    HCheck(samples&&capturedArrival>=0);
    printf("Natural industrial %s: %lu distinct work targeters, %lu actual zero-dwell arrivals by %lu residents, peak simultaneous targeting %lu, nearby60 mean %.1f peak %lu, first target %.1fs, first arrival %.1fs, native capture %.1fs (arrival %ld, heading %ld, near %ld).\n",
           key.UTF8String,(unsigned long)targeters.count,(unsigned long)arrivals.count,(unsigned long)visitors.count,
           (unsigned long)peakTargeting,(double)neighborhoodSum/samples,(unsigned long)peakNearby,firstTarget,firstArrival,captureTime,
           (long)capturedArrival,(long)capturedHeading,(long)capturedNearby);
    fflush(stdout);
}

int main(int argc,const char *argv[]) {@autoreleasepool {
    // Optional candidate layout lets the same observations be made on an
    // old cooked graph. Goal IDs are unchanged by this annotation pass.
    HCheck(argc==2||argc==3);
    NSURL *map=HTestCity().directory;
    NSURL *layoutFile=argc==3?[NSURL fileURLWithPath:@(argv[2])]:[map URLByAppendingPathComponent:@"layout.json"];
    NSData *raw=[NSData dataWithContentsOfURL:layoutFile];HCheck(raw);
    NSDictionary *layout=[NSJSONSerialization JSONObjectWithData:raw options:0 error:NULL];
    NSDictionary *yards=layout[@"industrialYards"];HCheck(yards);
    NSURL *output=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    // Existing ordinary PWN footway nodes on the opposite sidewalk;
    // prefer the outer shoulder where it fits, and retain the actual node as
    // collision-checked fallback. No observer stands at a work goal.
    NSArray *keys=@[@"yard-01",@"yard-05",@"plant-01"];
    simd_float2 stances[]={LC2(-778.35f,660.513f),LC2(-42.701f,916.5f),LC2(-470.126f,631.65f)};
    simd_float2 fallback[]={LC2(-779,660.513f),LC2(-42.701f,916.5f),LC2(-470.126f,631)};
    for(NSUInteger i=0;i<keys.count;++i) @autoreleasepool {
        NSDictionary *visit=yards[keys[i]][@"workVisit"];HCheck(visit);
        Observe(keys[i],visit,stances[i],fallback[i],output);
    }
    return 0;
}}
