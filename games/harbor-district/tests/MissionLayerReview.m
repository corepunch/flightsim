#import "Checks.h"
#import <Metal/Metal.h>

static NSData *Pack(NSDictionary *step) {
    return [NSJSONSerialization dataWithJSONObject:@[@{@"id":@"layer-review",@"title":@"Layer Review",@"steps":@[step]}] options:0 error:nil];
}
static NSDictionary *Arrival(simd_float2 p,NSNumber *elevation) {
    NSMutableDictionary *step=[@{@"kind":@"arrive",@"objective":@"Stop",@"zone":@[@(p.x),@(p.y)],@"radius":@7,@"requireVehicle":@YES,@"stop":@YES} mutableCopy];
    if(elevation){step[@"layer"]=@"deck";step[@"elevation"]=elevation;step[@"heightTolerance"]=@1.25;}
    return step;
}
static HCar *StartCar(HWorld *world,simd_float2 point,float level) {
    HCar *car=[[HCar alloc]initWithID:@"layer-review-car" position:point yaw:0 style:0 model:[HCarModel sedan]];
    car.travelHeight=@(level);world.cars=@[car];
    [[world valueForKey:@"persistent"] addObject:car.identifier];
    [world.player enter:HActivityDriving vehicle:car.identifier at:point];world.cameraYaw=0;
    [world setValue:@(level) forKey:@"travelHeight"];
    return car;
}
static void Advance(HWorld *world,HarborInput input){[world tick:input dt:1.f/30 aspect:16.f/9];}
static HPerson *Named(HWorld *world,NSString *name){for(HPerson *p in world.npcs)if([p.identifier isEqual:name])return p;return nil;}
static void Reject(HWorld *world,NSDictionary *step,NSString *reason) {
    NSError *error=nil;NSInteger before=world.missions.definitions.count;
    HCheck(![world installQuestPack:Pack(step) error:&error]&&[error.localizedDescription containsString:reason]);
    HCheck(world.missions.definitions.count==before);
}
static void ArrivalCase(simd_float2 point,float ground,float deck,BOOL deckQuest,BOOL deckPlayer) {
    HWorld *world=HTestWorld();NSNumber *elevation=deckQuest?@(deck):nil;
    HCheck([world installQuestPack:Pack(Arrival(point,elevation)) error:nil]);
    HCheck(fabsf(world.targetZoneLevel-(deckQuest?deck:ground))<.03f);
    HCheck(fabsf([world heightForVisibleTarget:point]-world.targetZoneLevel)<.03f);
    HCheck(world.targets.count==1&&world.missions.missionIndex==0);
    HCar *car=StartCar(world,point,deckPlayer?deck:ground);world.npcs=@[];
    if(deckQuest!=deckPlayer){
        HCheck([world.city respondsToSelector:@selector(navigation)]&&world.city.navigation);
        HNavigationRoute *route=[world.city.navigation routeFrom:(simd_float3){point.x,deckPlayer?deck:ground,point.y} yaw:nil
            to:(simd_float3){point.x,world.targetZoneLevel,point.y} allowOtherDestinationLevel:NO];
        HCheck(route&&route.metres>600&&route.points.length>=2*sizeof(simd_float3));
        const simd_float3 *path=route.points.bytes;HCheck(fabsf(path[route.points.length/sizeof(*path)-1].y-world.targetZoneLevel)<.5f);
        printf("same-XZ wrong-layer route %.1fm, expected physical destination %.2fm\n",route.metres,world.targetZoneLevel);
    }
    // Each case starts on its own physical floor, before any mission tick.
    // The actual contact and stop event, not a direct log call, decide it.
    Advance(world,(HarborInput){0});HCheck(world.currentCar==car);
    HCheck(fabsf(world.playerBase-(deckPlayer?deck:ground))<.10f);
    HCheck(world.missions.missionIndex==(deckQuest==deckPlayer?1:0));
    printf("%s arrival at actual %s floor %.2fm → %s\n",deckQuest?"deck":"ground",deckPlayer?"deck":"ground",world.playerBase,
           world.missions.missionIndex?"completed":"rejected");
}
static void ActorCase(simd_float2 point,float ground,float deck,BOOL board,BOOL onDeck) {
    HWorld *world=HTestWorld();NSString *actorID=@"walker-125";
    NSMutableDictionary *step=[@{@"kind":board?@"board":@"talk",@"objective":@"Contact",@"target":actorID} mutableCopy];
    if(!board)step[@"place"]=@[@(point.x),@(point.y)];
    HCheck([world installQuestPack:Pack(step) error:nil]);
    HPerson *person=Named(world,actorID);HCheck(person);
    person.patrol=nil;person.agenda=nil;[person enter:HActivityOnFoot vehicle:nil at:point];world.npcs=@[person];
    if(board)StartCar(world,point,onDeck?deck:ground);
    else {
        world.cars=@[];world.player.position=point+(simd_float2){0,1.3f};
        float level=[world.city surface:world.player.position from:@(onDeck?deck:ground)];
        [world setValue:@(level) forKey:@"travelHeight"];
    }
    Advance(world,(HarborInput){.interact=!board});
    HCheck(world.missions.missionIndex==(onDeck?0:1));
    if(board)HCheck(person.activity==(onDeck?HActivityOnFoot:HActivityRiding));
    printf("%s from %s floor → %s\n",board?"board":"talk",onDeck?"tunnel":"street",world.missions.missionIndex?"completed":"rejected");
}
static void Slope(void) {
    simd_float2 point={-788.1,-900.94},nearby=point+(simd_float2){0,5};
    HWorld *world=HTestWorld();HCheck([world installQuestPack:Pack(Arrival(point,nil)) error:nil]);
    NSNumber *level=[world.city groundSurfaceAt:nearby];HCheck(level&&fabsf(level.floatValue-world.targetZoneLevel)>.1);
    StartCar(world,nearby,level.floatValue);world.npcs=@[];Advance(world,(HarborInput){0});HCheck(world.missions.missionIndex==1);
    puts("PASS: default ground arrival matches actual local slope, not a fixed flat Y radius.");
}
static void RealLayers(void) {
    HWorld *world=HTestWorld();simd_float2 crossing={-120,-968};
    NSNumber *ground=[world.city groundSurfaceAt:crossing],*deck=[world.city deckSurfaceAt:crossing elevation:15.02 tolerance:.5];
    HCheck(ground&&deck&&ground.floatValue-deck.floatValue>10);
    printf("Summit / North Ridge same XZ %.1f %.1f, ground %.2f tunnel %.2f\n",crossing.x,crossing.y,ground.floatValue,deck.floatValue);
    Reject(world,Arrival(crossing,ground),@"specified deck elevation");
    simd_float2 bridge={918,-700};
    HCheck(![world.city groundSurfaceAt:bridge]&&[world.city deckSurfaceAt:bridge elevation:10.5 tolerance:.5]);
    Reject(world,Arrival(bridge,nil),@"outside playable ground");
    simd_float2 cut={-650,-972};
    HCheck(![world.city groundSurfaceAt:cut]&&[world.city deckSurfaceAt:cut elevation:17.8 tolerance:2]);
    Reject(world,Arrival(cut,nil),@"outside playable ground");
    for(int q=0;q<2;q++)for(int p=0;p<2;p++)@autoreleasepool{ArrivalCase(crossing,ground.floatValue,deck.floatValue,q,p);}
    for(int q=0;q<2;q++)for(int p=0;p<2;p++)@autoreleasepool{ActorCase(crossing,ground.floatValue,deck.floatValue,q,p);}
    Slope();
}
static NSArray *Decode(NSString *json){return HDecodeMissions([json dataUsingEncoding:NSUTF8StringEncoding],[NSSet setWithArray:@[@"person",@"ward",@"pike"]],[NSSet setWithObject:@"car"],NO,nil);}
static NSArray *One(NSString *step){return Decode([NSString stringWithFormat:@"[{\"id\":\"one\",\"title\":\"Test\",\"steps\":[%@]}]",step]);}
static void Validate(void){
    HCheck(One(@"{\"kind\":\"arrive\",\"objective\":\"Stop\",\"zone\":[1,2]}"));
    HCheck(One(@"{\"kind\":\"arrive\",\"objective\":\"Stop\",\"zone\":[1,2],\"layer\":\"ground\"}"));
    HCheck(One(@"{\"kind\":\"arrive\",\"objective\":\"Stop\",\"zone\":[1,2],\"layer\":\"deck\",\"elevation\":15.02,\"heightTolerance\":1.5}"));
    for(NSString *bad in @[@",\"layer\":\"deck\"",@",\"layer\":\"bridge\",\"elevation\":15",@",\"elevation\":15",@",\"layer\":\"ground\",\"elevation\":15",@",\"layer\":\"deck\",\"elevation\":-1",@",\"layer\":\"deck\",\"elevation\":15,\"heightTolerance\":3",@",\"layer\":\"deck\",\"elevation\":15,\"heightTolerance\":0",@",\"layer\":\"deck\",\"elevation\":15,\"dropOnComplete\":\"person\""]){
        HCheck(!One([NSString stringWithFormat:@"{\"kind\":\"arrive\",\"objective\":\"Stop\",\"zone\":[1,2]%@}",bad]));
    }
    HCheck(!One(@"{\"kind\":\"talk\",\"objective\":\"Talk\",\"target\":\"person\",\"place\":[1,2],\"layer\":\"deck\",\"elevation\":15}"));
    HCheck(!One(@"{\"kind\":\"exchange\",\"objective\":\"Photo\",\"zone\":[1,2],\"layer\":\"deck\",\"elevation\":15}"));
    HCheck(!One(@"{\"kind\":\"talk\",\"objective\":\"Talk\",\"options\":[{\"target\":\"person\",\"text\":\"a\",\"layer\":\"ground\"},{\"target\":\"ward\",\"text\":\"b\"}]}"));
    puts("PASS: strict grounded/deck schema; reject missing/invalid layer, tolerance, staged deck actors and unsupported fields.");
}
static void Contact(void){
    NSArray *rows=One(@"{\"kind\":\"arrive\",\"objective\":\"Stop\",\"zone\":[0,0],\"layer\":\"deck\",\"elevation\":15,\"requireVehicle\":true,\"stop\":true}");
    HMissionLog *log=[[HMissionLog alloc]initWithDefinitions:rows];
    __block HQuestLayer actual=HQuestGround;__block NSInteger calls=0;
    HQuestContact contact=^BOOL(NSDictionary *zone){calls++;HQuestSurface surface;HCheck(HQuestSurfaceDecode(zone,&surface));return surface.layer==actual;};
    HCheck(![log record:@"arrive" actor:@"car" position:(simd_float2){20,0} driving:YES speed:0 actors:nil time:1 permitsZone:contact]);
    HCheck(![log record:@"arrive" actor:@"car" position:0 driving:YES speed:3 actors:nil time:1 permitsZone:contact]);HCheck(calls==0);
    HCheck(![log record:@"arrive" actor:@"car" position:0 driving:YES speed:0 actors:nil time:1 permitsZone:contact]&&calls==1&&log.missionIndex==0);
    actual=HQuestDeck;HCheck([log record:@"arrive" actor:@"car" position:0 driving:YES speed:0 actors:nil time:2 permitsZone:contact]&&log.missionIndex==1);
    puts("PASS: wrong physical layer cannot advance; validate contact only after planar conditions.");
}
static void OptionsAndLoad(void){
    NSArray *rows=Decode(@"[{\"id\":\"choice\",\"title\":\"Choice\",\"steps\":[{\"kind\":\"arrive\",\"objective\":\"Choose\",\"radius\":6,\"options\":[{\"zone\":[0,0],\"text\":\"Deck\",\"layer\":\"deck\",\"elevation\":15},{\"zone\":[1,0],\"text\":\"Ground\"}]}]},"
       "{\"id\":\"delivery\",\"title\":\"Delivery\",\"timeLimit\":60,\"steps\":[{\"kind\":\"load\",\"objective\":\"Load\",\"radius\":6},{\"kind\":\"arrive\",\"objective\":\"Deliver\",\"radius\":6,\"minimum\":1,\"bonus\":\"Finish\",\"ending\":\"Done\",\"options\":[{\"zone\":[50,0],\"name\":\"A\",\"text\":\"Deck delivery\",\"layer\":\"deck\",\"elevation\":15},{\"zone\":[51,0],\"name\":\"B\",\"text\":\"Ground delivery\"}]}]}]");
    HCheck(rows.count==2);
    __block HQuestLayer actual=HQuestGround;
    HQuestContact check=^BOOL(NSDictionary *zone){HQuestSurface s;HCheck(HQuestSurfaceDecode(zone,&s));return s.layer==actual;};
    HMissionLog *log=[[HMissionLog alloc]initWithDefinitions:rows];
    HCheck([log record:@"arrive" actor:@"car" position:0 driving:YES speed:0 actors:nil time:1 permitsZone:check]);
    HCheck([log.press[@"text"] isEqual:@"Ground"]&&log.missionIndex==1);
    actual=HQuestDeck;
    HCheck(![log record:@"load" actor:@"car" position:0 driving:YES speed:0 actors:nil time:2 permitsZone:check]&&log.stepIndex==0);
    actual=HQuestGround;
    HCheck([log record:@"load" actor:@"car" position:0 driving:YES speed:0 actors:nil time:3 permitsZone:check]&&log.stepIndex==1);
    HCheck([log record:@"arrive" actor:@"car" position:(simd_float2){50,0} driving:YES speed:0 actors:nil time:4 permitsZone:check]);
    HCheck(log.canFinish&&[[log.pending firstObject][@"text"] isEqual:@"Deck delivery"]);
    actual=HQuestDeck;
    HCheck([log record:@"arrive" actor:@"car" position:(simd_float2){50,0} driving:YES speed:0 actors:nil time:5 permitsZone:check]);
    HCheck(log.fullDelivery);
    puts("PASS: overlapping planar alternatives, inherited press/load layer, delivery visit and completion honor physical contact.");
}

static void MarkerHeight(BOOL deckQuest) {
    HWorld *world=HTestWorld();simd_float2 point={-120,-968};
    NSNumber *deck=deckQuest?[world.city deckSurfaceAt:point elevation:15.02 tolerance:.5]:nil;
    HCheck([world installQuestPack:Pack(Arrival(point,deck)) error:nil]);
    HRenderer *renderer=HTestRenderer(world);
    [renderer updateWorld:world dt:0 viewport:CGSizeMake(1280,720)];
    // Inspect the actual guidance node consumed by SceneKit. This is a
    // renderer integration assertion, not a second illustrative marker.
    SCNNode *zone=[[renderer valueForKey:@"guidance"] valueForKey:@"zone"];
    HCheck(zone&&!zone.hidden&&fabsf(zone.simdPosition.y-(world.targetZoneLevel+.075f))<.02f);
    printf("PASS: native %s world ring at %.3fm actual surface + fixed 7.5cm offset.\n",deckQuest?"deck":"ground",zone.simdPosition.y);
}
int main(int argc,const char *argv[]){@autoreleasepool{
    HCheck(MTLCreateSystemDefaultDevice());
    Validate();Contact();OptionsAndLoad();RealLayers();
    if(argc>1&&strcmp(argv[1],"--markers")==0){MarkerHeight(NO);MarkerHeight(YES);}
}return 0;}
