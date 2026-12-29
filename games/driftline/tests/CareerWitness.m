// Actual native economy and continuous-input career witness, real compiled IBSP.
// No user save file: the native game uses a unique temporary save path.
#import "../cgame/Driftline.h"
#import "../cgame/DGate.h"
#import <Cocoa/Cocoa.h>
#define CHECK(e) do{if (!(e)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#e);exit(1);}}while(0)
static NSURL *saveURL;
@interface CareerSaveWorld : DWorld @end
@implementation CareerSaveWorld
- (NSURL *)saveURL { return saveURL; }
@end
#include "StationWalkWitness.h"
#include "ParkingTransitWitness.h"
static void Tick(DWorld *w,DInput input){[w step:1.f/60 input:input];}
static void Confirm(DWorld *w){Tick(w,(DInput){.confirm=true});}
static float Speed(DCraft *c){return simd_length(c.move.velocity);}
static DQuote *Quote(DTrade *t,NSString *station,NSString *good){DQuote *q=[[t marketAt:station] quoteFor:good];CHECK(q);return q;}
static BOOL Holds(DTrade *t,NSString *good,NSArray *prices){
    return [[t cargoAcquisitionCosts:good onShip:t.ledger.ship] isEqualToArray:prices] &&
           [t.ledger quantityOf:good onShip:t.ledger.ship]==(int)prices.count;
}
static NSDictionary *RoundTrip(NSDictionary *d) {
    NSData *data=[NSJSONSerialization dataWithJSONObject:d options:0 error:NULL]; CHECK(data);
    return [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
}
static void MarketLimitsProof(void){
    DTrade *t=[DTrade loadDefault:NULL];CHECK(t);
    DQuote *origin=Quote(t,@"sluice",@"food");origin.price=10;origin.stock=40;
    t.ledger.credits=25;
    CHECK([t maxBuyUnits:@"food" at:@"sluice"]==2);
    origin.stock=1;CHECK([t maxBuyUnits:@"food" at:@"sluice"]==1);origin.stock=40;
    [t.ledger holdForShip:t.ledger.ship][@"minerals"]=@3;
    CHECK([t maxBuyUnits:@"food" at:@"sluice"]==1);
    [t.ledger holdForShip:t.ledger.ship][@"minerals"]=@4;
    CHECK([t maxBuyUnits:@"food" at:@"sluice"]==0);
    [t.ledger holdForShip:t.ledger.ship][@"minerals"]=@0;
    t.ledger.credits=0;CHECK([t maxBuyUnits:@"food" at:@"sluice"]==0);

    t.ledger.credits=25;
    for(DStationDef *station in t.stations) for(DCommodity *good in t.commodities){
        DQuote *quote=Quote(t,station.identifier,good.identifier);quote.price=10;quote.stock=40;
    }
    DQuote *destination=Quote(t,@"cinder",@"food");destination.price=20;destination.stock=40;
    NSDictionary *route=[t bestRouteFrom:@"sluice"];
    CHECK([route[@"commodity"] isEqual:@"food"] && [route[@"tonnes"] intValue]==2 && [route[@"trip"] intValue]==20);
    t.ledger.credits=0;CHECK([t bestRouteFrom:@"sluice"]==nil);
    t.ledger.credits=25;[t.ledger holdForShip:t.ledger.ship][@"minerals"]=@4;
    CHECK([t bestRouteFrom:@"sluice"]==nil);

    [t.ledger holdForShip:t.ledger.ship][@"food"]=@5;
    DQuote *sale=Quote(t,@"sluice",@"food");sale.price=3;sale.stock=INT_MAX-1;t.ledger.credits=INT_MAX-4;
    CHECK([t maxSellUnits:@"food" at:@"sluice"]==1);
    sale.stock=INT_MAX;CHECK([t maxSellUnits:@"food" at:@"sluice"]==0);
    sale.stock=0;t.ledger.credits=INT_MAX;CHECK([t maxSellUnits:@"food" at:@"sluice"]==0);
    sale.price=0;CHECK([t maxSellUnits:@"food" at:@"sluice"]==5);
    CHECK([t maxBuyUnits:@"missing" at:@"sluice"]==0 && [t maxSellUnits:@"food" at:@"missing"]==0);
    printf("PASS buy/sell availability respects hold, credits, market stock, mass and overflow; routes use affordable load sizes\n");
}
static void ReputationProof(void){
    DTrade *t=[DTrade loadDefault:NULL];CHECK(t);
    CHECK([[t stationNamed:@"drift"].faction isEqual:@"concord"] &&
          [[t stationNamed:@"helix"].faction isEqual:@"concord"] &&
          [[t stationNamed:@"sluice"].faction isEqual:@"union"] &&
          [[t stationNamed:@"cinder"].faction isEqual:@"union"] &&
          [[t stationNamed:@"freeport"].faction isEqual:@"syndicate"]);
    CHECK([t reputationForFaction:@"concord"]==0 && [t contractBonusPercentAt:@"drift"]==0);
    [t changeReputation:140 forFaction:@"concord"];
    CHECK([t reputationForFaction:@"concord"]==100 && [t contractBonusPercentAt:@"drift"]==20);
    [t changeReputation:-250 forFaction:@"concord"];
    CHECK([t reputationForFaction:@"concord"]==-100 && [t contractBonusPercentAt:@"helix"]==-20);
    [t changeReputation:0 forFaction:@""];CHECK([t contractBonusPercentAt:@"missing"]==0);

    // Board offers include the reputation modifier for normal and Elite jobs;
    // changing rep after accepting cannot rewrite the accepted payout.
    [t addRating:120];
    [t changeReputation:100 forFaction:@"concord"];
    NSArray *baseBoard=[t boardAt:@"drift"];
    NSDictionary *baseNormal=baseBoard.firstObject,*baseElite=nil;
    for(NSDictionary *job in baseBoard)if([job[@"elite"] boolValue])baseElite=job;
    CHECK(baseElite && ![baseNormal[@"elite"] boolValue]);
    int baseNormalReward=[baseNormal[@"reward"] intValue],baseEliteReward=[baseElite[@"reward"] intValue];
    [t changeReputation:100 forFaction:@"concord"];
    NSArray *favored=[t boardAt:@"drift"];
    CHECK([favored.firstObject[@"id"] isEqual:baseNormal[@"id"]]);
    CHECK([favored.firstObject[@"reward"] intValue]==(baseNormalReward*120+50)/100);
    NSDictionary *favoredElite=nil;
    for(NSDictionary *job in favored)if([job[@"elite"] boolValue])favoredElite=job;
    CHECK(favoredElite && [favoredElite[@"id"] isEqual:baseElite[@"id"]] &&
          [favoredElite[@"reward"] intValue]==(baseEliteReward*120+50)/100);
    CHECK([t acceptContract:favoredElite error:NULL]);
    int frozen=[t.activeContract[@"reward"] intValue];
    [t changeReputation:-200 forFaction:@"concord"];
    NSDictionary *unfavoredElite=nil;
    for(NSDictionary *job in [t boardAt:@"drift"])if([job[@"elite"] boolValue])unfavoredElite=job;
    CHECK([t.activeContract[@"reward"] intValue]==frozen &&
          [unfavoredElite[@"reward"] intValue]==(baseEliteReward*80+50)/100);

    DTrade *complete=[DTrade loadDefault:NULL];
    NSDictionary *courier=@{@"id":@"rep-courier",@"type":@"courier",@"from":@"drift",@"to":@"cinder",@"reward":@100,@"seconds":@60};
    CHECK([complete acceptContract:courier error:NULL] &&
          [complete completeContractAt:@"cinder" waypointReady:NO error:NULL]);
    CHECK([complete reputationForFaction:@"concord"]==3);
    NSDictionary *elite=@{@"id":@"rep-elite",@"type":@"courier",@"from":@"helix",@"to":@"cinder",@"reward":@100,@"seconds":@60,@"elite":@YES};
    CHECK([complete acceptContract:elite error:NULL] &&
          [complete completeContractAt:@"cinder" waypointReady:NO error:NULL]);
    CHECK([complete reputationForFaction:@"concord"]==8);

    DTrade *cancel=[DTrade loadDefault:NULL];
    NSDictionary *unionJob=@{@"id":@"rep-cancel",@"type":@"courier",@"from":@"sluice",@"to":@"drift",@"reward":@20,@"seconds":@60};
    CHECK([cancel acceptContract:unionJob error:NULL] && [cancel cancelContract]);
    CHECK([cancel reputationForFaction:@"union"]==-2);
    unionJob=@{@"id":@"rep-expire",@"type":@"courier",@"from":@"cinder",@"to":@"drift",@"reward":@20,@"seconds":@1};
    CHECK([cancel acceptContract:unionJob error:NULL]);[cancel tickContract:2];
    CHECK([cancel reputationForFaction:@"union"]==-4);

    DTrade *smuggle=[DTrade loadDefault:NULL];
    NSDictionary *smuggleJob=@{@"id":@"rep-smuggle",@"type":@"smuggle",@"from":@"freeport",@"to":@"sluice",@"commodity":@"narcotics",@"tonnes":@1,@"reward":@40,@"seconds":@60};
    CHECK([smuggle addCargo:@"narcotics" tonnes:1 error:NULL] &&
          [smuggle acceptContract:smuggleJob error:NULL] &&
          [smuggle completeContractAt:@"sluice" waypointReady:NO error:NULL]);
    CHECK([smuggle reputationForFaction:@"syndicate"]==7 && [smuggle reputationForFaction:@"concord"]==-3);
    DTrade *bounty=[DTrade loadDefault:NULL];
    NSDictionary *bountyJob=@{@"id":@"rep-bounty",@"type":@"bounty",@"from":@"freeport",@"to":@"drift",@"reward":@40,@"seconds":@60};
    CHECK([bounty acceptContract:bountyJob error:NULL] && [bounty claimBountyContract:@"rep-bounty" error:NULL]);
    CHECK([bounty reputationForFaction:@"syndicate"]==3); // no successful-claim cancel penalty

    DTrade *loop=[DTrade loadDefault:NULL];
    CHECK([loop buy:@"food" tonnes:1 at:@"sluice" error:NULL] &&
          [loop sell:@"food" tonnes:1 at:@"sluice" error:NULL]);
    CHECK([loop reputationForFaction:@"union"]==0);
    [complete changeReputation:40 forFaction:@"union"];
    NSDictionary *saved=RoundTrip([complete saveState]);
    DTrade *loaded=[DTrade loadDefault:NULL];CHECK([loaded loadState:saved]);
    CHECK([loaded reputationForFaction:@"concord"]==8 && [loaded reputationForFaction:@"union"]==40);
    NSMutableDictionary *legacy=[saved mutableCopy];[legacy removeObjectForKey:@"factionReputation"];
    CHECK([loaded loadState:legacy] && [loaded reputationForFaction:@"concord"]==0 && [loaded reputationForFaction:@"union"]==0);
    [loaded changeReputation:55 forFaction:@"syndicate"];[loaded resetCareer];
    CHECK([loaded reputationForFaction:@"syndicate"]==0);
    printf("PASS faction mapping, clamped reputation, frozen regular/Elite offer modifiers, contract rewards, smuggling, cancellation/expiry, bounty success, save compatibility and trade-loop immunity\n");
}
static void LedgerProof(void){
    DTrade *t=[DTrade loadDefault:NULL]; CHECK(t);
    // Exact inherited authored hull stats, not one constant fit or a
    // test-specific toughness override. Verify current and legacy save.
    CHECK(fabsf([t baseHullForShip:@"kite"]-100)<.01f);
    CHECK(fabsf([t baseHullForShip:@"osprey"]-140)<.01f);
    CHECK(fabsf([t baseHullForShip:@"lighter"]-250)<.01f);
    [t setHull:84 onShip:@"osprey"];CHECK([t loadState:RoundTrip([t saveState])]&&fabsf([t hullForShip:@"osprey"]-84)<.01f);
    NSMutableDictionary *oldHull=[RoundTrip([t saveState]) mutableCopy];[oldHull removeObjectForKey:@"hullProfile"];oldHull[@"hulls"]=@{@"osprey":@60};
    CHECK([t loadState:oldHull]&&fabsf([t hullForShip:@"osprey"]-84)<.01f);
    [t resetCareer];
    for(DShipFit *fit in t.fleet){
        const ShipDef *def=ShipDefNamed(fit.identifier);CHECK(def&&fabsf([t baseHullForShip:fit.identifier]-100*def->hull)<.01f);
        DTrade *q=[DTrade loadDefault:NULL];q.ledger.credits=10000;
        CHECK([q buyShip:fit.identifier error:NULL]);
        CHECK([q buyUpgrade:@"plating" onShip:fit.identifier error:NULL]);
        float maximum=[q maxHullForShip:fit.identifier],damage=maximum*.37f;
        CHECK(![q damageHull:damage onShip:fit.identifier]);
        float remaining=maximum-damage;NSDictionary *current=RoundTrip([q saveState]);
        DTrade *loaded=[DTrade loadDefault:NULL];CHECK([loaded loadState:current]&&fabsf([loaded hullForShip:fit.identifier]-remaining)<.02f);
        NSMutableDictionary *old=[current mutableCopy];[old removeObjectForKey:@"hullProfile"];
        old[@"hulls"]=@{fit.identifier:@(remaining*100/[q baseHullForShip:fit.identifier])};
        CHECK([loaded loadState:old]&&fabsf([loaded hullForShip:fit.identifier]-remaining)<.02f);
        CHECK([loaded repairHullOnShip:fit.identifier error:NULL]&&fabsf([loaded hullForShip:fit.identifier]-maximum)<.02f);
        printf("PASS %s actual authored hull %.0f plated %.2f damage/current/legacy save and repair\n",fit.identifier.UTF8String,[q baseHullForShip:fit.identifier],maximum);
    }
    printf("PASS authored actual hull stats Kite 100, Osprey 140, Lighter 250, all legacy damage fractions and upgrade order preserved\n");
    NSString *good=nil,*market=nil;
    for(DStationDef *s in t.stations) for(DCommodity *c in t.commodities){
        DQuote *q=Quote(t,s.identifier,c.identifier);
        if(q.stock>1 && q.price>[t averagePrice:c.identifier] && q.price<t.ledger.credits){good=c.identifier;market=s.identifier;break;}
    }
    CHECK(good && market);
    int credits=t.ledger.credits, rank=t.ratingPoints, p=Quote(t,market,good).price;
    CHECK([t buy:good tonnes:1 at:market error:NULL] && Holds(t,good,@[@(p)]));
    CHECK([t sell:good tonnes:1 at:market error:NULL] && Holds(t,good,@[]));
    CHECK(t.ledger.credits==credits && t.profit==0 && t.ratingPoints==rank && t.trades==2);
    NSString *food=@"food";
    int a=Quote(t,@"sluice",food).price,b=Quote(t,@"cinder",food).price;CHECK(b>a);
    CHECK([t buy:food tonnes:1 at:@"sluice" error:NULL] && [t buy:food tonnes:1 at:@"cinder" error:NULL]);
    CHECK(Holds(t,food,(@[@(a),@(b)])));
    CHECK([t loadState:RoundTrip([t saveState])] && Holds(t,food,(@[@(a),@(b)])));
    CHECK([t sell:food tonnes:1 at:@"cinder" error:NULL]);
    CHECK(Holds(t,food,@[@(b)]) && t.profit==b-a && t.ratingPoints>rank);
    // Jettison/scoop stores an immutable FIFO lot. Clear it, recover the same
    // paid cargo and sell at the same market: it is not newly created salvage.
    NSArray *paid=[t cargoAcquisitionCosts:food onShip:t.ledger.ship];int profit=t.profit;rank=t.ratingPoints;
    [t clearHoldOnShip:t.ledger.ship];CHECK(Holds(t,food,@[]));
    CHECK([t addCargo:food tonnes:1 acquisitionCosts:paid error:NULL] && Holds(t,food,paid));
    CHECK([t sell:food tonnes:1 at:@"cinder" error:NULL] && t.profit==profit && t.ratingPoints==rank);
    // Isolated ledger setup only: the continuous-input career below has stock
    // starting credits and never writes any ship/actor poses directly.
    t.ledger.credits=6000;CHECK([t buy:food tonnes:2 at:@"sluice" error:NULL]);
    CHECK([t buyShip:@"frontier" error:NULL] && [t selectShip:@"frontier" error:NULL]);
    CHECK(Holds(t,food,(@[@(a),@(a)])) && [t.ledger quantityOf:food onShip:@"kite"]==0);
    NSMutableDictionary *legacy=[RoundTrip([t saveState]) mutableCopy];[legacy removeObjectForKey:@"cargoUnitCosts"];
    CHECK([t loadState:legacy] && Holds(t,food,(@[NSNull.null,NSNull.null])));
    credits=t.ledger.credits;rank=t.ratingPoints;profit=t.profit;
    CHECK([t sell:food tonnes:1 at:@"cinder" error:NULL]);
    CHECK(t.ledger.credits==credits+b && t.profit==profit && t.ratingPoints==rank && Holds(t,food,@[NSNull.null]));
    CHECK([t addCargo:food tonnes:1 error:NULL] && Holds(t,food,(@[NSNull.null,@0])));
    CHECK([t sell:food tonnes:2 at:@"cinder" error:NULL] && t.profit==profit && t.ratingPoints==rank);
    CHECK([t addCargo:food tonnes:1 error:NULL] && [t sell:food tonnes:1 at:@"cinder" error:NULL] && t.profit==profit+b);
    [t resetCareer];CHECK([t.ledger.ship isEqual:@"kite"] && t.ledger.owned.count==1 && t.ledger.credits==600 && t.profit==0);
    CHECK([t buy:food tonnes:1 at:@"cinder" error:NULL]);
    CHECK([t sell:food tonnes:1 at:@"sluice" error:NULL] && t.profit==a-b && t.ratingPoints==0);
    [t resetCareer];
    NSDictionary *job=[t boardAt:@"drift"].firstObject;
    CHECK([job[@"type"] isEqual:@"cargo"] && [t acceptContract:job error:NULL]);
    int units=[job[@"tonnes"] intValue], paidPrice=Quote(t,@"drift",job[@"commodity"]).price;
    int reward=[job[@"reward"] intValue];CHECK([t buy:job[@"commodity"] tonnes:units at:@"drift" error:NULL]);
    CHECK(![t completeContractAt:@"drift" waypointReady:NO error:NULL]);
    CHECK([t completeContractAt:job[@"to"] waypointReady:NO error:NULL]);
    CHECK(t.profit==reward-units*paidPrice && t.contractsDone==1 && t.ledger.credits==600+reward-units*paidPrice);
    [t resetCareer];CHECK([t acceptContract:job error:NULL]);
    CHECK([t buy:job[@"commodity"] tonnes:units at:@"drift" error:NULL]);
    legacy=[RoundTrip([t saveState]) mutableCopy];[legacy removeObjectForKey:@"cargoUnitCosts"];
    CHECK([t loadState:legacy] && [t completeContractAt:job[@"to"] waypointReady:NO error:NULL] && t.profit==0);
    [t resetCareer];CHECK([t buy:food tonnes:1 at:@"sluice" error:NULL]);
    NSMutableDictionary *damaged=[RoundTrip([t saveState]) mutableCopy];
    damaged[@"cargoUnitCosts"]=@{t.ledger.ship:@{food:@[@(-4)]}};
    CHECK([t loadState:damaged] && Holds(t,food,@[NSNull.null]));
    printf("PASS actual DTrade wash-sale, FIFO partial sale (%d→%d), actual loss, cargo contract net+legacy, malformed receipt, JSON, ship transfer, jettison/recovery receipt, legacy unknown/free salvage, new-career reset\n",a,b);fflush(stdout);
}
static void PlaceCustomsFixture(DCraft *c,simd_float3 point){
    c.position=point;c.orientation=LookRotation((simd_float3){0,0,-1},(simd_float3){0,1,0});
    ShipMoveState move=c.move;ShipMoveReset(&move,point,c.orientation);move.velocity=0;c.move=move;
}
static void CustomsProof(void){
    // Isolated input-mechanics fixture: put the actual stock craft in its
    // real lawful Drift approach; independent of the continuous career drive.
    NSURL *old=saveURL;saveURL=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    DWorld *w=[[CareerSaveWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];
    DTrade *t=w.trade;NSString *good=@"radioactives";int p=Quote(t,@"drift",good).price;
    CHECK([t buy:good tonnes:1 at:@"drift" error:NULL]);
    DCraft *c=[w craftNamed:t.ledger.ship];w.player.position=c.position+(simd_float3){0,0,4};Confirm(w);CHECK(w.aboard);
    w.player.position=(simd_float3){0,.75,26.4};Confirm(w);CHECK(w.activity==DFlying);ParkingTransit(w);
    PlaceCustomsFixture(c,(simd_float3){0,6,-142});
    Tick(w,(DInput){0});CHECK(w.scanActive);
    Tick(w,(DInput){.sell=true});CHECK(!w.scanActive && Holds(t,good,@[]));
    DBody *can=nil;for(DBody *b in w.bodies) if(b.canister && b.acquisitionCosts){can=b;break;}
    CHECK(can && can.awaitsScoopSeparation && [can.acquisitionCosts isEqual:@[@(p)]] && simd_distance(c.position,can.position)<=22);
    for(int k=0;k<15;k++){Tick(w,(DInput){0});CHECK(can.canister && Holds(t,good,@[]));}
    // Check both sides of the physical separation threshold independently;
    // actual DWorld gameplay, not a call to private scoop or customs methods.
    PlaceCustomsFixture(c,can.position+(simd_float3){25,0,0});Tick(w,(DInput){0});
    CHECK(can.canister && !can.awaitsScoopSeparation && Holds(t,good,@[]));
    PlaceCustomsFixture(c,can.position+(simd_float3){0,0,8});Tick(w,(DInput){0});
    CHECK(!can.canister && Holds(t,good,@[@(p)]));
    CHECK(t.profit==0 && t.ratingPoints==0);
    printf("PASS physical customs scan, jettison stays outside hold, separation arms actual canister, stock scoop restores paid receipt %d\n",p);
    [NSFileManager.defaultManager removeItemAtURL:saveURL error:NULL];saveURL=old;
}
static void WalkTo(DWorld *w,const simd_float3 *goals,size_t n){Walk(w,goals,n);fflush(stdout);}
#define WALK(w,...) do{const simd_float3 goals[]={__VA_ARGS__};WalkTo(w,goals,sizeof(goals)/sizeof(*goals));}while(0)
static void Modal(DWorld *w,BOOL market,BOOL contracts){
    CHECK(w.marketOpen==market && w.contractsOpen==contracts && !w.shipyardOpen);
}
static void Select(DWorld *w,NSString *good){
    for(NSUInteger k=0;k<w.trade.commodities.count && ![w.trade.commodities[w.marketIndex].identifier isEqual:good];++k){
        Tick(w,(DInput){.move={0,-1}});Tick(w,(DInput){0});
    }
    CHECK([w.trade.commodities[w.marketIndex].identifier isEqual:good]);
}
static void WalkHelm(DWorld *w){
    CHECK(w.aboard && [w.interior isEqual:@"ship"]);
    WALK(w,{0,.65,7},{0,.65,10},{0,.65,15},{0,.65,21},{0,.65,26.4});
    Confirm(w);CHECK(w.activity==DFlying);
}
#include "FlightRouteWitness.h"
static DWorld *Reload(void){
    CHECK([[NSFileManager defaultManager] fileExistsAtPath:saveURL.path]);
    return [[CareerSaveWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];
}
static void HoldFire(DWorld *w,int ticks){
    for(int k=0;k<ticks;k++)Tick(w,(DInput){.fire=true});
}
static void PrizeProof(void){
    NSURL *old=saveURL;
    saveURL=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    DWorld *w=[[CareerSaveWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];
    DTrade *t=w.trade;
    DCraft *kite=[w craftNamed:@"kite"],*dealer=[w craftNamed:@"frontier"];
    w.player.position=[w boardingPointForCraft:dealer];
    HoldFire(w,60);CHECK(w.actionProgress>.49f && ![t ownsShip:@"frontier"]);
    Tick(w,(DInput){0});CHECK(!w.actionProgress && !w.heat);
    HoldFire(w,120);
    CHECK(w.aboard && [w ownsCraft:dealer] && [w ownsCraft:kite] && kite.parked);
    CHECK(w.heat==3 && t.ledger.credits==600 && [t reputationForFaction:@"concord"]==-20);
    DWorld *restored=Reload();
    CHECK([[restored craftNamed:@"frontier"].instanceID isEqual:dealer.instanceID] && restored.heat==3);
    w.player.position=(simd_float3){0,.75,26.4};Confirm(w);ParkingTransit(w);

    // Isolate from lanes and customs. Use actual sector rocks, input, holds,
    // projectile stepping and generated enemies, never private action calls.
    simd_float3 point={3000,600,-1400};
    PlaceCustomsFixture(dealer,point);
    DBody *rock=[w bodyNamed:@"rock0"];
    rock.position=point+(simd_float3){0,0,-100};
    Tick(w,(DInput){.cycleWeapon=true});CHECK(w.utilityMode && w.utilityTarget==rock);
    HoldFire(w,30);Tick(w,(DInput){0});
    CHECK(rock.oreLeft==4 && !w.actionProgress && w.shots.count==0);
    CHECK([t addCargo:@"food" tonnes:10 error:NULL]);
    HoldFire(w,65);CHECK(rock.oreLeft==4 && !w.actionProgress);
    [t clearHoldOnShip:@"frontier"];
    HoldFire(w,250);
    NSArray *freeOre=@[@0,@0,@0,@0];
    CHECK(!rock.oreLeft && Holds(t,@"minerals",freeOre) && [t reputationForFaction:@"union"]==2);
    restored=Reload();
    CHECK(![restored bodyNamed:@"rock0"].oreLeft && Holds(restored.trade,@"minerals",freeOre));
    CHECK(![t claimShip:@"shrike" error:NULL] && ![t ownsShip:@"shrike"] && Holds(t,@"minerals",freeOre));
    CHECK([t sell:@"minerals" tonnes:3 at:@"drift" error:NULL]);
    int paid=t.ledger.credits;
    CHECK(paid>600 && t.profit==paid-600);
    rock.position=point+(simd_float3){0,0,-500};
    PlaceCustomsFixture(dealer,[w bodyNamed:@"wreck"].position+(simd_float3){0,250,0});
    Tick(w,(DInput){.cycleWeapon=true});
    DBody *enemy=nil;
    for(DBody *b in w.bodies) if(b.pirate && b.prizeFit.length){enemy=b;break;}
    CHECK(enemy && !w.utilityMode);
    PlaceCustomsFixture(dealer,point);
    enemy.position=point+(simd_float3){0,0,-100};
    enemy.speed=0;enemy.fireCool=30;
    Tick(w,(DInput){.cycleWeapon=true});HoldFire(w,12);
    CHECK(!w.actionProgress && ![t ownsShip:enemy.prizeFit]);
    Tick(w,(DInput){.cycleWeapon=true});
    HoldFire(w,1);CHECK(w.shots.count==2);
    CHECK(w.shots[0].damage==13 && simd_dot(w.shots[0].velocity,w.shots[1].velocity)>0);
    CHECK(simd_distance(w.shots[0].velocity,w.shots[1].velocity)>5);
    for(int k=0;k<35;k++)Tick(w,(DInput){0});
    CHECK(enemy.hull==22 && enemy.drivesDown && !w.shots.count);
    Tick(w,(DInput){.cycleWeapon=true});HoldFire(w,60);
    CHECK(w.actionProgress>.49f && w.utilityTarget==enemy);
    Tick(w,(DInput){0});HoldFire(w,119);CHECK(![t ownsShip:enemy.prizeFit]);
    HoldFire(w,1);
    DCraft *prize=[w craftNamed:enemy.prizeFit];
    CHECK(enemy.hull==0 && [w ownsCraft:prize] && !prize.parked && w.activity==DFlying);
    CHECK(simd_distance(prize.position,enemy.position)<.01 && w.hull<w.maxHull*.5f);
    CHECK(dealer.parked && [w.recoveryStation isEqual:dealer.station] && w.craft.count==15);
    CHECK(!t.piratesDestroyed && !t.bountiesClaimed && t.ledger.credits==paid && Holds(t,@"minerals",@[@0]));
    HoldFire(w,40);CHECK(!w.shots.count);
    Tick(w,(DInput){0});HoldFire(w,1);CHECK(w.shots.firstObject.fromPlayer);
    restored=Reload();
    CHECK(restored.craft.count==15 && [[restored craftNamed:prize.identifier].instanceID isEqual:prize.instanceID]);
    CHECK([[restored ownedCraftStation:dealer.identifier] isEqual:dealer.station]);
    CHECK([[restored ownedCraftStation:prize.identifier] isEqual:@"drift"] && ![restored bodyNamed:@"rock0"].oreLeft);
    [restored resetCareer];
    CHECK(restored.craft.count==14 && [restored bodyNamed:@"rock0"].oreLeft==4);
    [NSFileManager.defaultManager removeItemAtURL:saveURL error:NULL];saveURL=old;
    printf("PASS physical theft, mining and sale, twin fire, interrupted transport, damaged prize, recovery and checkpoint\n");
}
int main(void){@autoreleasepool {
    setvbuf(stdout,NULL,_IONBF,0);
    [NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    saveURL=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    LedgerProof();MarketLimitsProof();ReputationProof();CustomsProof();PrizeProof();
    DWorld *w=[[CareerSaveWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];CHECK(w && [w.interior isEqual:@"drift"] && w.trade.ledger.credits==600);
    // Stock walk from initial spawn to actual authored contract board.
    WALK(w,{0,0,45},{0,0,54},{0,0,61},{0,0,70},{9.5,0,72.4});
    Tick(w,(DInput){.market=true});Modal(w,NO,YES);
    NSDictionary *job=w.contractBoard.firstObject;CHECK([job[@"type"] isEqual:@"cargo"] && [job[@"to"] isEqual:@"cinder"]);
    Tick(w,(DInput){.confirm=true,.sell=true});CHECK([w.trade.activeContract[@"id"] isEqual:job[@"id"]]);
    Tick(w,(DInput){.back=true,.confirm=true});Modal(w,NO,NO);CHECK(w.trade.activeContract);
    WALK(w,{0,0,70},{0,0,75.2});
    Tick(w,(DInput){.market=true});Modal(w,YES,NO);
    // A held stick changes the lot only once. MAX buys the remaining cargo
    // space, then a single sale returns all four FIFO units at this quote.
    Select(w,@"food");CHECK(w.marketLot==1);
    Tick(w,(DInput){.move={1,0}});Tick(w,(DInput){.move={1,0}});CHECK(w.marketLot==5);
    Tick(w,(DInput){0});Tick(w,(DInput){.move={1,0}});Tick(w,(DInput){0});
    CHECK(w.marketLot==0&&[w marketUnitsForSale:NO]==4);
    int foodPrice=Quote(w.trade,@"drift",@"food").price;
    Confirm(w);CHECK(w.trade.ledger.credits==600-4*foodPrice&&[w marketUnitsForSale:NO]==0);
    CHECK([w marketUnitsForSale:YES]==4&&[w.trade cargoAcquisitionCosts:@"food" onShip:@"kite"].count==4);
    Tick(w,(DInput){.sell=true});CHECK(w.trade.ledger.credits==600&&Holds(w.trade,@"food",@[]));
    Tick(w,(DInput){.back=true});Tick(w,(DInput){.market=true});CHECK(w.marketOpen&&w.marketLot==1);
    NSString *commodity=job[@"commodity"];int n=[job[@"tonnes"] intValue],reward=[job[@"reward"] intValue];
    CHECK(n>0 && n<=4);Select(w,commodity);
    int spend=0;
    // Opening and closing help consumes that frame; no accidental purchase
    // from a simultaneous Confirm while the help overlay is dismissed.
    Tick(w,(DInput){.help=true,.confirm=true}); CHECK(w.helpOpen && w.trade.ledger.credits==600);
    Tick(w,(DInput){.help=true,.confirm=true}); CHECK(!w.helpOpen && w.trade.ledger.credits==600);Modal(w,YES,NO);
    for(int k=0;k<n;k++){spend+=Quote(w.trade,@"drift",commodity).price;Confirm(w);}
    CHECK([w.trade.ledger quantityOf:commodity onShip:w.trade.ledger.ship]==n && w.trade.ledger.credits==600-spend);
    Tick(w,(DInput){.back=true,.sell=true});Modal(w,NO,NO);CHECK(w.trade.ledger.credits==600-spend);
    WALK(w,{0,0,61},{0,0,54},{0,0,45},{0,0,20},{0,0,-23},{-22,0,-23});
    Confirm(w);WalkHelm(w);Gate(w,@"drift",NO);Nav(w,@"cinder");
    Gate(w,@"cinder",YES);CHECK([w.interior isEqual:@"cinder"]);
    // Real overlapping terminal radii. Use the nearest contract anchor then
    // close the only modal. There must not be a hidden market waiting behind it.
    WALK(w,{0,0,7},{0,0,13},{2.52,0,16.08});
    CHECK(simd_distance(w.player.position,(simd_float3){5,0,14.4})<3.2 &&
          simd_distance(w.player.position,(simd_float3){0,0,18})<3.2);
    CHECK([w.prompt isEqual:@"driftline.prompt.boardjobs"]);
    Confirm(w);Modal(w,NO,YES);CHECK(w.trade.activeContract);
    Tick(w,(DInput){.market=true});Modal(w,NO,NO);
    Tick(w,(DInput){.market=true});Modal(w,NO,YES);CHECK(w.trade.activeContract);
    Confirm(w);CHECK(!w.trade.activeContract && w.trade.contractsDone==1 && w.trade.profit==reward-spend &&
         w.trade.ledger.credits==600+reward-spend && Holds(w.trade,commodity,@[]));
    Tick(w,(DInput){.market=true});Modal(w,NO,NO);Tick(w,(DInput){0});Modal(w,NO,NO);
    WALK(w,{0,0,15.2});Tick(w,(DInput){.market=true});Modal(w,YES,NO);Select(w,@"minerals");
    int first=Quote(w.trade,@"cinder",@"minerals").price;Confirm(w);
    int second=Quote(w.trade,@"cinder",@"minerals").price;Confirm(w);CHECK(Holds(w.trade,@"minerals",(@[@(first),@(second)])));
    int credits=w.trade.ledger.credits;int profit=w.trade.profit;
    w=Reload();CHECK([w.lastDock isEqual:@"cinder"] && [w.interior isEqual:@"cinder"] && w.trade.ledger.credits==credits &&
         w.trade.profit==profit && Holds(w.trade,@"minerals",(@[@(first),@(second)])));
    WALK(w,{0,0,0},{0,0,-5.7});Confirm(w);WalkHelm(w);Gate(w,@"cinder",NO);Nav(w,@"drift");
    Gate(w,@"drift",YES);
    CHECK(w.aboard && [w.interior isEqual:@"ship"]);
    WALK(w,{0,.65,24},{0,.65,15},{0,.65,9},{0,0,1.3});Confirm(w);
    CHECK([w.interior isEqual:@"drift"]);simd_float3 hatch=w.player.position;WALK(w,{0,0,hatch.z},{0,0,45},{0,0,54},{0,0,61},{0,0,75.2});
    Tick(w,(DInput){.market=true});Modal(w,YES,NO);Select(w,@"minerals");
    int proceeds=0;for(int k=0;k<2;k++){proceeds+=Quote(w.trade,@"drift",@"minerals").price;Tick(w,(DInput){.sell=true});}
    CHECK(w.trade.ledger.credits==credits+proceeds && w.trade.profit==profit+proceeds-first-second && Holds(w.trade,@"minerals",@[]));
    w=Reload();CHECK([w.lastDock isEqual:@"drift"] && w.trade.contractsDone==1 && w.trade.ledger.credits==credits+proceeds &&
        w.trade.profit==profit+proceeds-first-second && Holds(w.trade,@"minerals",@[]));
    printf("PASS actual stock career: walk→accept/buy→board/helm→continuous sector flight→Cinder delivery net %d→reload→return trade actual margin %d→final reload; credits %d\n",reward-spend,proceeds-first-second,w.trade.ledger.credits);
    [NSFileManager.defaultManager removeItemAtURL:saveURL error:NULL];return 0;
}}
