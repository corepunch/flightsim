// Read-only in-world observation. No control, spawn, despawn or reposition calls.
#import "Checks.h"
#import <Metal/Metal.h>
static void Trace(FILE *out,HWorld *w,NSArray *sites,int tick){
    for(HCar *c in w.cars){
        if(!c.patrol||!c.flow||c.flow.integerValue<0||c.flow.integerValue>=35)continue;
        simd_float2 p=c.position,u=HForward(c.yaw),rear=p-u*c.model.rearOffset;
        for(NSDictionary *site in sites){
            if(c.flow.integerValue!=[site[@"flow"] integerValue])continue;
            simd_float2 center={[site[@"x"] floatValue],[site[@"z"] floatValue]};
            if(simd_distance_squared(center,p)>24.f*24.f)continue;
            // Each sample uses the actual physics pose, not the patrol polyline or AI target.
            NSUInteger overlap=0;NSString *other=@"-";float nearby=1000;HCar *opponent=nil;
            for(HCar *v in w.cars)if(v!=c&&simd_distance_squared(v.position,p)<12*12){
                if(c.travelHeight&&v.travelHeight&&fabsf(c.travelHeight.floatValue-v.travelHeight.floatValue)>2.25f)continue;
                if([c overlaps:v margin:.04f])++overlap;
                if(v.flow&&v.flow.integerValue!=c.flow.integerValue&&simd_dot(u,HForward(v.yaw))<-.4){
                    float gap=simd_distance(v.position,p);if(gap<nearby){nearby=gap;other=v.identifier;opponent=v;}}
            }
            fprintf(out,"%d,%ld,%s,%s,%s,%.5f,%.5f,%.6f,%.5f,%.5f,%.4f,%.5f,%ld,%lu,%s,%.4f,%ld,%.4f,%.4f,%.4f,%.4f,%ld,%d,%d\n",
                tick,(long)[site[@"key"] integerValue],c.identifier.UTF8String,c.civilianDriver.identifier.UTF8String?:"-",c.model.identifier.UTF8String,p.x,p.y,c.yaw,rear.x,rear.y,c.speed,c.steering,(long)c.patrol.next,(unsigned long)overlap,other.UTF8String,nearby,opponent?(long)opponent.flow.integerValue:-1L,opponent?opponent.position.x:0,opponent?opponent.position.y:0,opponent?opponent.yaw:0,opponent?opponent.speed:0,opponent?(long)opponent.patrol.next:-1L,c.patrol.yielding,opponent?opponent.patrol.yielding:0);
        }
    }
}
// Diagnose actual per-pair limits using the unchanged traffic controller on stock world state.
// Includes same-direction cars and other journeys; the primary witness only logs opposing cars.
static void PairWhy(HWorld *w,int tick){
    HCar *lead=nil;for(HCar *c in w.cars)if([c.identifier isEqualToString:@"through-30"]){lead=c;break;}
    if(!lead||lead.flow.integerValue!=19)return;
    simd_float2 target=(simd_float2){-266.58f,297.62f};
    if(simd_distance(lead.position,target)>12.f)return;
    NSMutableDictionary *stops=[NSMutableDictionary dictionary];
    for(HCar *v in w.cars)if(v.flow&&w.city.hasSignals)stops[v.identifier]=[v signalLimitIn:w.city time:w.elapsed];
    NSDictionary *full=[HCar approachLimits:w.cars signals:stops gradeCity:w.city];
    printf("ACTUAL actor=%s time=%.1f flow=%ld next=%ld (%.2f,%.2f) speed=%.2f signal=%s full=%s nearwalkers:",lead.identifier.UTF8String,tick/30.f,(long)lead.flow.integerValue,(long)lead.patrol.next,lead.position.x,lead.position.y,lead.speed,stops[lead.identifier]?[stops[lead.identifier] stringValue].UTF8String:"none",full[lead.identifier]?[full[lead.identifier] stringValue].UTF8String:"none");
    simd_float2 dir=HForward(lead.yaw),right=(simd_float2){-dir.y,dir.x};
    for(HPerson *p in w.npcs)if(p.activity==HActivityOnFoot&&simd_distance(p.position,lead.position)<8)printf(" %s dist=%.2f",p.identifier.UTF8String,simd_distance(p.position,lead.position));
    printf(" player=%.2f\n",simd_distance(w.player.position,lead.position));
    for(HCar *v in w.cars)if(v!=lead&&simd_distance(v.position,lead.position)<44){
        NSDictionary *pair=[HCar approachLimits:@[lead,v] signals:stops gradeCity:w.city];
        simd_float2 d=v.position-lead.position;
        printf(" PAIR other=%s flow=%ld next=%ld speed=%.2f forward=%.2f lateral=%.2f alignment=%.3f other_yield=%d lead_limit=%s other_limit=%s\n",
          v.identifier.UTF8String,(long)v.flow.integerValue,(long)v.patrol.next,v.speed,simd_dot(d,dir),simd_dot(d,right),simd_dot(dir,HForward(v.yaw)),v.patrol.yielding,pair[lead.identifier]?[pair[lead.identifier] stringValue].UTF8String:"none",pair[v.identifier]?[pair[v.identifier] stringValue].UTF8String:"none");}
    fflush(stdout);
}
int main(int argc,char **argv){@autoreleasepool{
    if(argc!=4||!MTLCreateSystemDefaultDevice())return 2;
    NSArray *sites=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[2])] options:0 error:NULL];HCheck(sites.count>0);
    NSError *err=nil;HWorld *w=[[HWorld alloc]initWithDirectory:[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES] content:[@"[]" dataUsingEncoding:NSUTF8StringEncoding] error:&err];if(!w){fprintf(stderr,"World: %s\n",err.description.UTF8String);return 3;}
    FILE *out=fopen(argv[3],"w");if(!out)return 4;
    fprintf(out,"tick,site,actor,driver,model,x,z,yaw,rx,rz,speed,steer,next,overlap,opposing,gap,oppFlow,oppX,oppZ,oppYaw,oppSpeed,oppNext,yield,oppYield\n");
    printf("Stock map / stock player / natural traffic %lu cars / %lu sites\n",(unsigned long)w.cars.count,(unsigned long)sites.count);
    for(int tick=0;tick<23401;++tick)@autoreleasepool{
        [w tick:(HarborInput){0} dt:1.f/30 aspect:1.7778f];
        if(tick>=22620 && (tick%60==0))PairWhy(w,tick);
        if(!(tick%6))Trace(out,w,sites,tick);
        if(!(tick%3600)){printf("Actual world tick %d elapsed %.3fs cars %lu\n",tick,w.elapsed,(unsigned long)w.cars.count);fflush(stdout);}
    }
    HCheck(fclose(out)==0);puts("Complete: 780 simulated seconds in regression diagnosis, no injected traffic or inputs.");return 0;
}}
