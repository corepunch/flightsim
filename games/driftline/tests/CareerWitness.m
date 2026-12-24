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
static void LedgerProof(void){
    DTrade *t=[DTrade loadDefault:NULL]; CHECK(t);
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
    w.player.position=(simd_float3){0,.75,26.4};Confirm(w);CHECK(w.activity==DFlying);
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
static DInput Steer(DCraft *c,simd_float3 direction,float throttle){
    simd_float3 v=simd_act(simd_inverse(c.orientation),simd_normalize(direction));
    simd_float3 u=simd_act(simd_inverse(c.orientation),(simd_float3){0,1,0});
    DInput i={0};i.yaw=clampf(atan2f(v.x,-v.z)*1.8f,-1,1);
    i.pitch=clampf(atan2f(v.y,hypotf(v.x,v.z))*1.8f,-1,1);
    i.roll=clampf(atan2f(u.x,u.y)*1.25f,-1,1);
    i.throttle=throttle*clampf((-v.z-.65f)/.3f,0,1);
    return i;
}
static void FlyTo(DWorld *w,simd_float3 goal,float vmax,float tolerance){
    DCraft *c=[w craftNamed:w.trade.ledger.ship];float max=[w.trade maxSpeedForShip:c.identifier];
    for(int k=0;k<6000;k++){
        if(w.activity!=DFlying){fprintf(stderr,"Flight interrupted at %.2f %.2f %.2f, hull %.1f toast %s\n",c.position.x,c.position.y,c.position.z,w.hull,w.toast.UTF8String);exit(1);}
        simd_float3 d=goal-c.position;float rem=simd_length(d);
        if(rem<tolerance && Speed(c)<2) {printf("PASS continuous flight waypoint (%.1f %.1f %.1f), error %.2f\n",goal.x,goal.y,goal.z,rem);fflush(stdout);return;}
        DInput i=Steer(c,rem>.0001f?d:QuatForward(c.orientation),rem<tolerance*.5f?0:fminf(vmax,rem*.85f)/max);
        Tick(w,i);
    }
    fprintf(stderr,"blocked flight: goal %.2f %.2f %.2f actual %.2f %.2f %.2f speed %.2f\n",goal.x,goal.y,goal.z,c.position.x,c.position.y,c.position.z,Speed(c));exit(1);
}
static void Align(DWorld *w,simd_float3 heading){
    DCraft *c=[w craftNamed:w.trade.ledger.ship];
    for(int k=0;k<1200;k++){
        if(simd_dot(QuatForward(c.orientation),heading)>.99995f && Speed(c)<.3f && simd_dot(QuatUp(c.orientation),(simd_float3){0,1,0})>.999f)return;
        Tick(w,Steer(c,heading,0));CHECK(w.activity==DFlying);
    }
    CHECK(NO);
}
static void Gate(DWorld *w,NSString *sid,BOOL inward){
    DCraft *c=[w craftNamed:w.trade.ledger.ship];
    NSDictionary *record=FSJSON(FSURL(@"maps",sid,@"json"))[@"dockingPortal"];
    DGate g=DGateRead(record);CHECK(g.valid);
    simd_float4x4 mat=[w sectorFromPort:sid];
    simd_float3 center=mat.columns[3].xyz+g.center.x*mat.columns[0].xyz+g.center.y*mat.columns[1].xyz+g.center.z*mat.columns[2].xyz;
    simd_float3 out=simd_normalize(g.out.x*mat.columns[0].xyz+g.out.y*mat.columns[1].xyz+g.out.z*mat.columns[2].xyz);
    float max=[w.trade maxSpeedForShip:c.identifier];
    BOOL outer=![sid isEqual:@"drift"];
    // High-speed ordinary travel: the outer sector has real pirates within
    // 980m of Cinder. Align outside their range and do not stop in the
    // hostile approach. No combat/traffic/collision state is bypassed.
    float alignedDepth=outer?1120.f:g.outside+22.f;
    if(!inward){
        float leaveDepth=outer?1120.f:g.outside+25.f;
        for(int k=0;k<1800 && simd_dot(c.position-center,out)<leaveDepth;k++){
            Tick(w,Steer(c,out,outer?.90f:.18f));CHECK(w.activity==DFlying);
        }
        CHECK(simd_dot(c.position-center,out)>=leaveDepth && !w.dockedStation.length);return;
    }
    simd_float3 approach=center+out*alignedDepth;
    FlyTo(w,approach,outer?145:120,.6f);Align(w,-out);BOOL crossed=NO;
    simd_float3 aim=center+out*(g.inside+.4f);
    for(int k=0;k<2600 && w.activity==DFlying;k++){
        float before=simd_dot(c.position-center,out);
        simd_float3 d=aim-c.position;
        // Approach on the authored axis, correcting small lateral tracking errors
        // while preserving inward heading/velocity for the real dock check.
        simd_float3 lateral=d-simd_dot(d,out)*out;
        // Reach a low touchdown speed before the four-metre valid docking window.
        float speed=outer?fmaxf(6,fminf(145,(before-20)*.65f)):(before>8?22:7);
        // A look-ahead proportional to actual speed avoids oversteering at
        // cruise (the old 5.5m lookahead oscillated and slowed into pirates).
        // This is the witness driver only, not a change to ShipMove/game AI.
        float lookAhead=fmaxf(12.f,2.f*Speed(c));
        DInput i=Steer(c,-out+lateral/lookAhead,speed/max); i.confirm=true;
        Tick(w,i);float after=simd_dot(c.position-center,out);
        if(before>=0 && after<0)crossed=YES;
        if((k%60)==0) printf("gate %s depth %.3f speed %.3f hull %.1f lateral %.2f facing %.4f dock %s toast %s\n",sid.UTF8String,after,Speed(c),w.hull,simd_length(lateral),-simd_dot(QuatForward(c.orientation),out),w.lastDock.UTF8String,w.toast.UTF8String);
    }
    if(!(crossed && w.activity==DOnFoot && [w.dockedStation isEqual:sid] && [w.lastDock isEqual:sid])){
        fprintf(stderr,"Dock failed %s: crossed=%d activity=%ld position %.3f %.3f %.3f depth %.3f speed %.3f hull %.1f lastDock=%s toast=%s\n",sid.UTF8String,crossed,(long)w.activity,c.position.x,c.position.y,c.position.z,simd_dot(c.position-center,out),Speed(c),w.hull,w.lastDock.UTF8String,w.toast.UTF8String);exit(1);
    }
    printf("PASS actual approached, crossed and landed at %s\n",sid.UTF8String);fflush(stdout);
}
static void Nav(DWorld *w,NSString *sid){
    for(int k=0;k<8 && ![[w navTarget].identifier isEqual:sid];k++) Tick(w,(DInput){.market=true});
    CHECK([[w navTarget].identifier isEqual:sid]);
}
static DWorld *Reload(void){
    CHECK([[NSFileManager defaultManager] fileExistsAtPath:saveURL.path]);
    return [[CareerSaveWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];
}
int main(void){@autoreleasepool {
    setvbuf(stdout,NULL,_IONBF,0);
    [NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    saveURL=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    LedgerProof();CustomsProof();
    DWorld *w=[[CareerSaveWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];CHECK(w && [w.interior isEqual:@"drift"] && w.trade.ledger.credits==600);
    // Stock walk from initial spawn to actual authored contract board.
    WALK(w,{0,0,45},{0,0,54},{0,0,61},{0,0,70},{9.5,0,72.4});
    Tick(w,(DInput){.market=true});Modal(w,NO,YES);
    NSDictionary *job=w.contractBoard.firstObject;CHECK([job[@"type"] isEqual:@"cargo"] && [job[@"to"] isEqual:@"cinder"]);
    Tick(w,(DInput){.confirm=true,.sell=true});CHECK([w.trade.activeContract[@"id"] isEqual:job[@"id"]]);
    Tick(w,(DInput){.back=true,.confirm=true});Modal(w,NO,NO);CHECK(w.trade.activeContract);
    WALK(w,{0,0,70},{0,0,75.2});
    Tick(w,(DInput){.market=true});Modal(w,YES,NO);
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
    CHECK([w.interior isEqual:@"drift"]);WALK(w,{0,0,45},{0,0,54},{0,0,61},{0,0,75.2});
    Tick(w,(DInput){.market=true});Modal(w,YES,NO);Select(w,@"minerals");
    int proceeds=0;for(int k=0;k<2;k++){proceeds+=Quote(w.trade,@"drift",@"minerals").price;Tick(w,(DInput){.sell=true});}
    CHECK(w.trade.ledger.credits==credits+proceeds && w.trade.profit==profit+proceeds-first-second && Holds(w.trade,@"minerals",@[]));
    w=Reload();CHECK([w.lastDock isEqual:@"drift"] && w.trade.contractsDone==1 && w.trade.ledger.credits==credits+proceeds &&
        w.trade.profit==profit+proceeds-first-second && Holds(w.trade,@"minerals",@[]));
    printf("PASS actual stock career: walk→accept/buy→board/helm→continuous sector flight→Cinder delivery net %d→reload→return trade actual margin %d→final reload; credits %d\n",reward-spend,proceeds-first-second,w.trade.ledger.credits);
    [NSFileManager.defaultManager removeItemAtURL:saveURL error:NULL];return 0;
}}
