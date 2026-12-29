// Native real normal-input conversation and interaction-priority regression.
// No intermediate actor or player pose override. Both sides of the actual
// scanner partition are reached using the compiled Drift walking floor.
#import "../cgame/Driftline.h"
#import "Shared.h"
#import "Common.h"
#import "World.h"
#import <Cocoa/Cocoa.h>

#define CHECK(e) do{if(!(e)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#e);exit(1);}}while(0)
@interface DWorld (CrewTalkFixture)
- (DPerson *)nearestTalker;
- (BOOL)clearCrewConversation:(DPerson *)person;
@end
@interface CrewTalkWorld : DWorld @end
@implementation CrewTalkWorld
- (NSURL *)saveURL {static NSURL *u;static dispatch_once_t once;dispatch_once(&once,^{u=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];});return u;}
@end
#include "StationWalkWitness.h"
#define WALK(w,...) do{const simd_float3 goals[]={__VA_ARGS__};Walk(w,goals,sizeof(goals)/sizeof(*goals));}while(0)
static DPerson *Actor(DWorld *w,NSString *id) {
    for(DPerson *p in w.crew)if([p.identifier isEqual:[@"drift-duty-" stringByAppendingString:id]])return p;
    return nil;
}
static void Aim(DWorld *w,simd_float3 point) {
    simd_float3 d=point-w.player.position;float yaw=atan2f(d.x,d.z),angle=atan2f(sinf(yaw-w.lookYaw),cosf(yaw-w.lookYaw));
    [w step:1.f/60 input:(DInput){.lookDelta={angle,0}}];
}
static void Talk(DWorld *w,DHUD *hud,NSString *id,NSString *task) {
    DPerson *npc=Actor(w,id);CHECK(npc&&[npc.dutyTask isEqual:task]);
    Aim(w,npc.position);CHECK([w nearestTalker]==npc&&[w clearCrewConversation:npc]&&[w.prompt isEqual:@"driftline.prompt.crew"]);
    int credits=w.trade.ledger.credits,heat=w.trade.heat,profit=w.trade.profit;NSString *ship=w.trade.ledger.ship;
    [w step:1.f/60 input:(DInput){.confirm=true}];
    NSString *expected=L10n([@"driftline.duty." stringByAppendingString:task]);
    CHECK(expected.length&&[w.dialogue isEqual:expected]&&w.dialogueAge>0&&!w.marketOpen&&!w.shipyardOpen&&!w.contractsOpen&&!w.aboard);
    CHECK(credits==w.trade.ledger.credits&&heat==w.trade.heat&&profit==w.trade.profit&&[ship isEqual:w.trade.ledger.ship]);
    for(int compact=0;compact<2;compact++){
        hud.size=compact?CGSizeMake(844,390):CGSizeMake(1280,720);[hud refresh];
        SKLabelNode *toast=[hud valueForKey:@"toast"];CHECK([toast.text isEqual:expected]&&toast.alpha>.5&&CGRectContainsRect(CGRectMake(0,0,hud.size.width,hud.size.height),toast.frame));
    }
    printf("ACTUAL normal player talk %s (%s), range %.2fm, localized HUD: %s\n",id.UTF8String,task.UTF8String,simd_distance(w.player.position,npc.position),expected.UTF8String);
}
int main(void){@autoreleasepool{
    setvbuf(stdout,NULL,_IONBF,0);[NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    DWorld *w=[[CrewTalkWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];CHECK(w&&[w.interior isEqual:@"drift"]&&w.crew.count==16&&w.trade.ledger.credits==600);
    DHUD *hud=[[DHUD alloc]initWithWorld:w];
    WALK(w,{-6.9,0,38},{-6.9,0,35});Talk(w,hud,@"berth-chief",@"berth-supervision");
    WALK(w,{-6.9,0,44.5});Talk(w,hud,@"passenger-west",@"departure-wait");
    WALK(w,{-6.9,0,38},{0,0,38},{0,0,54},{1.05,0,56.2});Talk(w,hud,@"scanner-watch",@"customs-watch");
    // Actual metal partition is between player and scanner watch on its
    // opposite side, although the actor is still within the nominal 2.2m.
    WALK(w,{1.05,0,54},{4.7,0,54},{4.7,0,56.2});
    DPerson *watch=Actor(w,@"scanner-watch");CHECK(watch&&simd_distance(w.player.position,watch.position)<2.2f);
    Aim(w,watch.position);CHECK(![w clearCrewConversation:watch]&&[w nearestTalker]!=watch);
    for(int i=0;i<240;i++)[w step:1.f/60 input:(DInput){0}];
    CHECK(!w.dialogue.length);
    [w step:1.f/60 input:(DInput){.confirm=true}];
    CHECK(!w.dialogue.length&&!w.marketOpen&&!w.contractsOpen&&!w.shipyardOpen);
    printf("PASS real scanner wall blocks same nearby actor through partition at %.2fm; no conversation/modal\n",simd_distance(w.player.position,watch.position));
    WALK(w,{4.7,0,54},{0,0,54},{0,0,61},{0,0,75.2},{-.45,0,76.1});
    DPerson *market=Actor(w,@"market-clerk");CHECK(market&&simd_distance(w.player.position,market.position)<2.2f);
    Aim(w,market.position);
    // Even when facing a worker close enough to talk, actual service is the
    // more important interaction here. Confirm enters the real market.
    CHECK([w nearestTalker]==market&&[w.prompt isEqual:@"driftline.prompt.terminal"]);
    [w step:1.f/60 input:(DInput){.confirm=true}];
    CHECK(w.marketOpen&&!w.contractsOpen&&!w.shipyardOpen&&w.trade.ledger.credits==600);
    printf("PASS actual market terminal wins over nearby faced clerk, stock credits and ownership unchanged\n");
    return 0;
}}
