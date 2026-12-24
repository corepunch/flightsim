// Real stock-career round trips for each trading outpost: no pose or ledger
// overrides, test-specific ship stats, synthetic combat pause or invented prices.
#import "../cgame/Driftline.h"
#import "../cgame/DGate.h"
#import <Cocoa/Cocoa.h>
#define CHECK(e) do{if(!(e)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#e);exit(1);}}while(0)
static NSURL *saveURL;
@interface TourWorld:DWorld @end
@implementation TourWorld
- (NSURL *)saveURL{return saveURL;}
@end
#include "StationWalkWitness.h"
#include "ParkingTransitWitness.h"
static void Tick(DWorld *w,DInput i){[w step:1.f/60 input:i];}
static void Confirm(DWorld *w){Tick(w,(DInput){.confirm=true});}
static float Speed(DCraft *c){return simd_length(c.move.velocity);}
#define WALK(w,...) do{const simd_float3 goals[]={__VA_ARGS__};Walk(w,goals,sizeof(goals)/sizeof(*goals));}while(0)
#include "FlightRouteWitness.h"
static DQuote *Quote(DWorld *w,NSString *station,NSString *good){DQuote *q=[[w.trade marketAt:station] quoteFor:good];CHECK(q);return q;}
static void OpenMarket(DWorld *w){Tick(w,(DInput){.market=true});CHECK(w.marketOpen&&!w.shipyardOpen&&!w.contractsOpen);}
static void CloseMarket(DWorld *w){Tick(w,(DInput){.back=true});CHECK(!w.marketOpen&&!w.shipyardOpen&&!w.contractsOpen);}
static void Select(DWorld *w,NSString *good){
    for(NSUInteger i=0;i<w.trade.commodities.count&&![w.trade.commodities[w.marketIndex].identifier isEqual:good];i++){Tick(w,(DInput){.move={0,-1}});Tick(w,(DInput){0});}
    CHECK([w.trade.commodities[w.marketIndex].identifier isEqual:good]);
}
static NSString *BestLegal(DWorld *w,NSString *source,NSString *dest){
    NSString *best=nil;int margin=INT_MIN;
    for(DCommodity *c in w.trade.commodities){
        if(c.legality!=DLegal||[w.trade contraband:c.identifier at:source]||[w.trade contraband:c.identifier at:dest]||c.mass>[w.trade cargoCapacityForShip:w.trade.ledger.ship])continue;
        DQuote *a=Quote(w,source,c.identifier),*b=Quote(w,dest,c.identifier);
        if(a.stock>0&&a.price<=w.trade.ledger.credits&&b.price-a.price>margin){best=c.identifier;margin=b.price-a.price;}
    }
    CHECK(best.length);printf("Observed current legal quote %s to %s good %s spread %+d, not guaranteed final profit\n",source.UTF8String,dest.UTF8String,best.UTF8String,margin);return best;
}
static int Buy(DWorld *w,NSString *station,NSString *good){
    Select(w,good);int price=Quote(w,station,good).price,old=w.trade.ledger.credits;CHECK(Quote(w,station,good).stock>0);
    Confirm(w);CHECK(w.trade.ledger.credits==old-price&&[[w.trade cargoAcquisitionCosts:good onShip:w.trade.ledger.ship]isEqual:@[@(price)]]);return price;
}
static int Sell(DWorld *w,NSString *station,NSString *good,int paid){
    Select(w,good);int price=Quote(w,station,good).price,old=w.trade.ledger.credits,net=w.trade.profit;
    Tick(w,(DInput){.sell=true});CHECK(w.trade.ledger.credits==old+price&&w.trade.profit==net+price-paid&&[w.trade cargoAcquisitionCosts:good onShip:w.trade.ledger.ship].count==0);return price;
}
static void WalkHelm(DWorld *w){CHECK(w.aboard);WALK(w,{0,.65,7},{0,.65,10},{0,.65,15},{0,.65,21},{0,.65,26.4});Confirm(w);CHECK(w.activity==DFlying&&w.parkingTransit);ParkingTransit(w);}
static DWorld *Reload(void){CHECK([NSFileManager.defaultManager fileExistsAtPath:saveURL.path]);DWorld*w=[[TourWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];CHECK(w);return w;}
static void Tour(NSString *sid){
    saveURL=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];DWorld*w=[[TourWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];
    CHECK(w&&w.trade.ledger.credits==600&&w.hull==100&&[w.interior isEqual:@"drift"]);
    WALK(w,{0,0,45},{0,0,54},{0,0,61},{0,0,75.2});OpenMarket(w);
    NSString *outGood=BestLegal(w,@"drift",sid);int paidOut=Buy(w,@"drift",outGood);CloseMarket(w);
    DCraft *kite=[w craftNamed:@"kite"];simd_float3 p=[w boardingPointForCraft:kite];
    WALK(w,{0,0,61},{0,0,54},{0,0,45},{0,0,20},{0,0,p.z},p);Confirm(w);WalkHelm(w);
    GateTravel(w,@"drift",NO,YES);Nav(w,sid);GateTravel(w,sid,YES,NO);
    CHECK([w.interior isEqual:sid]&&[w.dockedStation isEqual:sid]&&[w parkedCraftAt:sid].count==2);
    // Read the actual baked map's market anchor, not an arbitrary new service.
    NSDictionary *m=FSJSON(FSURL(@"maps",sid,@"json"));simd_float3 terminal={0,0,0};BOOL found=NO;
    for(NSDictionary *t in m[@"terminals"])if([t[@"kind"]isEqual:@"market"]){terminal=JSONVec3(t,@"pos",0);found=YES;break;}
    CHECK(found&&fabsf(terminal.x)<.5&&terminal.z>14&&terminal.z<26);
    simd_float3 market=terminal-(simd_float3){0,0,2.7};WALK(w,{0,0,7},{0,0,13},market);OpenMarket(w);
    int saleOut=Sell(w,sid,outGood,paidOut);NSString *returnGood=BestLegal(w,sid,@"drift");int paidReturn=Buy(w,sid,returnGood);CloseMarket(w);
    int old=w.trade.ledger.credits,profit=w.trade.profit;float hull=w.hull;
    w=Reload();CHECK([w.interior isEqual:sid]&&w.trade.ledger.credits==old&&w.trade.profit==profit&&fabsf(w.hull-hull)<.01f&&[[w.trade cargoAcquisitionCosts:returnGood onShip:@"kite"]isEqual:@[@(paidReturn)]]);
    WALK(w,{0,0,0},{0,0,-5.7});Confirm(w);WalkHelm(w);
    GateTravel(w,sid,NO,YES);Nav(w,@"drift");GateTravel(w,@"drift",YES,NO);
    CHECK(w.aboard&&[w.dockedStation isEqual:@"drift"]);
    WALK(w,{0,.65,24},{0,.65,15},{0,.65,9},{0,0,1.3});Confirm(w);CHECK([w.interior isEqual:@"drift"]);
    simd_float3 hatch=w.player.position;WALK(w,{0,0,hatch.z},{0,0,45},{0,0,54},{0,0,61},{0,0,75.2});OpenMarket(w);
    int saleReturn=Sell(w,@"drift",returnGood,paidReturn);CloseMarket(w);int total=saleOut-paidOut+saleReturn-paidReturn;
    CHECK(w.trade.profit==total&&w.trade.ledger.credits==600+total&&w.trade.heat==0);
    w=Reload();CHECK([w.lastDock isEqual:@"drift"]&&w.trade.profit==total&&w.trade.ledger.credits==600+total&&[w.trade.ledger tonnageOnShip:@"kite"]==0);
    printf("PASS STOCK TOUR %s %s %d→%d, %s %d→%d, NET %+d CR, final %d CR HULL %.1f/%.1f, genuine two-way travel + paid trades + exact reload\n",sid.UTF8String,outGood.UTF8String,paidOut,saleOut,returnGood.UTF8String,paidReturn,saleReturn,total,w.trade.ledger.credits,w.hull,w.maxHull);
    [NSFileManager.defaultManager removeItemAtURL:saveURL error:NULL];
}
int main(int argc,char **argv){@autoreleasepool {setvbuf(stdout,NULL,_IONBF,0);[NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);NSString *only=argc>1?@(argv[1]):nil;for(NSString *sid in @[@"sluice",@"cinder",@"helix",@"freeport"])if(!only||[only isEqual:sid]){@autoreleasepool{Tour(sid);}}return 0;}}
