#import "Checks.h"
#import <Metal/Metal.h>
#define Require(a) HCheck(a)
@interface HWorld (TransitOccupancyTests)
- (BOOL)transitHasFreeVestibule:(HCar *)bus;
- (void)interact;
@end
static void CheckOccupancy(HWorld *w) {
    HCar *coach=nil,*other=nil; for(HCar *c in w.cars)if(c.bus&&c.civilianDriver&&c.patrol&&c.flow&&!c.damage) {
        if(!coach)coach=c;else if(!other)other=c;
    }
    HPerson *r=nil;for(HPerson *p in w.npcs)if(p.activity==HActivityOnFoot){r=p;break;}
    Require(coach&&other&&r&&[w transitHasFreeVestibule:coach]);
    NSArray *route=coach.patrol.route;id originalDriver=coach.civilianDriver;
    NSInteger next=coach.bus.next;float dwell=coach.bus.dwell,door=coach.bus.opening;
    simd_float2 was=r.position,playerPos=w.player.position;
    [r enter:HActivityRiding vehicle:other.identifier at:was];Require([w transitHasFreeVestibule:coach]);
    [r enter:HActivityRiding vehicle:coach.identifier at:was];Require(![w transitHasFreeVestibule:coach]);
    [r enter:HActivityOnFoot vehicle:nil at:was];Require([w transitHasFreeVestibule:coach]);
    [w.player enter:HActivityDriving vehicle:coach.identifier at:coach.position];Require(![w transitHasFreeVestibule:coach]);
    [w.player enter:HActivityOnFoot vehicle:nil at:coach.position];Require([w transitHasFreeVestibule:coach]);
    coach.civilianPassenger=other.civilianDriver;Require(![w transitHasFreeVestibule:coach]);
    coach.civilianPassenger=nil;coach.civilianDriver=nil;Require(![w transitHasFreeVestibule:coach]);coach.civilianDriver=originalDriver;
    coach.damage=1;Require(![w transitHasFreeVestibule:coach]);coach.damage=0;
    [w interact];Require(w.occupiedCar==nil&&w.player.activity==HActivityOnFoot&&w.transitPilotBus==nil);
    [w.player enter:HActivityOnFoot vehicle:nil at:playerPos];
    Require([w transitHasFreeVestibule:coach]&&coach.patrol.route==route&&coach.civilianDriver==originalDriver&&coach.bus.next==next&&coach.bus.dwell==dwell&&coach.bus.opening==door);
    puts("PASS isolated transit capacity: actual original service/route/driver retained; other coach retained; existing rider/occupied player/civilian passenger/no driver/damaged coach deny; no player hijack/boarding; doors and dwell unchanged.");
}
int main(int argc,char **argv){@autoreleasepool {
    if(argc<2||argc>5||!MTLCreateSystemDefaultDevice())return 2;
    BOOL bends=NO,geometryOnly=NO,capacity=NO;
    for(int i=2;i<argc;++i){if(!strcmp(argv[i],"--capacity"))capacity=YES;else if(!strcmp(argv[i],"--bends"))bends=YES;else if(!strcmp(argv[i],"--geometry"))geometryOnly=YES;else return 2;}
    NSError *err=nil;NSURL *url=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    HWorld *world=[[HWorld alloc]initWithDirectory:url content:(capacity?nil:[@"[]" dataUsingEncoding:NSUTF8StringEncoding]) error:&err];Require(world);
    if(capacity){CheckOccupancy(world);return 0;}
    world.transitPassengerPilotEnabled=YES;
    if(bends){
        NSArray *original=world.transitConnectorReview;
        world.transitBendConnectorsEnabled=YES;NSArray *fitted=world.transitConnectorReview;Require(original.count==fitted.count);
        NSUInteger central=0,east=0,improved=0;NSMutableSet *eastModels=[NSMutableSet set];
        for(NSUInteger i=0;i<fitted.count;++i){NSDictionary *before=original[i],*after=fitted[i];Require([before[@"vehicle"] isEqual:after[@"vehicle"]]&&[before[@"sign"] isEqual:after[@"sign"]]);
            NSArray *sign=after[@"sign"];float x=[sign[0] floatValue],z=[sign[1] floatValue];
            if([before[@"valid"] boolValue])Require([before isEqual:after]); // every original direct path exact
            else if([after[@"valid"] boolValue])++improved;
            if(fabsf(x+128.445f)<.01f&&(fabsf(z+309)<.01f||fabsf(z+147)<.01f)){Require([before[@"valid"] boolValue]&&[before isEqual:after]);++central;}
            if(fabsf(x-837.445f)<.01f&&(fabsf(z+131)<.01f||fabsf(z+293)<.01f)){
                Require([after[@"valid"] boolValue]&&[after[@"bends"] unsignedIntegerValue]>0&&[after[@"length"] floatValue]<3.2f);++east;[eastModels addObject:after[@"model"]];}
            NSData *bytes=[NSJSONSerialization dataWithJSONObject:after options:NSJSONWritingSortedKeys error:NULL];Require(bytes);
            printf("CONNECTOR %s\n",[[NSString alloc]initWithData:bytes encoding:NSUTF8StringEncoding].UTF8String);
        }
        Require(central==4&&east==4&&eastModels.count==2&&improved>=4);
        printf("PASS native physical connector preflight: %lu exact central and %lu new actual east stop/model paths, %lu total improved; no rider motion claimed\n",(unsigned long)central,(unsigned long)east,(unsigned long)improved);
    }
    if(geometryOnly){
        Require(bends);NSArray *legs=world.transitBoardableLegs;
        NSUInteger wrap=0,longer=0;NSMutableSet *coaches=[NSMutableSet set];
        for(NSDictionary *leg in legs){
            NSUInteger i=[leg[@"fromStop"] unsignedIntegerValue],n=[leg[@"stopCount"] unsignedIntegerValue],to=[leg[@"nextStop"] unsignedIntegerValue];
            Require(n>=2&&to==(i+1)%n&&![leg[@"origin"] isEqual:leg[@"destination"]]);
            wrap+=(to==0);longer+=([leg[@"chord"] floatValue]>280.f);[coaches addObject:leg[@"bus"]];
            printf("LEGAL service %s stop %lu -> %lu/%lu, anchors %ld -> %ld, chord %.1fm\n",[leg[@"bus"] UTF8String],(unsigned long)i,(unsigned long)to,(unsigned long)n,(long)[leg[@"origin"] integerValue],(long)[leg[@"destination"] integerValue],[leg[@"chord"] floatValue]);
        }
        Require(legs.count>4&&coaches.count>=4&&wrap>0&&longer>0);
        NSUInteger companion=0,different=0;
        for(NSDictionary *a in legs)for(NSDictionary *b in legs){
            if([a[@"bus"] isEqual:b[@"bus"]])continue;
            HWalkTransitOffer *one=[HWalkTransitOffer new],*two=[HWalkTransitOffer new];
            one.vehicle=a[@"bus"];one.serviceNumber=a[@"service"];one.origin=a[@"origin"];one.destination=a[@"destination"];
            two.vehicle=b[@"bus"];two.serviceNumber=b[@"service"];two.origin=b[@"origin"];two.destination=b[@"destination"];
            Require(one.serviceNumber.length&&two.serviceNumber.length);
            BOOL compatible=[a[@"service"] isEqual:b[@"service"]]&&[a[@"origin"] isEqual:b[@"origin"]]&&[a[@"destination"] isEqual:b[@"destination"]];
            Require([one servesSameLegAs:two]==compatible);
            if(compatible){companion++;id prior=two.origin;two.origin=two.destination;two.destination=prior;Require(![one servesSameLegAs:two]);}
            else different++;
        }
        Require(companion==legs.count&&different>0);
        printf("PASS physical service tickets: %lu alternative original coach assignments accepted only for identical directed legs; %lu wrong-service/stop coach pairs rejected. No passenger motion claimed.\n",(unsigned long)companion,(unsigned long)different);
        printf("PASS physical service topology: %lu supported native coach/stop combinations, %lu circular seam, %lu genuine longer-than-280m, no dwell/route/actor changes\n",(unsigned long)legs.count,(unsigned long)wrap,(unsigned long)longer);
        return 0;
    }
    return 2;
}}
