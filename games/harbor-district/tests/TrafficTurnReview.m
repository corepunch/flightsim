// Actual natural queue witness. No cars inserted, teleported, accelerated,
// assigned a route, or given an input. Fixed observer from genuine PWN.
#import "../cgame/Harbor.h"
#import <Metal/Metal.h>
#define Require(a) NSCAssert((a),@"TrafficTurnReview: %s",#a)
static BOOL Local(simd_float2 p){return p.x>-130&&p.x<-103&&p.y>-394&&p.y<-350;}
static float CrossTrack(HCar *car){
    HPatrol *path=car.patrol;if(!path||path.route.count<2)return INFINITY;
    simd_float2 rear=car.position-HForward(car.yaw)*car.model.rearOffset;float nearest=INFINITY;
    NSInteger lo=MAX(1,path.next-15),hi=MIN((NSInteger)path.route.count-1,path.next+15);
    for(NSInteger j=lo;j<=hi;++j){simd_float2 a=HVec(path.route[j-1]),b=HVec(path.route[j]),d=b-a;float l=simd_length_squared(d);if(l<.000001f)continue;
        nearest=fminf(nearest,simd_distance(rear,a+d*HClamp(simd_dot(rear-a,d)/l,0,1)));}
    return nearest;
}
static BOOL Flow(HCar *car,NSInteger n){return car.flow&&car.flow.integerValue==n;}
@interface TurnActor : NSObject
@property(nonatomic,copy) NSString *identifier,*driver;
@property(nonatomic) NSInteger flow;
@property(nonatomic) BOOL seen,wasLocal,exitSeen;
@property(nonatomic) simd_float2 previous;
@property(nonatomic) float travelled,peakError,first,last;
@property(nonatomic) NSUInteger samples,moving;
@end
@implementation TurnActor
@end
static void Observe(TurnActor *a,HCar *car,float t){
    BOOL local=car&&Flow(car,a.flow)&&Local(car.position);
    if(local){float err=CrossTrack(car);if(!a.seen){a.first=t;a.seen=YES;}
        if(a.wasLocal){Require(simd_distance(a.previous,car.position)<.5f);a.travelled+=simd_distance(a.previous,car.position);Require([a.driver isEqual:car.civilianDriver.identifier]);}
        a.peakError=fmaxf(a.peakError,err);a.previous=car.position;a.driver=car.civilianDriver.identifier.copy;a.last=t;++a.samples;if(fabsf(car.speed)>.15f)++a.moving;
        // Observe departure through the actual directed exit, not a snap.
        if(a.flow==7&&car.position.y<-382)a.exitSeen=YES;
        if(a.flow==20&&car.position.y>-354)a.exitSeen=YES;
    }
    a.wasLocal=local;
}
int main(int argc,char **argv){@autoreleasepool{
    if(argc!=2||!MTLCreateSystemDefaultDevice())return 2;
    NSError *error=nil;HWorld *world=[[HWorld alloc]initWithDirectory:[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]
        content:[@"[]" dataUsingEncoding:NSUTF8StringEncoding] error:&error];Require(world);
    // Same opt-in flags and exact 1,200s ordinary native observation as the
    // failed queue transcript; ferry passengers are neither forced nor required.
    world.transitPassengerPilotEnabled=YES;world.transitSchedulePilotEnabled=YES;
    world.trafficQueueTraceVehicles=@[@"bus-1-0",@"bus-1-1"];
    TurnActor *a=[TurnActor new],*b=[TurnActor new];a.identifier=@"through-84";a.flow=7;b.identifier=@"through-1003";b.flow=20;
    NSMutableDictionary *busRoutes=[NSMutableDictionary dictionary],*busFlows=[NSMutableDictionary dictionary],*opened=[NSMutableDictionary dictionary];NSMutableSet *openNow=[NSMutableSet set];
    for(HCar *car in world.cars)if(car.bus){busRoutes[car.identifier]=car.patrol.route;busFlows[car.identifier]=car.flow;opened[car.identifier]=@0;}
    Require(busRoutes.count==6);NSUInteger pairs=0,pairsMoving=0,vehicleOverlaps=0,turnSamples=0;float maxTurn=0,minPair=INFINITY,longestMutual=0,mutualStart=-1;
    NSDictionary *lastQueue=nil;
    for(int tick=0;tick<36000;++tick)@autoreleasepool{
        [world tick:(HarborInput){0} dt:1.f/30 aspect:1.7778f];Require(!world.transitPilotFault);
        HCar *first=nil,*second=nil;NSMutableArray *turning=[NSMutableArray array],*opposing=[NSMutableArray array];NSUInteger buses=0;
        for(HCar *car in world.cars){
            if(car.bus){++buses;Require(car.patrol.route==busRoutes[car.identifier]&&[car.flow isEqual:busFlows[car.identifier]]);
                BOOL open=car.bus.next==0&&car.bus.opening>=.96f;
                if(open&&![openNow containsObject:car.identifier]){opened[car.identifier]=@([opened[car.identifier] unsignedIntegerValue]+1);[openNow addObject:car.identifier];printf("Actual coach %s origin opening t=%.3f x%.3f z%.3f\n",car.identifier.UTF8String,world.elapsed,car.position.x,car.position.y);}
                else if(!open)[openNow removeObject:car.identifier];}
            if([car.identifier isEqual:a.identifier])first=car;if([car.identifier isEqual:b.identifier])second=car;
            if(Local(car.position)&&Flow(car,7)){
                [turning addObject:car];float gap=CrossTrack(car);maxTurn=fmaxf(maxTurn,gap);++turnSamples;
                if(tick%5==0)printf("TURNPOSE %.3f %s %s 7 %.6f %.6f %.6f %.4f %.4f\n",world.elapsed,car.identifier.UTF8String,car.model.identifier.UTF8String,car.position.x,car.position.y,car.yaw,gap,car.speed);
            } else if(Local(car.position)&&Flow(car,20)){
                [opposing addObject:car];if(tick%5==0)printf("TURNPOSE %.3f %s %s 20 %.6f %.6f %.6f %.4f %.4f\n",world.elapsed,car.identifier.UTF8String,car.model.identifier.UTF8String,car.position.x,car.position.y,car.yaw,CrossTrack(car),car.speed);
            }
        }
        Require(buses==6);Observe(a,first,world.elapsed);Observe(b,second,world.elapsed);
        for(HCar *x in turning)for(HCar *y in opposing)if(simd_distance_squared(x.position,y.position)<100&&[x overlaps:y margin:.04f])++vehicleOverlaps;
        if(first&&second&&Flow(first,7)&&Flow(second,20)&&Local(first.position)&&Local(second.position)&&simd_distance(first.position,second.position)<18){
            float d=simd_distance(first.position,second.position);minPair=fminf(minPair,d);++pairs;if(fabsf(first.speed)>.15f&&fabsf(second.speed)>.15f)++pairsMoving;
            BOOL still=fabsf(first.speed)<.015f&&fabsf(second.speed)<.015f;
            if(still){if(mutualStart<0)mutualStart=world.elapsed;longestMutual=fmaxf(longestMutual,world.elapsed-mutualStart);}else mutualStart=-1;
        }else mutualStart=-1;
        if(world.trafficQueueTrace&&world.trafficQueueTrace!=lastQueue){lastQueue=world.trafficQueueTrace;NSData *json=[NSJSONSerialization dataWithJSONObject:lastQueue options:NSJSONWritingSortedKeys error:NULL];Require(json);printf("QUEUE %s\n",[[NSString alloc]initWithData:json encoding:NSUTF8StringEncoding].UTF8String);}
        if(tick%1800==0){printf("Turn t=%.1f through84 travel=%.3f seen=%d exit=%d, through1003 travel=%.3f seen=%d exit=%d, native cross-track %.3f, overlaps=%lu, actual pair moving=%lu/%lu, longest mutual standstill %.2f\n",world.elapsed,a.travelled,a.seen,a.exitSeen,b.travelled,b.seen,b.exitSeen,maxTurn,(unsigned long)vehicleOverlaps,(unsigned long)pairsMoving,(unsigned long)pairs,longestMutual);fflush(stdout);}
    }
    printf("RESULT actual original through84 seen=%d moved %.3fm exit=%d peak rear error %.3fm, through1003 seen=%d moved %.3fm exit=%d peak rear error %.3fm; real pair samples %lu both moving %lu min distance %.3f longest mutual standstill %.3f; actual fleet turn samples %lu peak rear error %.3f opposing body overlaps %lu; bus-1-0 origin openings %lu bus-1-1 origin openings %lu\n",a.seen,a.travelled,a.exitSeen,a.peakError,b.seen,b.travelled,b.exitSeen,b.peakError,(unsigned long)pairs,(unsigned long)pairsMoving,minPair,longestMutual,(unsigned long)turnSamples,maxTurn,(unsigned long)vehicleOverlaps,(unsigned long)[opened[@"bus-1-0"] unsignedIntegerValue],(unsigned long)[opened[@"bus-1-1"] unsignedIntegerValue]);fflush(stdout);
    // Strong local witness and actual service cycle; a new unrelated long
    // queue elsewhere is a real test failure, not a reason to weaken gates.
    Require(a.seen&&b.seen&&a.exitSeen&&b.exitSeen&&a.travelled>8&&b.travelled>8&&turnSamples>100&&maxTurn<.80f&&!vehicleOverlaps&&longestMutual<60.f);
    Require([opened[@"bus-1-0"] unsignedIntegerValue]>=2&&[opened[@"bus-1-1"] unsignedIntegerValue]>=1);
    puts("PASS actual same-ID forward turn queue recovery and unchanged scheduled coach route, no forced actors or dwell");return 0;
}}
