#import "../cgame/Harbor.h"
#import "../../../plugins/city/src/City.h"
#define HCheck(...) NSCAssert((__VA_ARGS__), @"Failed: %s", #__VA_ARGS__)
#import <Metal/Metal.h>

static HPatrol *Original(id<HCity> city,NSInteger index,NSInteger next){HPatrol *p=[HPatrol new];p.route=[city flowPoints:index];p.speed=[city flowSpeed:index];p.next=next;p.flow=@(index);p.heights=[city flowHeights:index];p.speedProfile=[city flowSpeedProfile:index];p.yieldSegments=[city flowYieldSegments:index];return p;}
static HCar *Vehicle(NSString *identifier,HCarModel *m,NSArray<NSValue *> *source,NSUInteger i){simd_float2 u=simd_normalize(HVec(source[i+1])-HVec(source[i]));HCar *c=[[HCar alloc]initWithID:identifier position:HVec(source[i])+u*m.rearOffset yaw:HBearing(u) style:0 model:m];[c assignCivilianOccupants];HCheck(c.civilianDriver);return c;}
static simd_float2 Rear(HCar *c){return c.position-HForward(c.yaw)*c.model.rearOffset;}
static float Progress(HCar *c,const float *s,float *error){simd_float2 p=Rear(c);HPatrol *path=[c.patrol copy];[path lookAheadFrom:p metres:0];NSInteger next=path.next;HCheck(next>0&&next<path.route.count);simd_float2 a=HVec(path.route[next-1]),v=HVec(path.route[next])-a;float k=HClamp(simd_dot(p-a,v)/simd_length_squared(v),0,1);*error=simd_distance(p,a+v*k);return s[next-1]+k*(s[next]-s[next-1]);}
static NSArray<NSValue *> *Points(NSArray *rows){NSMutableArray *out=[NSMutableArray array];for(id r in rows){simd_float2 p;HCheck(HPoint(r,&p));[out addObject:HBox(p)];}return out.copy;}
static float BodyDistance(HCar *c,simd_float2 p){simd_float2 u=HForward(c.yaw),v={-u.y,u.x},d=p-c.position;simd_float2 q=simd_abs((simd_float2){simd_dot(d,v),simd_dot(d,u)})-c.model.halfSize;return simd_length(simd_max(q,(simd_float2){0}))+fminf(fmaxf(q.x,q.y),0);}
static HPerson *Walker(NSString *identifier,NSArray<NSValue *> *points){return [[HPerson alloc]initWithID:identifier position:HVec(points.firstObject) yaw:HBearing(HVec(points[1])-HVec(points[0])) appearance:@"player"];}
static void StartWalker(HPerson *person,NSArray<NSValue *> *route){HPatrol *p=[HPatrol new];p.route=route;p.flow=@0;p.speed=1.4;p.next=1;[person startPatrol:p];}
static NSDictionary *Read(NSURL *url){return [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:url] options:0 error:NULL];}
static void ParserReview(NSURL *map,NSURL *work){
    NSFileManager *fm=NSFileManager.defaultManager;HCheck([fm createDirectoryAtURL:work withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSData *activity=[NSData dataWithContentsOfURL:[map URLByAppendingPathComponent:@"activity.json"]];HCheck([activity writeToURL:[work URLByAppendingPathComponent:@"activity.json"] atomically:YES]);
    NSDictionary *base=Read([map URLByAppendingPathComponent:@"routes.json"]),*row=base[@"yardService"];HCheck(row);
    for(NSDictionary *bad in @[@{@"model":@"other"},@{@"sourceFlow":@9999},@{@"sourceBegin":@0},@{@"sourceRejoin":row[@"sourceBegin"]},@{@"sourceBegin":@YES},@{@"checkpoints":@[@1,@2,@3,@3,@5,@6,@7]},@{@"crossingRings":@[]},@{@"spawns":@[@1]},@{@"rejoin":@0},@{@"dwell":@0},@{@"clearTurnRadius":@1}]){
        NSMutableDictionary *d=[base mutableCopy],*r=[row mutableCopy];[r addEntriesFromDictionary:bad];d[@"yardService"]=r;HCheck([[NSJSONSerialization dataWithJSONObject:d options:0 error:NULL] writeToURL:[work URLByAppendingPathComponent:@"routes.json"] atomically:YES]);NSError *e=nil;HCheck(![[LCCityRoutes alloc]initWithDirectory:work limit:(simd_float2){1000,1000} error:&e]&&e);
    }
    NSMutableDictionary *legacy=[base mutableCopy];[legacy removeObjectForKey:@"yardService"];HCheck([[NSJSONSerialization dataWithJSONObject:legacy options:0 error:NULL] writeToURL:[work URLByAppendingPathComponent:@"routes.json"] atomically:YES]);LCCityRoutes *old=[[LCCityRoutes alloc]initWithDirectory:work limit:(simd_float2){1000,1000} error:NULL];HCheck(old&&!old.yardService);LCCityRoutes *actual=[[LCCityRoutes alloc]initWithDirectory:map limit:(simd_float2){1000,1000} error:NULL];HCheck(actual&&actual.yardService&&actual.throughCount==old.throughCount&&actual.flows.count==old.flows.count+1&&actual.pedestrianNetwork&&[actual.busServices isEqual:old.busServices]);HCheck(![actual spawns:actual.flows.count-1]);
    printf("Parser: 11 malformed records rejected, old optional absence loads, one finite append; public/bus flow identities unchanged.\n");
}
// Isolate the original merge deadlock and negative cases using the same real
// van model and original source-lane orientation as the HWorld witness. No
// actor in the ordinary campaign or street-height captures is repositioned.
static void LeadReview(id<HCity> city,NSDictionary *record,HCarModel *m){
    NSInteger source=[record[@"sourceFlow"] integerValue],rejoin=[record[@"sourceRejoin"] integerValue],privateFlow=[record[@"flow"] integerValue];
    NSArray *original=[city flowPoints:source];simd_float2 anchor=HVec(original[rejoin]),u=simd_normalize(HVec(original[rejoin+1])-anchor),v={-u.y,u.x};
    NSArray *straight=@[HBox(anchor-u*55),HBox(anchor+u*40),HBox(anchor+u*60)];
    HCar *lead=[[HCar alloc]initWithID:@"merged-private" position:anchor yaw:HBearing(u) style:0 model:m];
    HCar *follower=[[HCar alloc]initWithID:@"public-follower" position:anchor-u*10 yaw:HBearing(u) style:0 model:m];
    HPatrol *ours=[HPatrol new],*theirs=[HPatrol new];ours.route=straight;ours.next=1;ours.flow=@(privateFlow);ours.speed=1.5;ours.yieldSegments=[NSIndexSet indexSetWithIndex:0];ours.serviceSourceFlow=@(source);ours.serviceReturning=YES;theirs.route=straight;theirs.next=1;theirs.flow=@(source);theirs.speed=7;
    follower.patrol=theirs;lead.patrol=ours;
    // Through priority and speed controls operate on actual model bodies;
    // prior code wrongly made the leading van yield to the stopped follower.
    NSDictionary *(^limits)(void)=^NSDictionary *{return [HCar approachLimits:@[lead,follower] signals:@{}];};
    NSDictionary *given=limits();HCheck(given[follower.identifier]&&!given[lead.identifier]);
    NSDictionary *red=[HCar approachLimits:@[lead,follower] signals:@{lead.identifier:@0}];
    HCheck([red[lead.identifier] isEqual:@0]); // this helper cannot clear a red signal
    theirs.flow=@(source+8192);HCheck(limits()[lead.identifier]);theirs.flow=@(source); // wrong source
    lead.yaw=HBearing(simd_normalize(u+v*.17f));HCheck(limits()[lead.identifier]);lead.yaw=HBearing(u); // still turning
    lead.position=anchor+v*.65f;HCheck(limits()[lead.identifier]);lead.position=anchor; // not yet in lane
    ours.route=@[HBox(anchor-u*55),HBox(anchor+u*2),HBox(anchor+u*8+v*3),HBox(anchor+u*20)];HCheck(limits()[lead.identifier]);ours.route=straight; // diverging future path
    follower.position=anchor+u*9;HCheck(limits()[lead.identifier]); // vehicle ahead still has through priority
    printf("Service rejoin: confirmed physical same-source lead, five real-layout negative controls and zero red-signal override.\n");
}

int main(int argc,const char *argv[]){@autoreleasepool{
    if(argc!=5)return 2;HCheck(MTLCreateSystemDefaultDevice());NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];NSDictionary *f=Read([NSURL fileURLWithPath:@(argv[2])]);ParserReview(map,[NSURL fileURLWithPath:@(argv[4]) isDirectory:YES]);NSError *error=nil;
    HWorld *world=[[HWorld alloc]initWithDirectory:map content:[@"[]" dataUsingEncoding:NSUTF8StringEncoding] deferTraffic:YES error:&error];if(!world)NSLog(@"World load: %@",error);HCheck(world);id<HCity> city=world.city;NSDictionary *record=city.yardService;HCheck(record);NSArray *models=[HCarModel lineupIn:[HDataDirectory() URLByAppendingPathComponent:@"vehicles"] error:NULL];HCarModel *model=nil;for(HCarModel *m in models)if([m.identifier isEqual:record[@"model"]])model=m;HCheck(model);LeadReview(city,record,model);
    NSUInteger sourceIndex=[record[@"sourceFlow"] unsignedIntegerValue],begin=[record[@"sourceBegin"] unsignedIntegerValue],rejoin=[record[@"sourceRejoin"] unsignedIntegerValue],flow=[record[@"flow"] unsignedIntegerValue];NSArray *source=[city flowPoints:sourceIndex],*route=[city flowPoints:flow];NSArray *checks=record[@"checkpoints"];
    NSMutableData *stationStore=[NSMutableData dataWithLength:route.count*sizeof(float)];float *station=stationStore.mutableBytes;for(NSUInteger i=1;i<route.count;i++)station[i]=station[i-1]+simd_distance(HVec(route[i-1]),HVec(route[i]));float entry=station[[checks[0] unsignedIntegerValue]],stop=station[[checks[3] unsignedIntegerValue]],exit=station[[checks[4] unsignedIntegerValue]];
    NSArray *walkRoute=Points(f[@"walkerRoute"]),*reverse=walkRoute.reverseObjectEnumerator.allObjects;
    HCar *van=Vehicle(@"yard-world-van",model,source,begin-6);van.patrol=Original(city,sourceIndex,begin-5);van.speed=6;van.industrialDelivery=YES;
    HCar *rival=Vehicle(@"yard-world-rival",model,source,begin-10);rival.patrol=Original(city,sourceIndex,begin-9);rival.speed=5;rival.industrialDelivery=YES;
    HCar *blocker=Vehicle(@"yard-world-blocker",model,source,rejoin-3);
    HPerson *w1=Walker(@"yard-world-walker-entry",walkRoute),*w2=Walker(@"yard-world-walker-exit",reverse);
    world.cars=@[van,rival,blocker];world.npcs=@[w1,w2];
    HVehicleOccupant *driver=van.civilianDriver;BOOL joined=NO,restored=NO,walk1=NO,walk2=NO,movingBlocker=NO;float dwell=0,inWait=0,outWait=0,maxError=0,minWalkerGap=INFINITY,maxStep=0,post=0;
    FILE *samples=fopen(argv[3],"w");HCheck(samples);fprintf(samples,"t,phase,x,z,yaw,speed,rearX,rearZ,progress,error,walker1X,walker1Z,walker2X,walker2Z,blockerX,blockerZ\n");
    for(int tick=0;tick<8000;++tick)@autoreleasepool{
        float dt=1.f/30,progress=0,err=0;simd_float2 old=van.position;BOOL service=[van.flow isEqual:@(flow)];
        if(service&&!joined){joined=YES;printf("Actual HWorld acquired existing through actor at %.2fs speed %.3f\n",world.elapsed,van.speed);}
        if(service){progress=Progress(van,station,&err);maxError=fmaxf(maxError,err);if(!walk1&&progress>=entry-4.3f){walk1=YES;StartWalker(w1,walkRoute);}if(!walk2&&progress>=exit-4.3f){walk2=YES;StartWalker(w2,reverse);}if(fabsf(progress-entry)<.18f&&van.speed<.12f)inWait+=dt;if(fabsf(progress-stop)<.18f&&van.speed<.12f)dwell+=dt;if(fabsf(progress-exit)<.18f&&van.speed<.12f){outWait+=dt;if(outWait>=2.f&&!movingBlocker){movingBlocker=YES;blocker.patrol=Original(city,sourceIndex,rejoin-2);}}}
        if(joined&&!service&&!restored){restored=YES;HCheck([van.flow isEqual:@(sourceIndex)]&&van.patrol.next>=rejoin+1&&van.speed>.1f&&simd_distance(Rear(van),HVec(source[rejoin]))<.30f);printf("Actual HWorld restored original flow at %.2fs speed %.3f\n",world.elapsed,van.speed);}
        HCheck(![rival.flow isEqual:@(flow)]);HCheck(world.cars.count==3);
        [world tick:(HarborInput){0} dt:dt aspect:16.f/9];
        HCheck(van.civilianDriver==driver&&van.model==model&&van.damage==0&&![van overlaps:blocker margin:.02f]&&![van overlaps:rival margin:.02f]);maxStep=fmaxf(maxStep,simd_distance(van.position,old));HCheck(maxStep<.75f);
        for(HPerson *w in world.npcs){float gap=BodyDistance(van,w.position);minWalkerGap=fminf(minWalkerGap,gap);HCheck(gap>.31f);}
        simd_float2 rear=Rear(van);int phase=service?1:0;if(service&&van.speed<.12f){if(fabsf(progress-entry)<.18f)phase=2;else if(fabsf(progress-stop)<.18f)phase=4;else if(fabsf(progress-exit)<.18f)phase=6;}
        fprintf(samples,"%.4f,%d,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f\n",world.elapsed,phase,van.position.x,van.position.y,van.yaw,van.speed,rear.x,rear.y,progress,err,w1.position.x,w1.position.y,w2.position.x,w2.position.y,blocker.position.x,blocker.position.y);
        if(tick%600==0){NSDictionary *limits=[HCar approachLimits:world.cars signals:@{} gradeCity:city];printf("Rival at %.3f %.3f speed %.3f, vanilla approach limits van %.3f rival %.3f\n",rival.position.x,rival.position.y,rival.speed,limits[van.identifier]?[limits[van.identifier] floatValue]:INFINITY,limits[rival.identifier]?[limits[rival.identifier] floatValue]:INFINITY);printf("tick %d flow %ld next %ld progress %.3f speed %.3f error %.3f dwell %.2f holds %.2f/%.2f\n",tick,(long)van.flow.integerValue,(long)van.patrol.next,progress,van.speed,err,dwell,inWait,outWait);fflush(stdout);}
        if(restored){post+=dt;if(post>5)break;}
    }
    fclose(samples);printf("Actual HWorld: joined/restored %d/%d, walker gap %.3fm, max step %.3fm, tracking %.3fm, stopped apron %.2fs, entry %.2fs, exit %.2fs, unchanged fleet3 and same driver.\n",joined,restored,minWalkerGap,maxStep,maxError,dwell,inWait,outWait);HCheck(joined&&restored&&walk1&&walk2&&movingBlocker&&dwell>=9.98f&&inWait>.2f&&outWait>=2.f&&maxError<.65f);return 0;
}}
