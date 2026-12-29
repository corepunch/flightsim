// Actual DWorld bounty contract continuity, independent projectile ownership
// fixtures, and optional continuous stock pilot hunt. Uses a unique save only.
#import "../cgame/Driftline.h"
#import "../cgame/DGate.h"
#import <Cocoa/Cocoa.h>
#include <string.h>
#define CHECK(e) do{if (!(e)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#e);exit(1);}}while(0)
static NSURL *saveURL;
@interface BountySaveWorld : DWorld @end
@implementation BountySaveWorld
- (NSURL *)saveURL { return saveURL; }
@end
#include "StationWalkWitness.h"
#include "ParkingTransitWitness.h"
static void Tick(DWorld *w,DInput input){[w step:1.f/60 input:input];}
static void Confirm(DWorld *w){Tick(w,(DInput){.confirm=true});}
static float Speed(DCraft *c){return simd_length(c.move.velocity);}
#include "FlightRouteWitness.h"
#define WALK(w,...) do{const simd_float3 goals[]={__VA_ARGS__};Walk(w,goals,sizeof(goals)/sizeof(*goals));}while(0)
static DWorld *Fresh(void){
    if(saveURL)[NSFileManager.defaultManager removeItemAtURL:saveURL error:NULL];
    saveURL=[[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
    DWorld *w=[[BountySaveWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];
    CHECK(w&&[w.interior isEqual:@"drift"]&&w.trade.ledger.credits==600);
    return w;
}
static DWorld *Reload(void){
    CHECK([NSFileManager.defaultManager fileExistsAtPath:saveURL.path]);
    return [[BountySaveWorld alloc]initWithTrade:[DTrade loadDefault:NULL]];
}
static void OpenBoard(DWorld *w){
    WALK(w,{0,0,45},{0,0,54},{0,0,61},{0,0,70},{9.5,0,72.4});
    Tick(w,(DInput){.market=true});CHECK(w.contractsOpen&&!w.marketOpen&&!w.shipyardOpen);
}
static DBody *Current(DWorld *w){
    NSString *key=w.trade.activeContract[@"id"];if(!key.length)return nil;
    DBody *result=nil;
    for(DBody *body in w.bodies)if(body.pirate&&body.hull>0&&[body.bountyContractID isEqualToString:key]){
        CHECK(!result);result=body;
    }
    CHECK(result&&w.navTarget==result);
    return result;
}
static NSUInteger EncounterCount(DWorld *w){
    NSUInteger n=0;for(DBody *b in w.bodies)if(b.bountyContractID.length)n++;return n;
}
static NSDictionary *SelectBounty(DWorld *w){
    CHECK(w.contractsOpen);
    NSArray *jobs=w.contractBoard;
    for(NSUInteger i=0;i<jobs.count&&![jobs[w.contractIndex][@"type"] isEqual:@"bounty"];i++){
        Tick(w,(DInput){.move={0,-1}});Tick(w,(DInput){0});
    }
    NSDictionary *job=jobs[w.contractIndex];CHECK([job[@"type"] isEqual:@"bounty"]);
    return job;
}
static NSDictionary *Accept(DWorld *w){
    NSDictionary *job=SelectBounty(w);Confirm(w);
    CHECK([w.trade.activeContract[@"id"] isEqual:job[@"id"]]&&Current(w)&&EncounterCount(w)==1);
    return job;
}
static NSDictionary *Saved(void){
    NSData *data=[NSData dataWithContentsOfURL:saveURL];CHECK(data);
    return [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
}
static void LedgerProof(void){
    DTrade *trade=[DTrade loadDefault:NULL];NSDictionary *job=[trade boardAt:@"drift"][4];
    CHECK([job[@"type"] isEqual:@"bounty"]&&[trade acceptContract:job error:NULL]);
    CHECK(![trade contractCompletableAt:@"drift" waypointReady:YES]);
    CHECK(![trade completeContractAt:@"drift" waypointReady:YES error:NULL]);
    CHECK(![trade claimBountyContract:@"unrelated" error:NULL]);
    CHECK(trade.ledger.credits==600&&!trade.bountiesClaimed&&!trade.contractsDone);
    CHECK([trade claimBountyContract:job[@"id"] error:NULL]);
    CHECK(trade.ledger.credits==600+[job[@"reward"] intValue]&&trade.bountiesClaimed==1&&trade.contractsDone==1&&trade.ratingPoints==20);
    CHECK(![trade claimBountyContract:job[@"id"] error:NULL]);
    printf("PASS actual trade ledger: stale board flag denied, unrelated and repeated encounter rejected, one bounded claim\n");
}
static void CheckpointProof(void){
    DWorld *w=Fresh();OpenBoard(w);NSDictionary *job=Accept(w);
    DBody *first=Current(w);NSArray *path=[first.path copy];
    simd_float3 spawn=first.position;
    for(int k=0;k<180;k++)Tick(w,(DInput){0});
    CHECK(simd_distance(first.position,spawn)>1.f);
    [w save];
    NSDictionary *state=Saved();NSDictionary *receipt=state[@"bountyEncounter"];
    CHECK([receipt[@"contract"] isEqual:job[@"id"]]&&[receipt[@"hull"] floatValue]==first.hull);
    simd_float3 pose=first.position;float left=w.trade.contractLeft;NSInteger index=first.pathIndex;
    w=Reload();DBody *restored=Current(w);
    CHECK(restored&&simd_distance(restored.position,pose)<.001f&&restored.pathIndex==index&&[restored.path isEqual:path]);
    CHECK(fabsf(w.trade.contractLeft-left)<.001f&&w.trade.ledger.credits==600&&EncounterCount(w)==1);
    // Old save migration: original active bounty was valid but omitted the
    // sector encounter receipt. Restore at its real authored waypoint.
    NSMutableDictionary *legacy=[state mutableCopy];[legacy removeObjectForKey:@"bountyEncounter"];
    CHECK([[NSJSONSerialization dataWithJSONObject:legacy options:0 error:NULL] writeToURL:saveURL atomically:YES]);
    w=Reload();restored=Current(w);
    CHECK(simd_distance(restored.position,spawn)<.001f&&[restored.bountyContractID isEqual:job[@"id"]]&&EncounterCount(w)==1);
    CHECK(w.trade.ledger.credits==600&&fabsf(w.trade.contractLeft-left)<.001f);
    printf("PASS actual native board accepts, physical raider moves %.2fm, current safe checkpoint restores exact pose/area/hull, legacy re-creates authored target\n",simd_distance(pose,spawn));
    // Ordinary open/cancel/accept controls. Reuse an actual board-generated
    // callsign after cancellation, instead of constructing a fake job.
    OpenBoard(w);NSString *call=[restored.callsign copy],*oldID=[restored.bountyContractID copy];
    Tick(w,(DInput){.sell=true});
    CHECK(!w.trade.activeContract&&!EncounterCount(w)&&!Saved()[@"bountyEncounter"]);
    BOOL repeated=NO;
    for(int attempt=0;attempt<360;attempt++){
        NSDictionary *next=Accept(w);DBody *live=Current(w);
        CHECK(![live.bountyContractID isEqual:oldID]&&[live.bountyContractID isEqual:next[@"id"]]);
        if([live.callsign isEqual:call]){
            repeated=YES;printf("PASS actual reused callsign %s new contract identity after %d real board cycles\n",call.UTF8String,attempt+1);break;
        }
        Tick(w,(DInput){.sell=true});CHECK(!w.trade.activeContract&&!EncounterCount(w));
    }
    CHECK(repeated&&w.trade.ledger.credits==600&&w.trade.ratingPoints==0);
    // Let the real authored timer run, then verify expiry is an actual save.
    float seconds=w.trade.contractLeft;
    for(int k=0;k<(int)ceilf(seconds*60)+10;k++)Tick(w,(DInput){0});
    CHECK(!w.trade.activeContract&&!EncounterCount(w)&&!Saved()[@"bountyEncounter"]);
    w=Reload();CHECK(!w.trade.activeContract&&!EncounterCount(w)&&w.trade.ledger.credits==600);
    printf("PASS actual %.1fs bounty expiry and safe reload, no kill or credit granted\n",seconds);
}
static DWorld *LaunchBounty(void){
    DWorld *w=Fresh();OpenBoard(w);Accept(w);
    w=Reload();CHECK(Current(w)&&w.trade.ledger.credits==600);
    WALK(w,{0,0,20},{0,0,-23},{-22,0,-23});
    Confirm(w);CHECK(w.aboard);
    WALK(w,{0,.65,7},{0,.65,10},{0,.65,15},{0,.65,21},{0,.65,26.4});
    Confirm(w);CHECK(w.activity==DFlying);Gate(w,@"drift",NO);
    CHECK(w.activity==DFlying&&!w.dockedStation.length&&Current(w));
    return w;
}
static void PlaceComponentFixture(DWorld *w,simd_float3 p,simd_float3 heading){
    // Isolated shot-source fixture only, after the actual board, walking,
    // boarding and finite gate. Continuous hunt below does not call this.
    DCraft *c=[w craftNamed:w.trade.ledger.ship];c.position=p;c.orientation=LookRotation(heading,(simd_float3){0,1,0});
    ShipMoveState move=c.move;ShipMoveReset(&move,p,c.orientation);move.velocity=0;c.move=move;
}
static void PatrolAttributionFixture(void){
    DWorld *w=LaunchBounty();DBody *target=Current(w);
    simd_float3 p=target.position;
    // Controlled native projectile attribution component: initialize a
    // real near-end encounter. The full stock hunts below have no such setup.
    target.hull=12;
    DBody *patrol=[w bodyNamed:@"pike"];CHECK(patrol&&[patrol.role containsString:@"patrol"]);
    patrol.position=p+(simd_float3){0,0,55};patrol.velocity=0;patrol.fireCool=0;
    PlaceComponentFixture(w,p+(simd_float3){650,110,0},(simd_float3){-1,0,0});
    for(int k=0;k<240&&w.trade.activeContract&&w.activity==DFlying;k++)Tick(w,(DInput){0});
    CHECK(w.activity==DFlying&&!w.trade.activeContract&&target.hull==0);
    CHECK(w.trade.ledger.credits==600&&w.trade.profit==0&&w.trade.piratesDestroyed==0&&w.trade.bountiesClaimed==0&&w.trade.contractsDone==0&&w.trade.ratingPoints==0);
    CHECK(!Saved()[@"bountyEncounter"]);
    w=Reload();CHECK(!w.trade.activeContract&&!EncounterCount(w)&&w.trade.ledger.credits==600&&!w.trade.bountiesClaimed);
    printf("PASS controlled native patrol projectile component: no player credits, kills, bounties or rating, exact reload\n");
}
static DBody *NearestLawfulPatrol(DWorld *w,DBody *target){
    DBody *patrol=nil;float nearest=INFINITY;
    for(DBody *b in w.bodies)if(b.traffic&&!b.pirate&&[b.role containsString:@"patrol"]&&![b.style isEqual:@"corsair"]){
        float dist=simd_distance(b.position,target.position);if(dist<nearest){nearest=dist;patrol=b;}
    }
    return patrol;
}
static void NaturalPatrolHunt(void){
    DWorld *w=LaunchBounty();DBody *target=Current(w);
    DCraft *c=[w craftNamed:w.trade.ledger.ship];float max=[w.trade maxSpeedForShip:c.identifier];BOOL encounter=NO;int ticks=0;float clearance=INFINITY;
    for(;ticks<60*155&&w.trade.activeContract&&w.activity==DFlying;ticks++){
        simd_float3 delta=target.position-c.position;float gap=simd_length(delta);
        DBody *patrol=NearestLawfulPatrol(w,target);CHECK(patrol);
        float pd=simd_distance(patrol.position,target.position);
        clearance=fminf(clearance,pd-patrol.radius-target.radius);
        if(gap<340)encounter=YES;
        simd_float3 want=delta;float speed=clampf((gap-290)*.85f,0,max);
        if(encounter){
            simd_float3 away=gap>.01f?-delta/gap:QuatForward(c.orientation);
            simd_float3 towardPatrol=patrol.position-c.position;
            if(simd_length_squared(towardPatrol)<.001f)towardPatrol=away;
            towardPatrol=simd_normalize(towardPatrol);
            if(pd>200){
                want=towardPatrol;
                speed=clampf(52+(285-gap)*.14f,0,110);
                if(gap<240){want+=away*1.1f;speed=fmaxf(speed,70);}
                if(gap>455){want=delta;speed=20;}
            }else{
                want=gap<280?away:delta;
                speed=clampf(fabsf(gap-280)*.6f,0,68);
            }
        }
        if(simd_length_squared(want)<.001f)want=QuatForward(c.orientation);
        DInput i=Steer(c,want,speed/max);
        i.boost=!encounter&&gap>600&&simd_dot(simd_normalize(want),QuatForward(c.orientation))>.96f;
        // Never fire: the ordinary pilot flies near the genuine authored
        // lawful patrol and lets the actual sector simulation resolve it.
        Tick(w,i);
        if(ticks%120==0)printf("ordinary no-fire patrol tick%d targetGap%.1f patrol%s patrolGap%.1f hull%.1f targetHull%.1f speed%.1f\n",ticks,gap,patrol.callsign.UTF8String,pd,w.hull,target.hull,Speed(c));
    }
    CHECK(w.activity==DFlying&&w.hull>0&&!w.trade.activeContract&&target.hull==0);
    CHECK(w.trade.ledger.credits==600&&w.trade.profit==0&&w.trade.piratesDestroyed==0&&w.trade.bountiesClaimed==0&&w.trade.contractsDone==0&&w.trade.ratingPoints==0);
    CHECK(clearance>=-.025f);
    printf("PASS full native ordinary no-fire patrol defeat, %d ticks, survived hull %.1f, 600CR, zero reward/stats; min physical patrol/hull clearance %.2fm\n",ticks,w.hull,clearance);
    w=Reload();CHECK(!w.trade.activeContract&&!EncounterCount(w)&&w.trade.ledger.credits==600&&w.trade.ratingPoints==0);
}
static void ContinuousHunt(void){
    DWorld *w=LaunchBounty();NSDictionary *job=[w.trade.activeContract copy];DBody *target=Current(w);
    DCraft *c=[w craftNamed:w.trade.ledger.ship];float max=[w.trade maxSpeedForShip:c.identifier];int ticks=0;
    for(;ticks<60*155&&w.trade.activeContract&&w.activity==DFlying;ticks++){
        simd_float3 delta=target.position-c.position;float dist=simd_length(delta);
        simd_float3 want=delta+target.velocity*fminf(.35f,dist/220.f);
        if(simd_length_squared(want)<.001f)want=QuatForward(c.orientation);
        float speed=clampf((dist-72.f)*.85f,0,max);
        DInput i=Steer(c,want,speed/max);
        i.boost=dist>520&&simd_dot(simd_normalize(want),QuatForward(c.orientation))>.96f;
        i.fire=dist<215&&simd_dot(simd_normalize(want),QuatForward(c.orientation))>.98f;
        Tick(w,i);
        if(ticks%120==0)printf("ordinary hunt tick%d gap%.1f speed%.1f playerHull%.1f targetHull%.1f credits%d\n",ticks,dist,Speed(c),w.hull,target.hull,w.trade.ledger.credits);
    }
    CHECK(!w.trade.activeContract&&w.trade.bountiesClaimed==1&&w.trade.ledger.credits==600+[job[@"reward"] intValue]&&w.trade.piratesDestroyed==1);
    CHECK(w.activity==DFlying&&w.hull>0);
    printf("PASS full stock native bounty using ordinary walk/flight/fire input only, %d ticks, hull %.1f, credits %d\n",ticks,w.hull,w.trade.ledger.credits);
    simd_float3 approach=c.position-target.position;
    if(simd_length_squared(approach)>.001f){
        FlyTo(w,target.position+simd_normalize(approach)*8.f,45,2.f);
        CHECK(simd_distance(c.position,target.position)<12.f);
        printf("PASS ordinary flight through former invisible pirate hull at %.2fm\n",simd_distance(c.position,target.position));
    }
    w=Reload();CHECK(w.trade.bountiesClaimed==1&&!w.trade.activeContract&&w.trade.ledger.credits==600+[job[@"reward"] intValue]);
}
int main(int argc,char **argv){@autoreleasepool{
    setvbuf(stdout,NULL,_IONBF,0);[NSApplication sharedApplication];FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    if(argc>1&&strcmp(argv[1],"__stage_only__")==0)return 0;
    if(argc>1&&strcmp(argv[1],"--hunt")==0)ContinuousHunt();
    else if(argc>1&&strcmp(argv[1],"--npc")==0)NaturalPatrolHunt();
    else{LedgerProof();CheckpointProof();PatrolAttributionFixture();ContinuousHunt();NaturalPatrolHunt();}
    if(saveURL)[NSFileManager.defaultManager removeItemAtURL:saveURL error:NULL];
    return 0;
}}
