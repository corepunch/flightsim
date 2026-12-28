// Actual native dealer and parked-hull production witness. Rich saved ledger is
// an explicit test fixture (not a claim that the flight earned 7000 credits).
// All purchase/boarding/flight/market actions after setup are normal DInput.
#import "../cgame/Driftline.h"
#import "../cgame/DGate.h"
#import "../cgame/DParking.h"
#import "World.h"
#import "Common.h"
#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#define CHECK(e) do{if(!(e)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#e);exit(1);}}while(0)
static NSURL *saveURL;
@interface FleetSaveWorld:DWorld @end
@implementation FleetSaveWorld
- (NSURL *)saveURL {return saveURL;}
@end
#include "StationWalkWitness.h"
#include "ParkingTransitWitness.h"
static void Tick(DWorld *w,DInput input){[w step:1.f/60 input:input];}
static void Confirm(DWorld *w){Tick(w,(DInput){.confirm=true});}
static float Speed(DCraft *c){return simd_length(c.move.velocity);}
#define WALK(w,...) do{const simd_float3 goals[]={__VA_ARGS__};Walk(w,goals,sizeof(goals)/sizeof(*goals));}while(0)
#include "FlightRouteWitness.h"
static void WalkHelm(DWorld *w){
    CHECK(w.aboard);WALK(w,{0,.65,7},{0,.65,10},{0,.65,15},{0,.65,21},{0,.65,26.4});
    Confirm(w);CHECK(w.activity==DFlying&&w.parkingTransit);
}
static void SelectFit(DWorld *w,NSString *id){
    for(NSUInteger i=0;i<w.trade.fleet.count+w.trade.upgrades.count+w.trade.liveries.count+1&&!([w.trade.fleet count]>(NSUInteger)w.shipyardIndex&&[w.trade.fleet[w.shipyardIndex].identifier isEqual:id]);i++){
        Tick(w,(DInput){.move={0,-1}});Tick(w,(DInput){0});
    }
    CHECK(w.shipyardIndex>=0&&w.shipyardIndex<(NSInteger)w.trade.fleet.count&&[w.trade.fleet[w.shipyardIndex].identifier isEqual:id]);
}
static void SelectGood(DWorld *w,NSString *id){
    for(NSUInteger i=0;i<w.trade.commodities.count&&![w.trade.commodities[w.marketIndex].identifier isEqual:id];i++){
        Tick(w,(DInput){.move={0,-1}});Tick(w,(DInput){0});
    }
    CHECK([w.trade.commodities[w.marketIndex].identifier isEqual:id]);
}
static DQuote *Quote(DWorld *w,NSString *station,NSString *good){DQuote *q=[[w.trade marketAt:station] quoteFor:good];CHECK(q);return q;}
static NSDictionary *Locations(DWorld *w){return [w careerState][@"fleetWorld"][@"locations"];}
static NSString *OwnedID(DWorld *w,NSString *fit){return [w careerState][@"fleetWorld"][@"owned"][fit];}
static void Aim(DWorld *w,simd_float3 p){
    simd_float3 d=p-w.player.position;
    float want=atan2f(d.x,d.z),angle=atan2f(sinf(want-w.lookYaw),cosf(want-w.lookYaw));
    Tick(w,(DInput){.lookDelta={angle,-.08f-w.lookPitch}});
}
@interface FleetVisual:NSObject
@property(nonatomic,strong) SCNScene *scene;
@property(nonatomic,strong) SCNNode *root,*camera;
@property(nonatomic,strong) WorldScene *worldScene;
@property(nonatomic,strong) SCNRenderer *metal;
@property(nonatomic,strong) DRenderer *renderer;
@property(nonatomic,strong) DHUD *hud;
@property(nonatomic,strong) NSURL *out;
@end
@implementation FleetVisual
- (instancetype)initWithWorld:(DWorld *)w out:(NSURL *)out {
    if(!(self=[super init]))return nil;
    _out=out;_scene=[SCNScene scene];_root=[SCNNode node];_camera=[SCNNode node];_camera.camera=[SCNCamera camera];
    [_scene.rootNode addChildNode:_root];[_scene.rootNode addChildNode:_camera];
    _worldScene=[[WorldScene alloc]initWithParent:_root];
    _renderer=[[DRenderer alloc]initWithWorld:w scene:_scene camera:_camera parent:_root worldScene:_worldScene device:nil];
    CHECK(!_renderer.stationLoadError);
    _hud=[[DHUD alloc]initWithWorld:w];_hud.size=CGSizeMake(1280,720);
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();CHECK(device);
    _metal=[SCNRenderer rendererWithDevice:device options:nil];_metal.scene=_scene;_metal.pointOfView=_camera;_metal.overlaySKScene=_hud;
    return self;
}
- (void)sync:(float)dt{[_renderer sync:dt viewport:CGSizeMake(1280,720)];[_hud refresh];CHECK(!_renderer.stationLoadError);}
- (void)frame:(NSString *)name{
    [self sync:1.f/30];
    // The fleet-only pass tests the live hulls and HUD without drawing a
    // station. Keep the real BSP loaded for collision and placement checks.
    SCNNode *station=_worldScene.renderer.node;
    BOOL hidden=station.hidden;
    if(!_out)station.hidden=YES;
    NSImage *img=[_metal snapshotAtTime:1 withSize:NSMakeSize(1280,720) antialiasingMode:SCNAntialiasingModeMultisampling2X];
    if(!_out)station.hidden=hidden;
    CHECK(img);NSBitmapImageRep *bmp=[NSBitmapImageRep imageRepWithData:img.TIFFRepresentation];
    NSData *png=[bmp representationUsingType:NSBitmapImageFileTypePNG properties:@{}];CHECK(png.length>10000);
    if(_out)CHECK([png writeToURL:[_out URLByAppendingPathComponent:name] atomically:YES]);
}
- (void)checkLayout:(DWorld *)w {
    // Measure real SpriteKit text rectangles, not a string-length estimate.
    // Driftline supports landscape; compact landscape is a separate logical
    // viewport check, not a claim of physical phone performance.
    for(int compact=0;compact<2;compact++){
        CGSize size=compact?CGSizeMake(844,390):CGSizeMake(1280,720);
        _hud.size=size;[_hud refresh];
        CGRect viewport=CGRectMake(0,0,size.width,size.height);
        NSMutableDictionary *rects=[NSMutableDictionary dictionary];
        for(NSString *key in @[@"title",@"status",@"inspect",@"nav",@"zone",@"heat",@"market",@"prompt",@"toast"]){
            SKLabelNode *label=[_hud valueForKey:key];CHECK(label);
            if(label.hidden||label.alpha<.01||!label.text.length)continue;
            CGRect rect=label.frame;
            printf("HUD %dx%d %s %.1f %.1f %.1f %.1f size%.1f\n",(int)size.width,(int)size.height,key.UTF8String,rect.origin.x,rect.origin.y,rect.size.width,rect.size.height,label.fontSize);
            CHECK(CGRectContainsRect(viewport,rect)&&label.fontSize>=9);
            rects[key]=[NSValue valueWithRect:rect];
        }
        for(NSArray *pair in @[@[@"title",@"status"],@[@"zone",@"inspect"],@[@"heat",@"nav"],@[@"market",@"status"],@[@"market",@"prompt"],@[@"market",@"toast"]])
            if(rects[pair[0]]&&rects[pair[1]])CHECK(!CGRectIntersectsRect([rects[pair[0]] rectValue],[rects[pair[1]] rectValue]));
        if(w.shipyardOpen&&(NSUInteger)w.shipyardIndex<w.trade.fleet.count){
            SKLabelNode *board=[_hud valueForKey:@"market"];CHECK(board.text.length&&![board.text containsString:@"{#"]);
            for(DShipFit *fit in w.trade.fleet){const ShipDef *def=ShipDefNamed(fit.identifier);CHECK(def);NSString *name=L10nExpand([NSString stringWithUTF8String:def->displayName]);
                CHECK(name.length&&![name containsString:@"game.class."]&&[board.text containsString:name]);}
            CHECK([board.text containsString:L10n(@"game.class.marine_lighter")]);
        }
        if(w.shipyardOpen||w.marketOpen||w.contractsOpen){
            SKShapeNode *panel=[_hud valueForKey:@"marketBack"];CHECK(panel&&!panel.hidden);
            CHECK(CGRectContainsRect(viewport,panel.frame));
            for(NSString *key in @[@"status",@"prompt",@"toast"])
                if(rects[key])CHECK(!CGRectIntersectsRect(panel.frame,[rects[key] rectValue]));
        }
    }
    _hud.size=CGSizeMake(1280,720);[_hud refresh];
}
- (void)checkWorld:(DWorld *)w {
    [self sync:0];NSUInteger visible=0,all=0;
    for(DCraft *craft in w.craft){
        NSString *name=[@"craft:" stringByAppendingString:craft.instanceID];
        SCNNode *node=[_root childNodeWithName:name recursively:YES];CHECK(node);all++;
        if(!node.hidden)visible++;
        __block NSUInteger vertices=0;
        [node enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
            for(SCNGeometrySource *source in [n.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex])vertices=MAX(vertices,source.vectorCount);
        }];
        // The shipping fighter has a real detailed mesh; SceneKit's historical
        // silent fallback is a 24-vertex box, which must not pass this witness.
        CHECK(vertices>100);
        if(w.activity==DOnFoot&&!w.aboard){
            BOOL local=craft.parked&&[craft.station isEqual:w.interior];
            CHECK(node.hidden!=local);
            if(local)CHECK(simd_distance(node.simdPosition,[w localPositionForCraft:craft])<.001);
        }
    }
    CHECK(all==14);
    if(w.activity==DOnFoot)CHECK(visible==(w.aboard?0:[w parkedCraftAt:w.interior].count));
    printf("PASS real ship-definition/fourteen-instance meshes, visible local hulls %zu in %s (no duplicate/remote box)\n",visible,w.interior.UTF8String);
}
@end
static void VerifyFootHull(DWorld *w,DCraft *craft){
    simd_float3 start=w.player.position,center=[w localPositionForCraft:craft],d=center-start;d.y=0;
    float length=simd_length(d);CHECK(length>1);d/=length;float a=w.lookYaw;
    DInput i={0};i.move=(simd_float2){d.x*cosf(a)-d.z*sinf(a),d.x*sinf(a)+d.z*cosf(a)};
    for(int k=0;k<120;k++)Tick(w,i);
    DShipFit *fit=[w.trade fitNamed:craft.identifier];simd_float3 lo,hi;
    DRotatedHull(fit.hullMin,fit.hullMax,[w localOrientationForCraft:craft],&lo,&hi);
    simd_float3 p=w.player.position;float gap=p.x<center.x?center.x+lo.x-p.x:p.x-(center.x+hi.x);
    CHECK(gap>.28f&&gap<1.6f);CHECK(simd_distance(start,p)<2.f);
    printf("PASS ordinary held walk cannot penetrate parked craft, hull clearance %.3fm\n",gap);
}
static void TransferFrames(DWorld *w,FleetVisual *v,NSString *name){
    CHECK(w.parkingTransit);DCraft *c=[w craftNamed:w.trade.ledger.ship];float dist=0;int tick=0;
    for(;tick<1800&&w.parkingTransit;tick++){
        simd_float3 p=c.position;Tick(w,(DInput){0});CHECK(simd_distance(p,c.position)<.24);
        dist+=simd_distance(p,c.position);
        if(tick%8==0)[v sync:8.f/60];
        if(tick==0||tick==120||tick==240||tick==360)
            [v frame:[NSString stringWithFormat:@"%@-%03d.png",name,tick]];
    }
    CHECK(!w.parkingTransit&&dist>1&&tick>0);[v frame:[name stringByAppendingString:@"-end.png"]];
    printf("PASS actual visible transfer %.2fm / %d fixed ticks\n",dist,tick);
}
int main(int argc,const char *argv[]){@autoreleasepool {
    setvbuf(stdout,NULL,_IONBF,0);[NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    saveURL=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    BOOL fleetOnly=argc==2 && [@(argv[1]) isEqual:@"--fleet-only"];
    NSURL *out=nil;
    if(!fleetOnly){
        out=argc>1?[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]:[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        CHECK([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:NULL]);
    }
    DTrade *trade=[DTrade loadDefault:NULL];CHECK(trade);trade.ledger.credits=7000;
    DWorld *w=[[FleetSaveWorld alloc]initWithTrade:trade];CHECK(w&&w.trade.ledger.credits==7000);
    CHECK([w parkedCraftAt:@"drift"].count==6);for(NSString *sid in @[@"sluice",@"cinder",@"helix",@"freeport"])CHECK([w parkedCraftAt:sid].count==2);
    for(NSArray *stock in @[@[@"sluice",@"lighter"],@[@"cinder",@"osprey"],@[@"helix",@"frontier"],@[@"freeport",@"executioner"]])
        CHECK([w availableCraft:stock[1] atStation:stock[0]]);
    for(NSArray *stock in @[@[@"sluice",@"rook"],@[@"cinder",@"talon"],@[@"helix",@"shrike"],@[@"freeport",@"strix"]])
        CHECK([w availableCraft:stock[1] atStation:stock[0]]);
    FleetVisual *v=[[FleetVisual alloc]initWithWorld:w out:out];[v checkWorld:w];[v frame:@"00-drift-six-hulls.png"];
    NSDictionary *initialState=[w careerState];
    NSDictionary *initialLocations=Locations(w);NSString *kiteID=OwnedID(w,@"kite");
    CHECK(kiteID.length&&[w availableCraft:@"kite" atStation:@"drift"]&&![w availableCraft:@"kite" atStation:@"cinder"]);
    // Real contract cargo acquisition and stock route use the normal terminal.
    WALK(w,{0,0,45},{0,0,54},{0,0,61},{0,0,75.2});Tick(w,(DInput){.market=true});CHECK(w.marketOpen);
    SelectGood(w,@"machinery");int paid=Quote(w,@"drift",@"machinery").price,credits=w.trade.ledger.credits;Confirm(w);
    [v checkLayout:w];
    CHECK(w.trade.ledger.credits==credits-paid&&[w.trade cargoAcquisitionCosts:@"machinery" onShip:@"kite"].count==1);
    Tick(w,(DInput){.back=true});
    // Real main hangar walking path, not seed positions.
    DCraft *kite=[w craftNamed:@"kite"];simd_float3 kp=[w boardingPointForCraft:kite];
    WALK(w,{0,0,61},{0,0,54},{0,0,45},{0,0,20},{0,0,kp.z},kp);
    Aim(w,[w localPositionForCraft:kite]);[v frame:@"01-owned-kite.png"];[v checkLayout:w];VerifyFootHull(w,kite);
    Confirm(w);CHECK(w.aboard);[v checkWorld:w];WalkHelm(w);TransferFrames(w,v,@"02-launch");
    Gate(w,@"drift",NO);Nav(w,@"cinder");Gate(w,@"cinder",YES);
    CHECK([w.interior isEqual:@"cinder"]&&[w parkedCraftAt:@"cinder"].count==3);[v checkWorld:w];[v frame:@"03-cinder-arrival.png"];
    NSMutableDictionary *patrolBefore=[NSMutableDictionary dictionary];
    for(DBody *pirate in w.bodies)if(pirate.pirate&&pirate.hull>0)
        patrolBefore[pirate.identifier]=@[@(pirate.position.x),@(pirate.position.y),@(pirate.position.z)];
    CHECK(patrolBefore.count>0);

    DCraft *deal=[w availableCraft:@"osprey" atStation:@"cinder"];CHECK(deal&&![w ownsCraft:deal]);
    NSString *dealerID=deal.instanceID;CHECK(![dealerID hasPrefix:@"drift/"]);
    NSString *newDealerID=[w availableCraft:@"talon" atStation:@"cinder"].instanceID;
    CHECK([newDealerID isEqual:@"cinder/outer-west"]);
    simd_float3 dp=[w boardingPointForCraft:deal];
    // Leave the center berth marshal's working lane clear; the certified
    // parallel foot lane remains within the actual parked-hull clearance.
    WALK(w,{0,0,-10},{-1.25,0,-11},{-1.25,0,dp.z},dp);Aim(w,[w localPositionForCraft:deal]);[v frame:@"04-real-local-dealer.png"];
    VerifyFootHull(w,deal);Confirm(w);CHECK(w.shipyardOpen);SelectFit(w,@"talon");
    int talonCost=[w.trade fitNamed:@"talon"].price,beforeTalon=w.trade.ledger.credits;
    [v frame:@"05-order-local-stock.png"];[v checkLayout:w];Confirm(w);
    CHECK(w.trade.ledger.credits==beforeTalon-talonCost&&[w.trade.ledger.ship isEqual:@"talon"]&&[OwnedID(w,@"talon") isEqual:newDealerID]);
    CHECK([[w.trade cargoAcquisitionCosts:@"machinery" onShip:@"talon"] isEqual:@[@(paid)]]);
    SelectFit(w,@"osprey");int cost=[w.trade fitNamed:@"osprey"].price,before=w.trade.ledger.credits;
    Confirm(w);CHECK(w.trade.ledger.credits==before-cost&&[w.trade.ledger.ship isEqual:@"osprey"]&&[OwnedID(w,@"osprey") isEqual:dealerID]);
    CHECK([[w.trade cargoAcquisitionCosts:@"machinery" onShip:@"osprey"] isEqual:@[@(paid)]]);
    CHECK([w ownedCraftStation:@"kite"]&&[[w ownedCraftStation:@"kite"] isEqual:@"cinder"]);
    CHECK(![w availableCraft:@"kite" atStation:@"drift"]&&[w availableCraft:@"kite" atStation:@"cinder"]);
    CHECK(![w availableCraft:@"talon" atStation:@"drift"]&&![w availableCraft:@"osprey" atStation:@"drift"]);CHECK([w craftNamed:@"executioner"]==nil);
    float minPatrol=INFINITY;NSUInteger live=0;
    for(DBody *pirate in w.bodies)if(patrolBefore[pirate.identifier]){
        NSArray *old=patrolBefore[pirate.identifier];simd_float3 p={(float)[old[0] doubleValue],(float)[old[1] doubleValue],(float)[old[2] doubleValue]};
        CHECK(pirate.pirate&&pirate.hull>0&&!pirate.hostile);live++;
        minPatrol=fminf(minPatrol,simd_distance(p,pirate.position));
    }
    CHECK(live==patrolBefore.count&&minPatrol>4);printf("PASS actual %zu live former pursuers patrol while docked, minimum displacement %.2fm, no removal or freeze\n",live,minPatrol);
    Tick(w,(DInput){.back=true});Confirm(w);CHECK(w.aboard);WalkHelm(w);TransferFrames(w,v,@"06-osprey-launch");GateTravel(w,@"cinder",NO,YES);Nav(w,@"drift");Gate(w,@"drift",YES);
    CHECK(w.aboard&&[[w ownedCraftStation:@"osprey"] isEqual:@"drift"]&&[[w ownedCraftStation:@"kite"] isEqual:@"cinder"]&&[[w ownedCraftStation:@"talon"] isEqual:@"cinder"]);
    // Real inactive owned craft remains in its Cinder bay and the purchased
    // Osprey keeps its original Cinder dealership provenance at the new pad.
    NSDictionary *loc=Locations(w);CHECK([loc[kiteID][@"station"] isEqual:@"cinder"]&&[loc[dealerID][@"station"] isEqual:@"drift"]&&[loc[newDealerID][@"station"] isEqual:@"cinder"]);
    CHECK([loc[@"drift/west-02"] isEqual:initialLocations[@"drift/west-02"]]);
    WALK(w,{0,.65,24},{0,.65,15},{0,.65,9},{0,0,1.3});Confirm(w);CHECK([w.interior isEqual:@"drift"]);
    simd_float3 hp=w.player.position;WALK(w,{0,0,hp.z},{0,0,45},{0,0,54},{0,0,61},{0,0,75.2});
    Tick(w,(DInput){.market=true});CHECK(w.marketOpen);SelectGood(w,@"machinery");
    int sale=Quote(w,@"drift",@"machinery").price,preSale=w.trade.ledger.credits,preProfit=w.trade.profit;
    Tick(w,(DInput){.sell=true});CHECK(w.trade.ledger.credits==preSale+sale&&w.trade.profit==preProfit+sale-paid);
    Tick(w,(DInput){.back=true});
    // Normal reload of actual JSON, not in-memory fabricated locations.
    NSDictionary *beforeReload=[w careerState][@"fleetWorld"];
    w=[[FleetSaveWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];CHECK(w&&[[w careerState][@"fleetWorld"] isEqual:beforeReload]);
    CHECK([[w ownedCraftStation:@"kite"] isEqual:@"cinder"]&&[[w ownedCraftStation:@"osprey"] isEqual:@"drift"]&&[[w ownedCraftStation:@"talon"] isEqual:@"cinder"]);
    v=[[FleetVisual alloc]initWithWorld:w out:out];[v checkWorld:w];[v frame:@"07-drift-reloaded.png"];
    // Real shipyard terminal at the apron, attempt remote switch. No purchase,
    // cargo transfer, teleport, or exact location change is allowed.
    WALK(w,{0,0,36.4},{29,0,36.4},{30.8,0,36.4});Confirm(w);CHECK(w.shipyardOpen);
    SelectFit(w,@"kite");NSDictionary *frozen=[w careerState][@"fleetWorld"];int cash=w.trade.ledger.credits;Confirm(w);
    CHECK(w.trade.ledger.credits==cash&&[w.trade.ledger.ship isEqual:@"osprey"]&&[[w careerState][@"fleetWorld"] isEqual:frozen]);
    Tick(w,(DInput){.sell=true});CHECK([[w navTarget].identifier isEqual:@"cinder"]);
    SelectFit(w,@"shrike");Tick(w,(DInput){.sell=true});CHECK([[w navTarget].identifier isEqual:@"helix"]);
    CHECK(w.trade.ledger.credits==cash&&[[w careerState][@"fleetWorld"] isEqual:frozen]);
    Tick(w,(DInput){.move={1,0}});Tick(w,(DInput){0});
    CHECK(w.shipyardIndex==(NSInteger)w.trade.fleet.count);[v checkLayout:w];
    Tick(w,(DInput){.move={-1,0}});Tick(w,(DInput){0});CHECK(w.shipyardIndex==0);
    [v frame:@"08-remote-owned-hull.png"];
    printf("PASS actual paid outer-west Talon (%s) and Osprey (%s) dealers; Talon and old hull %s remain Cinder, real return sale/receipt and exact saved fleet, remote selection refused\n",newDealerID.UTF8String,dealerID.UTF8String,kiteID.UTF8String);
    Tick(w,(DInput){.back=true});
    // Old save migration: no fleetWorld field existed before this change.
    NSMutableDictionary *legacy=[[w careerState] mutableCopy];[legacy removeObjectForKey:@"fleetWorld"];legacy[@"lastDock"]=@"helix";legacy[@"dock"]=@"helix";
    int balance=w.trade.ledger.credits;CHECK([w loadCareer:legacy]&&w.trade.ledger.credits==balance);
    DCraft *owned=[w craftNamed:w.trade.ledger.ship];CHECK(owned.parked&&[owned.station isEqual:@"helix"]&&simd_length([w localPositionForCraft:owned])>12);
    // fleetWorld v1 had the original ten catalogue instances. Its migration
    // must append all four outer-west dealers while preserving old placements.
    NSMutableDictionary *v1=[initialState mutableCopy];NSMutableDictionary *v1Fleet=[v1[@"fleetWorld"] mutableCopy];
    CHECK([v1Fleet[@"version"] intValue]==2);
    NSMutableDictionary *v1Locations=[v1Fleet[@"locations"] mutableCopy];
    for(NSString *sid in @[@"sluice",@"cinder",@"helix",@"freeport"]) [v1Locations removeObjectForKey:[sid stringByAppendingString:@"/outer-west"]];
    CHECK(v1Locations.count==10);v1Fleet[@"version"]=@1;v1Fleet[@"locations"]=v1Locations;v1[@"fleetWorld"]=v1Fleet;
    DWorld *migrated=[[FleetSaveWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];CHECK([migrated loadCareer:v1]);
    NSDictionary *v2=[migrated careerState][@"fleetWorld"];NSDictionary *migratedLocations=v2[@"locations"];
    CHECK([v2[@"version"] intValue]==2&&migratedLocations.count==14);
    for(NSString *sid in @[@"sluice",@"cinder",@"helix",@"freeport"]){
        NSString *instance=[sid stringByAppendingString:@"/outer-west"];
        CHECK([migratedLocations[instance][@"station"] isEqual:sid]&&[migratedLocations[instance][@"slot"] isEqual:@"outer-west"]);
    }
    CHECK([migratedLocations isEqual:initialLocations]);
    // A previous visitor on the new dealer's pad stays at the same port.
    v1Locations[kiteID]=@{@"station":@"sluice",@"slot":@"outer-west"};
    v1[@"lastDock"]=@"sluice";
    CHECK([migrated loadCareer:v1]&&[[migrated ownedCraftStation:@"kite"] isEqual:@"sluice"]);
    CHECK(![Locations(migrated)[kiteID][@"slot"] isEqual:@"outer-west"]);
    CHECK([migrated loadCareer:[migrated careerState]]);
    // A v2 save is complete by contract; silently defaulting a missing dealer
    // row would permit corrupt or stale placement state to load.
    NSMutableDictionary *bad=[v2 mutableCopy];NSMutableDictionary *badLocations=[migratedLocations mutableCopy];
    [badLocations removeObjectForKey:@"sluice/outer-west"];bad[@"locations"]=badLocations;
    DWorld *reject=[[FleetSaveWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];
    NSMutableDictionary *badState=[initialState mutableCopy];badState[@"fleetWorld"]=bad;
    CHECK(![reject loadCareer:badState]);
    printf("PASS fleetWorld v1 migration adds four outer-west dealers; v2 rejects a missing location\n");
    [NSFileManager.defaultManager removeItemAtURL:saveURL error:NULL];return 0;
}}
