// Source-only native actual DWorld roster/duty geometry verification. Private
// character art is deliberately not loaded or claimed by this hosted test.
#import "../cgame/Driftline.h"
#import "World.h"
#import "../cgame/DGate.h"
#import <Cocoa/Cocoa.h>
#define CHECK(e) do{if(!(e)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#e);exit(1);}}while(0)
@interface DWorld (CrewPopulationFixture)
- (void)enterInterior:(NSString *)name spawn:(NSString *)spawn;
@end
@interface PopulationWorld:DWorld @end
@implementation PopulationWorld
- (NSURL *)saveURL {static NSURL *u;static dispatch_once_t once;dispatch_once(&once,^{u=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];});return u;}
@end
static float Hdist(simd_float3 a,simd_float3 b){return hypotf(a.x-b.x,a.z-b.z);}
int main(void){@autoreleasepool {
    setvbuf(stdout,NULL,_IONBF,0);[NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    DWorld *w=[[PopulationWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];CHECK(w);
    NSDictionary *all=FSJSON(FSURL(@"maps",@"crew-shifts",@"json"))[@"interiors"];CHECK(all.count==6);
    id<WorldLoaderV1> loader=[EngineRegistry.shared providerWithIdentifier:FSGameProviderIdentifier(@"world") interface:@protocol(WorldLoaderV1) version:1 error:NULL];CHECK(loader);
    NSUInteger total=0,moving=0;float globalGap=INFINITY;
    for(NSString *sid in @[@"drift",@"sluice",@"cinder",@"helix",@"freeport",@"ship"]){@autoreleasepool{
        [w enterInterior:sid spawn:@"start"];w.activity=DOnFoot;
        NSArray<DPerson *> *cast=w.crew;NSDictionary *roster=all[sid];NSArray *rows=roster[@"crew"];NSDictionary *posts=roster[@"posts"];
        CHECK(cast.count==rows.count&&cast.count<32);
        id<WorldCollisionV1> collision=[loader loadWorldAtURL:FSURL(@"maps",sid,@"bsp") unitsPerMeter:32 error:NULL].collision;CHECK(collision);
        // Actual current station-local, rendered-orientation parked hulls.
        // Static source oracle also covers every permissible alternate slot.
        NSArray<DCraft *> *ships=[w parkedCraftAt:sid];simd_float3 hullLo[32],hullHi[32];CHECK(ships.count<32);
        for(NSUInteger i=0;i<ships.count;i++){
            DCraft *ship=ships[i];DShipFit *fit=[w.trade fitNamed:ship.identifier];CHECK(fit);
            DRotatedHull(fit.hullMin,fit.hullMax,[w localOrientationForCraft:ship],&hullLo[i],&hullHi[i]);
            simd_float3 p=[w localPositionForCraft:ship];hullLo[i]+=p;hullHi[i]+=p;
        }
        float travelled[32]={0},peak[32]={0},worstStep[32]={0},gap=INFINITY;simd_float3 prev[32];
        NSMutableArray<NSMutableSet *> *arrivals=[NSMutableArray array];
        for(NSUInteger i=0;i<cast.count;i++){
            DPerson *p=cast[i];NSDictionary *row=rows[i];CHECK([p.role isEqual:row[@"role"]]&&row[@"task"]&&row[@"uniform"]);
            CHECK([p.identifier hasSuffix:row[@"id"]]);prev[i]=p.position;
            NSMutableSet *goals=[NSMutableSet setWithObject:p.dutyDestination];[arrivals addObject:goals];
        }
        for(int tick=0;tick<3600;tick++){
            [w step:1.f/30 input:(DInput){0}];CHECK([w.interior isEqual:sid]&&w.activity==DOnFoot);
            for(NSUInteger i=0;i<cast.count;i++){
                DPerson *p=cast[i];float h=Hdist(p.position,prev[i]);CHECK(isfinite(h)&&h<.151f);
                travelled[i]+=h;worstStep[i]=fmaxf(worstStep[i],h);peak[i]=fmaxf(peak[i],p.speed);
                // Actual movement volume never intersects the compiled map.
                WorldTrace pose=[collision traceFrom:p.position to:p.position mins:(simd_float3){-.32,.06,-.32} maxs:(simd_float3){.32,1.65,.32} purpose:WorldTraceMovement];
                CHECK(!pose.hit&&!pose.startSolid);
                simd_float3 low=p.position+(simd_float3){-.32,.06,-.32},high=p.position+(simd_float3){.32,1.65,.32};
                for(NSUInteger j=0;j<ships.count;j++){
                    BOOL overlap=low.x<hullHi[j].x&&high.x>hullLo[j].x&&low.y<hullHi[j].y&&high.y>hullLo[j].y&&low.z<hullHi[j].z&&high.z>hullLo[j].z;
                    CHECK(!overlap);
                }
                prev[i]=p.position;
                if([p.dutyState isEqual:@"working"]){
                    NSDictionary *goal=posts[p.dutyDestination];CHECK(goal);
                    simd_float3 wanted=JSONVec3(goal,@"pos",0);CHECK(Hdist(wanted,p.position)<.06&&fabsf(wanted.y-p.position.y)<.22);
                    [arrivals[i] addObject:p.dutyDestination];
                }
                for(NSUInteger j=i+1;j<cast.count;j++)if(fabsf(p.position.y-cast[j].position.y)<1.3f){
                    float separation=Hdist(p.position,cast[j].position);
                    if(separation<.66f){
                        fprintf(stderr,"OVERLAP %s %s vs %s tick%d gap%.4f\n",sid.UTF8String,p.identifier.UTF8String,cast[j].identifier.UTF8String,tick,separation);exit(1);
                    }
                    gap=fminf(gap,separation);
                }
            }
        }
        for(NSUInteger i=0;i<cast.count;i++){
            DPerson *p=cast[i];NSDictionary *row=rows[i];NSArray *goals=row[@"goals"];
            if(goals.count>1){
                if(!(p.dutyVisits>=2&&travelled[i]>2&&peak[i]>.7&&arrivals[i].count>=goals.count)){
                    fprintf(stderr,"INCOMPLETE %s %s visits%lu of%lu travel%.2f peak%.2f goal%s at %.2f %.2f %.2f state%s\n",sid.UTF8String,p.identifier.UTF8String,(unsigned long)p.dutyVisits,(unsigned long)arrivals[i].count,travelled[i],peak[i],p.dutyDestination.UTF8String,p.position.x,p.position.y,p.position.z,p.dutyState.UTF8String);exit(1);
                }
                moving++;
            }else CHECK(p.dutyVisits==1&&travelled[i]<.01f);
            if(row[@"hurryGoal"])CHECK(peak[i]>3.f);
            printf("ACTUAL %s %s task=%s visits=%lu goals=%lu travel=%.2fm peak=%.2f step=%.3f\n",sid.UTF8String,p.identifier.UTF8String,[row[@"task"] UTF8String],(unsigned long)p.dutyVisits,(unsigned long)arrivals[i].count,travelled[i],peak[i],worstStep[i]);
        }
        total+=cast.count;globalGap=fminf(globalGap,gap);
        printf("PASS %s actual %zu locally authored workers/visitors, all real destinations, 120s native, gaps >= %.3fm, no runtime parked hull overlap\n",sid.UTF8String,cast.count,gap);
    }}
    CHECK(total==67&&moving>=15);printf("PASS actual all six production DWorld rosters: %zu residents, %zu moving duty schedules, min %.3fm; no private visual asset claims\n",total,moving,globalGap);return 0;
}}
