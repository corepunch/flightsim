#import "../cgame/Harbor.h"
#import <Metal/Metal.h>
#import "../cgame/HDelivery.h"
@interface HDeliveryService (ReadOnlyFreightWitness)
- (NSDictionary *)reviewStateIn:(id<HCity>)city traffic:(NSArray<HCar *> *)cars people:(NSArray<HPerson *> *)people player:(HPerson *)player;
@end
#define Check(x) NSCAssert((x),@"DeliveryNaturalReview: %s",#x)
// Read-only observation of the normal crowd/fleet. The observer
// moves only the player to an existing public footway, never a service
// role, an actor, a trip, a gate, or a route's start index or speed.
int main(int argc,char **argv){@autoreleasepool {
    if(argc!=2||!MTLCreateSystemDefaultDevice())return 2;
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];NSError *error=nil;
    HWorld *world=[[HWorld alloc]initWithDirectory:map content:nil error:&error];Check(world&&world.ambientPopulationEnabled);world.checkpointingEnabled=NO;
    simd_float2 stance=(simd_float2){-42.701f,916.5f};
    Check(![world.city blocks:stance radius:.38f altitude:[world.city surface:stance from:nil] travelHeight:nil]);
    [world.player enter:HActivityOnFoot vehicle:nil at:stance];
    NSDictionary *r=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:[map URLByAppendingPathComponent:@"routes.json"]] options:0 error:NULL][@"yardService"];Check(r);
    NSInteger source=[r[@"sourceFlow"] integerValue],begin=[r[@"sourceBegin"] integerValue],rejoin=[r[@"sourceRejoin"] integerValue];
    NSArray<NSNumber *> *checks=r[@"checkpoints"];simd_float2 apron;Check(HPoint(r[@"points"][[checks[3] unsignedIntegerValue]],&apron));
    NSMutableSet *roles=[NSMutableSet set],*sourceRoles=[NSMutableSet set];HCar *owner=nil;HVehicleOccupant *driver=nil;NSUInteger count=0;
    float dwell=0,stopped=0,nearest=INFINITY,stepMax=0;simd_float2 previous={0};BOOL hadPrevious=NO;
    for(int tick=0;tick<30*600;tick++)@autoreleasepool{
        [world tick:(HarborInput){0} dt:1.f/30 aspect:16.f/9];
        for(HCar *car in world.cars){
            if(car.industrialDelivery){[roles addObject:car.identifier];if(car.flow.integerValue==source&&car.flow){[sourceRoles addObject:car.identifier];if(car.patrol.next>=begin-15&&car.patrol.next<=begin+15)++count;}}
            if(car.patrol.serviceSourceFlow){Check(car.civilianDriver&&car.industrialDelivery&&[car.model.identifier isEqual:r[@"model"]]);if(!owner){owner=car;driver=car.civilianDriver;printf("NATURAL acquired %s existing role at %.2fs; source %ld\n",car.identifier.UTF8String,world.elapsed,(long)source);}Check(owner==car&&car.civilianDriver==driver);}
        }
        if(owner){
            Check([world.cars containsObject:owner]&&owner.civilianDriver==driver&&!owner.damage);
            if(hadPrevious){float step=simd_distance(previous,owner.position);stepMax=fmaxf(stepMax,step);Check(step<.85f);}
            previous=owner.position;hadPrevious=YES;simd_float2 rear=owner.position-HForward(owner.yaw)*owner.model.rearOffset;
            float dist=simd_distance(rear,apron);nearest=fminf(nearest,dist);
            if(dist<.25f&&fabsf(owner.speed)<.13f){stopped+=1.f/30;dwell=fmaxf(dwell,stopped);}else stopped=0;
            if(!owner.patrol.serviceSourceFlow){Check(owner.flow&&owner.flow.integerValue==source&&owner.patrol.next>=rejoin+1&&fabsf(owner.speed)>.1f&&dwell>=9.9f);
                printf("PASS physical natural visit: %s same original driver, %.2fs stopped at actual apron, moved to public flow %ld index %ld at %.2fs; max step %.3f.\n",owner.identifier.UTF8String,dwell,(long)source,(long)owner.patrol.next,world.elapsed,stepMax);return 0;}
        }
        if(owner&&tick%(30*15)==0){
            HDeliveryService *svc=[world valueForKey:@"delivery"];NSDictionary *diag=[svc reviewStateIn:world.city traffic:world.cars people:world.npcs player:world.player];
            NSData *json=[NSJSONSerialization dataWithJSONObject:diag options:NSJSONWritingSortedKeys error:NULL];Check(json);printf("FREIGHT BLOCKERS %.2fs %s\n",world.elapsed,[[NSString alloc]initWithData:json encoding:NSUTF8StringEncoding].UTF8String);fflush(stdout);
        }
        if(tick%(30*60)==0){printf("NATURAL %.0fs roles %lu original-source roles %lu source-window samples %lu owner %s apron min %.3f dwell %.2f\n",world.elapsed,(unsigned long)roles.count,(unsigned long)sourceRoles.count,(unsigned long)count,owner?owner.identifier.UTF8String:"none",nearest,dwell);fflush(stdout);}
    }
    fprintf(stderr,"OPEN: no completed normal private-yard service; actual eligible %lu source %lu approach samples %lu acquired %s dwell %.2fs apron min %.3f.\n",(unsigned long)roles.count,(unsigned long)sourceRoles.count,(unsigned long)count,owner?owner.identifier.UTF8String:"none",dwell,nearest);return 2;
}}
