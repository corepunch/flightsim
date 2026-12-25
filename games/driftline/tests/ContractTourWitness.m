// Independent full stock career contract/customs/wreck routes, no pose or ledger
// overrides. Dedicated temporary save only. Actual DWorld + compiled IBSP.
#import "../cgame/Driftline.h"
#import "../cgame/DGate.h"
#import <Cocoa/Cocoa.h>
#define CHECK(e) do{if(!(e)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#e);exit(1);}}while(0)
static NSURL *saveURL;
@interface ContractTourWorld:DWorld @end
@implementation ContractTourWorld
- (NSURL *)saveURL{return saveURL;}
@end
#include "StationWalkWitness.h"
#include "ParkingTransitWitness.h"
// The witness chooses to pay an actual active inspection on destination
// approach. This is the ordinary confirm edge, one per visible prompt.
static BOOL payDestinationScan;
static int destinationFees,destinationScans;
static void Tick(DWorld *w,DInput i){
    BOOL pay=payDestinationScan&&w.activity==DFlying&&w.scanActive;
    int before=w.trade.ledger.credits,fee=pay?[w.trade scanBribe]:0;
    NSDictionary *corridor=pay?[w corridorHint]:nil;simd_float3 p=pay?[w craftNamed:w.trade.ledger.ship].position:0;
    if(pay)i.confirm=YES;
    [w step:1.f/60 input:i];
    if(pay){
        CHECK(!w.scanActive&&w.trade.ledger.credits==before-fee);
        destinationFees+=fee;destinationScans++;
        printf("PASS actual intentional destination bribe %d CR, count%d corridor%s player %.2f %.2f %.2f\n",fee,destinationScans,[corridor[@"station"] UTF8String],p.x,p.y,p.z);
    }
}
static void Confirm(DWorld *w){Tick(w,(DInput){.confirm=true});}
static float Speed(DCraft *c){return simd_length(c.move.velocity);}
#define WALK(w,...) do{const simd_float3 goals[]={__VA_ARGS__};Walk(w,goals,sizeof(goals)/sizeof(*goals));}while(0)
#include "FlightRouteWitness.h"
static DWorld *Fresh(void){
    if(saveURL)[NSFileManager.defaultManager removeItemAtURL:saveURL error:NULL];
    saveURL=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    DWorld *w=[[ContractTourWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];
    CHECK(w&&[w.interior isEqual:@"drift"]&&w.trade.ledger.credits==600&&w.hull==100);
    return w;
}
static DWorld *Reload(void){
    CHECK([NSFileManager.defaultManager fileExistsAtPath:saveURL.path]);
    return [[ContractTourWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];
}
static void Close(DWorld *w){Tick(w,(DInput){.back=true});CHECK(!w.marketOpen&&!w.contractsOpen&&!w.shipyardOpen);}
static void OpenBoard(DWorld *w){
    NSString *sid=w.interior;
    if([sid isEqual:@"drift"]){WALK(w,{0,0,45},{0,0,54},{0,0,61},{0,0,70},{9.5,0,72.4});}
    else {
        NSDictionary *m=FSJSON(FSURL(@"maps",sid,@"json"));simd_float3 terminal={0};BOOL found=NO;
        for(NSDictionary *t in m[@"terminals"])if([t[@"kind"]isEqual:@"contracts"]){terminal=JSONVec3(t,@"pos",0);found=YES;break;}
        CHECK(found);simd_float3 target=terminal-(simd_float3){1.8f,0,1.8f};
        if([sid isEqual:@"cinder"]){WALK(w,{0,0,7},{0,0,13},{2.52,0,16.08});}
        else {WALK(w,{0,0,7},{0,0,13},target);}
    }
    Tick(w,(DInput){.market=true});CHECK(w.contractsOpen&&!w.marketOpen&&!w.shipyardOpen);
}
static NSDictionary *Accept(DWorld *w,NSString *type){
    NSArray *jobs=w.contractBoard;CHECK(w.contractsOpen);
    for(NSUInteger i=0;i<jobs.count&&![jobs[w.contractIndex][@"type"]isEqual:type];i++){
        Tick(w,(DInput){.move={0,-1}});Tick(w,(DInput){0});
    }
    NSDictionary *job=jobs[w.contractIndex];CHECK([job[@"type"]isEqual:type]);Confirm(w);
    CHECK([w.trade.activeContract[@"id"]isEqual:job[@"id"]]);
    printf("ACTUAL JOB %s\n",job.description.UTF8String);
    Close(w);return job;
}
static void OpenMarket(DWorld *w){
    if([w.interior isEqual:@"drift"]){WALK(w,{0,0,70},{0,0,75.2});}
    else{
        NSDictionary *m=FSJSON(FSURL(@"maps",w.interior,@"json"));simd_float3 terminal={0};BOOL found=NO;
        for(NSDictionary *t in m[@"terminals"])if([t[@"kind"]isEqual:@"market"]){terminal=JSONVec3(t,@"pos",0);found=YES;break;}
        CHECK(found);simd_float3 goal=terminal-(simd_float3){0,0,2.7};WALK(w,{0,0,13},goal);
    }
    Tick(w,(DInput){.market=true});CHECK(w.marketOpen&&!w.contractsOpen&&!w.shipyardOpen);
}
static void Select(DWorld *w,NSString *good){
    for(NSUInteger i=0;i<w.trade.commodities.count&&![w.trade.commodities[w.marketIndex].identifier isEqual:good];i++){Tick(w,(DInput){.move={0,-1}});Tick(w,(DInput){0});}
    CHECK([w.trade.commodities[w.marketIndex].identifier isEqual:good]);
}
static void Launch(DWorld *w){
    NSString *sid=w.interior;CHECK(!w.aboard);
    if([sid isEqual:@"drift"]){
        simd_float3 p=[w boardingPointForCraft:[w craftNamed:w.trade.ledger.ship]];
        WALK(w,{0,0,61},{0,0,54},{0,0,45},{0,0,20},{0,0,p.z},p);
    }else{WALK(w,{0,0,0},{0,0,-5.7});}
    Confirm(w);CHECK(w.aboard);
    WALK(w,{0,.65,7},{0,.65,10},{0,.65,15},{0,.65,21},{0,.65,26.4});Confirm(w);
    CHECK(w.activity==DFlying&&w.parkingTransit);ParkingTransit(w);
    GateTravel(w,sid,NO,YES);
}
static void Arrive(DWorld *w,NSString *sid){
    Nav(w,sid);GateTravel(w,sid,YES,NO);
    if([sid isEqual:@"drift"]){
        CHECK(w.aboard);
        WALK(w,{0,.65,24},{0,.65,15},{0,.65,9},{0,0,1.3});Confirm(w);
        CHECK([w.interior isEqual:@"drift"]&&!w.aboard);
    }else CHECK([w.interior isEqual:sid]&&!w.aboard);
}
static void VerifyReload(DWorld *w){
    int credits=w.trade.ledger.credits,profit=w.trade.profit,done=w.trade.contractsDone,rank=w.trade.ratingPoints,heat=w.trade.heat;
    NSString *dock=w.lastDock;NSDictionary *job=w.trade.activeContract;
    NSDictionary *hold=[[w.trade.ledger holdForShip:w.trade.ledger.ship]copy];
    float hull=w.hull;int bounty=w.trade.bounty;BOOL ready=w.trade.contractReady;
    // Do not save manually here: real game interactions/landings must have
    // published the receipt already, including customs confiscation state.
    w=Reload();CHECK(w&&fabsf(w.hull-hull)<.01f&&w.trade.bounty==bounty&&w.trade.contractReady==ready&&[w.lastDock isEqual:dock]&&w.trade.ledger.credits==credits&&w.trade.profit==profit&&w.trade.contractsDone==done&&w.trade.ratingPoints==rank&&w.trade.heat==heat&&[[w.trade.ledger holdForShip:w.trade.ledger.ship]isEqual:hold]);
    CHECK((!job&&!w.trade.activeContract)||[w.trade.activeContract isEqual:job]);
}
static void Courier(void){
    DWorld *w=Fresh();OpenBoard(w);NSDictionary *job=Accept(w,@"courier");
    w=Reload();CHECK([w.trade.activeContract isEqual:job]&&!w.trade.contractReady);
    Launch(w);Arrive(w,job[@"to"]);CHECK(w.trade.activeContract&&w.trade.contractLeft>0);
    OpenBoard(w);CHECK(w.trade.contractReady);Confirm(w);
    int reward=[job[@"reward"]intValue];CHECK(!w.trade.activeContract&&w.trade.ledger.credits==600+reward&&w.trade.profit==reward&&w.trade.contractsDone==1&&w.trade.ratingPoints==12);Close(w);VerifyReload(w);
    printf("PASS COURIER actual %s recipient board +%d CR, stock pilot hull%.1f, exact save/reload\n",[job[@"to"]UTF8String],reward,w.hull);
}
static void Patrol(void){
    DWorld *w=Fresh();OpenBoard(w);NSDictionary *job=Accept(w,@"patrol");
    w=Reload();CHECK([w.trade.activeContract isEqual:job]&&!w.trade.contractReady);
    Launch(w);DBody *mark=[w bodyNamed:job[@"waypoint"]];CHECK(mark);
    simd_float3 toShip=simd_normalize(([w craftNamed:w.trade.ledger.ship]).position-mark.position);
    float gap=fmaxf(mark.radius+7.f,70.f);CHECK(gap<89);
    FlyTo(w,mark.position+toShip*gap,180,.6);CHECK(w.trade.activeContract&&w.trade.contractReady);
    printf("ACTUAL PATROL landmark %s radius %.1f reached gap %.2f left %.1fs\n",mark.identifier.UTF8String,mark.radius,simd_distance(([w craftNamed:w.trade.ledger.ship]).position,mark.position),w.trade.contractLeft);
    Arrive(w,@"drift");CHECK(w.trade.activeContract&&w.trade.contractReady&&w.trade.contractLeft>0);
    OpenBoard(w);Confirm(w);int reward=[job[@"reward"]intValue];
    CHECK(!w.trade.activeContract&&w.trade.ledger.credits==600+reward&&w.trade.profit==reward&&w.trade.contractsDone==1&&w.trade.ratingPoints==12);Close(w);VerifyReload(w);
    printf("PASS PATROL actual landmark %s, return to origin, +%d CR, stock pilot hull%.1f, exact save/reload\n",mark.identifier.UTF8String,reward,w.hull);
}
static void Customs(BOOL bribe){
    DWorld *w=Fresh();OpenBoard(w);NSDictionary *job=Accept(w,@"smuggle");
    NSString *good=job[@"commodity"];int n=[job[@"tonnes"]intValue],paid=0;
    OpenMarket(w);Select(w,good);
    for(int i=0;i<n;i++){DQuote *q=[[w.trade marketAt:@"drift"] quoteFor:good];CHECK(q&&q.stock>0&&w.trade.ledger.credits>=q.price);paid+=q.price;Confirm(w);}
    CHECK(w.trade.ledger.credits==600-paid&&w.trade.contrabandTonnes==n);Close(w);
    w=Reload();CHECK(w.trade.contrabandTonnes==n&&[w.trade.activeContract isEqual:job]);
    Launch(w);
    printf("CUSTOMS ACTUAL after launch: scan%d progress%.2f heat%d bounty%d cargo%d credits%d paid%d pos %.1f %.1f %.1f\n",w.scanActive,w.scanProgress,w.trade.heat,w.trade.bounty,w.trade.contrabandTonnes,w.trade.ledger.credits,paid,([w craftNamed:w.trade.ledger.ship]).position.x,([w craftNamed:w.trade.ledger.ship]).position.y,([w craftNamed:w.trade.ledger.ship]).position.z);

    if(!bribe){
        CHECK(w.scanActive&&w.trade.contrabandTonnes==n&&w.trade.heat==0);
        int fine=[w.trade scanFine],before=w.trade.ledger.credits;CHECK(fine==90);
        for(int k=0;k<300&&w.trade.contrabandTonnes>0;k++){
            Tick(w,(DInput){.throttle=.07f});
            CHECK(w.activity==DFlying);
        }
        printf("ACTUAL confiscation cargo%d heat%d bounty%d fee%d expected fee%d scan%d hull%.1f\n",w.trade.contrabandTonnes,w.trade.heat,w.trade.bounty,before-w.trade.ledger.credits,fine,w.scanActive,w.hull);
        CHECK(!w.trade.contrabandTonnes&&w.trade.heat==2&&w.trade.bounty==120&&w.trade.ledger.credits==before-fine);
        Tick(w,(DInput){0});CHECK(!w.scanActive);
        VerifyReload(w);return;
    }
    CHECK(w.scanActive&&w.trade.contrabandTonnes==n&&w.trade.heat==0);
    int cost=[w.trade scanBribe],before=w.trade.ledger.credits;CHECK(cost==130);
    Confirm(w);CHECK(!w.scanActive&&w.trade.ledger.credits==before-cost&&w.trade.contrabandTonnes==n);
    // One ordinary confirm edge, then release; the pilot has not left the
    // same physical corridor. A paid clearance must not demand another payment.
    Tick(w,(DInput){0});
    printf("ACTUAL after paid clearance: scan%d progress%.2f heat%d bounty%d cargo%d credits%d expected one fee%d corridor%s\n",w.scanActive,w.scanProgress,w.trade.heat,w.trade.bounty,w.trade.contrabandTonnes,w.trade.ledger.credits,cost,[w corridorHint].description.UTF8String);
    CHECK(!w.scanActive&&w.trade.ledger.credits==before-cost);
    for(int tick=0;tick<20;tick++){
        Tick(w,(DInput){.throttle=.18f});
        CHECK([w corridorHint]&&!w.scanActive&&w.trade.ledger.credits==before-cost);
    }
    // Continue ordinary departure; the next distinct lawful arrival must
    // initiate its own real inspection and payment, not a global immunity.
    payDestinationScan=YES;destinationFees=destinationScans=0;
    Arrive(w,job[@"to"]);
    payDestinationScan=NO;
    printf("ACTUAL after smuggle arrival %s paid%d scans%d credit%d hull%.1f cargo%d heat%d\n",[job[@"to"]UTF8String],destinationFees,destinationScans,w.trade.ledger.credits,w.hull,w.trade.contrabandTonnes,w.trade.heat);
    CHECK(destinationScans==1&&destinationFees==cost&&w.trade.contrabandTonnes==n&&w.trade.heat==0&&w.trade.activeContract);
    OpenBoard(w);Confirm(w);int reward=[job[@"reward"]intValue];
    CHECK(!w.trade.activeContract&&w.trade.ledger.credits==600-paid+reward-cost-destinationFees&&w.trade.profit==reward-paid&&w.trade.contractsDone==1&&w.trade.ratingPoints==12&&!w.trade.contrabandTonnes);
    Close(w);VerifyReload(w);
    printf("PASS SMUGGLE actual two paid inspections (%d+%d), cargo %d %s, reward%d, trade margin%d, actual cash net %+d, hull%.1f, exact reload\n",cost,destinationFees,n,good.UTF8String,reward,reward-paid,w.trade.ledger.credits-600,w.hull);


}
static void Salvage(void){
    DWorld *w=Fresh();Launch(w);
    DCraft *ship=[w craftNamed:w.trade.ledger.ship];DBody *wreck=[w bodyNamed:@"wreck"],*can=[w bodyNamed:@"salvage0"];
    CHECK(wreck&&can&&can.canister);
    // Certify each actual source canister's whole scoop envelope is outside
    // every original static collision sphere, including generated rocks.
    for(DBody *item in w.bodies)if(item.canister&&[item.identifier hasPrefix:@"salvage"]){
        float clearance=INFINITY;for(DBody *solid in w.bodies)if(!solid.canister&&!solid.traffic&&!solid.pirate&&solid.radius>0)
            clearance=fminf(clearance,simd_distance(item.position,solid.position)-solid.radius-6.f);
        printf("PASS authored %s actual scoop envelope clearance %.2fm, scoop22m\n",item.commodity.UTF8String,clearance);
        CHECK(clearance>22.f);
    }
    NSString *good=can.commodity;int tonnes=can.tonnes;
    simd_float3 target=can.position,stage=wreck.position+(simd_float3){300,700,600};
    FlyTo(w,stage,185,2.f);CHECK(w.hull>0);
    simd_float3 heading=simd_normalize(target-stage),exitPoint=target+heading*400;
    float max=[w.trade maxSpeedForShip:ship.identifier],minGap=INFINITY;int k=0;
    for(;k<60*20&&w.activity==DFlying&&can.canister;k++){
        simd_float3 d=target-ship.position;float rem=simd_length(d),g=simd_distance(ship.position,target);
        if(Speed(ship)<=42)minGap=fminf(minGap,g);
        if(rem<.5f&&Speed(ship)<42)break;
        DInput i=Steer(ship,d,fminf(180,fmaxf(28,rem*.55f+18))/max);
        i.boost=rem>500&&simd_dot(simd_normalize(d),QuatForward(ship.orientation))>.98f;
        Tick(w,i);
        if(Speed(ship)<=42)minGap=fminf(minGap,simd_distance(ship.position,target));
        if(k%60==0)printf("actual wreck approach tick%d rem%.1f gap%.1f speed%.1f hull%.1f\n",k,rem,g,Speed(ship),w.hull);
    }
    printf("ACTUAL stock approach min at scoop speed%.2f speed%.2f hull%.1f can%d cargo%d\n",minGap,Speed(ship),w.hull,can.canister,[w.trade.ledger quantityOf:good onShip:ship.identifier]);
    CHECK(w.activity==DFlying&&!can.canister&&[w.trade.ledger quantityOf:good onShip:ship.identifier]==tonnes&&w.trade.ledger.credits==600);
    NSArray *costs=[w.trade cargoAcquisitionCosts:good onShip:ship.identifier];CHECK(costs.count==tonnes);
    for(NSNumber *cost in costs)CHECK([cost isEqual:@0]);
    // Stay on the same clear flight line, accelerate past the floating
    // wreck, then climb out of the belt before changing course home.
    for(int tick=0;tick<600&&simd_dot(ship.position-target,heading)<380;tick++){
        DInput i=Steer(ship,exitPoint-ship.position,1);i.boost=simd_dot(simd_normalize(exitPoint-ship.position),QuatForward(ship.orientation))>.98f;
        float old=w.hull;Tick(w,i);
        if(tick%20==0||w.hull<old){float near=INFINITY;NSString*name=nil;for(DBody*b in w.bodies)if(!b.canister&&b.radius>0){float gap=simd_distance(b.position,ship.position)-b.radius-6;if(gap<near){near=gap;name=b.identifier;}}
            printf("exit tick%d position %.1f %.1f %.1f headingGap%.1f speed%.1f hull%.1f nearest%s %.1f toast%s\n",tick,ship.position.x,ship.position.y,ship.position.z,simd_dot(ship.position-target,heading),Speed(ship),w.hull,name.UTF8String,near,w.toast.UTF8String);}
        CHECK(w.activity==DFlying);
    }
    CHECK(simd_dot(ship.position-target,heading)>380);
    FlyTo(w,wreck.position+(simd_float3){-350,580,-450},180,3);
    Arrive(w,@"drift");
    OpenMarket(w);Select(w,good);int revenue=0;
    for(int n=0;n<tonnes;n++){
        DQuote *q=[[w.trade marketAt:@"drift"]quoteFor:good];int price=q.price;revenue+=price;
        Tick(w,(DInput){.sell=true});
    }
    CHECK(w.trade.ledger.credits==600+revenue&&w.trade.profit==revenue&&[[w.trade cargoAcquisitionCosts:good onShip:ship.identifier]count]==0);
    // The existing authored replenishment occurs only on a real station
    // landing/next safe checkpoint, not immediately on the same excursion.
    CHECK(can.canister);
    Close(w);VerifyReload(w);
    printf("PASS SALVAGE actual legal %d %s recovered at stock speed, fled live wreck threats, sold +%d CR, exact reload hull%.1f\n",tonnes,good.UTF8String,revenue,w.hull);

}
int main(int argc,char **argv){@autoreleasepool{
    setvbuf(stdout,NULL,_IONBF,0);[NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    NSString *only=argc>1?@(argv[1]):@"all";
    if([only isEqual:@"list"]){DWorld *w=Fresh();for(NSDictionary *row in [w.trade boardAt:@"drift"])printf("%s\n",row.description.UTF8String);}
    else if([only isEqual:@"courier"])Courier();
    else if([only isEqual:@"patrol"])Patrol();
    else if([only isEqual:@"customs"])Customs(YES);
    else if([only isEqual:@"caught"])Customs(NO);
    else if([only isEqual:@"salvage"])Salvage();
    else if([only isEqual:@"all"]){@autoreleasepool{Courier();}@autoreleasepool{Patrol();}@autoreleasepool{Customs(NO);}@autoreleasepool{Customs(YES);}@autoreleasepool{Salvage();}}
    else CHECK(NO);
    if(saveURL)[NSFileManager.defaultManager removeItemAtURL:saveURL error:NULL];return 0;
}}
