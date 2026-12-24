#import "Checks.h"
#import <Metal/Metal.h>

// Native private QA only: a real compact vehicle, ordinary player controls,
// no scripted positions in the loop. Static world stays fully active. The
// route and each emitted real body pose are verified by the cooker oracle.
static NSArray *Drive(NSString *name,NSArray *rows) {
    NSError *error=nil;
    HWorld *w=[[HWorld alloc]initWithDirectory:HTestMapDirectory() content:nil deferTraffic:YES error:&error];
    HCheck(w&&rows.count>1000);
    HCarModel *compact=nil;
    for(HCarModel *m in [HCarModel lineupIn:[HDataDirectory() URLByAppendingPathComponent:@"vehicles"] error:nil])if([m.identifier isEqual:@"pico"]){compact=m;break;}
    HCheck(compact);
    NSMutableArray *points=[NSMutableArray arrayWithCapacity:rows.count];
    for(id row in rows){simd_float2 p;HCheck(HPoint(row,&p));[points addObject:HBox(p)];}
    simd_float2 start=HVec(points.firstObject),end=HVec(points.lastObject),direction=simd_normalize(HVec(points[1])-start);
    HCar *car=[[HCar alloc]initWithID:@"court-drive-review" position:start+direction*compact.rearOffset yaw:HBearing(direction) style:0 model:compact];
    car.travelHeight=[w.city groundSurfaceAt:car.position];HCheck(car.travelHeight);
    w.cars=@[car];w.npcs=@[];[(NSMutableSet *)[w valueForKey:@"persistent"] addObject:car.identifier];
    [w.player enter:HActivityDriving vehicle:car.identifier at:car.position];w.cameraYaw=car.yaw;
    HPatrol *path=[HPatrol new];path.route=points;path.next=1;path.flow=@0;path.speed=4.2f;
    NSMutableArray *poses=[NSMutableArray array];
    const float dt=1.f/30;float metres=0,peakStep=0;simd_float2 before=car.position;BOOL reached=NO;
    for(int tick=0;tick<(int)(200/dt);tick++) @autoreleasepool {
        simd_float2 nose=HForward(car.yaw),right={-nose.y,nose.x},rear=car.position-nose*compact.rearOffset;
        simd_float2 aim=[path lookAheadFrom:rear metres:2.2f]-rear;
        float curvature=2*simd_dot(aim,right)/fmaxf(.01f,simd_length_squared(aim)),speed=car.speed;
        float goal=fminf(path.speed,fmaxf(1.7f,4.2f-fabsf(curvature)*9.f));
        float range=simd_distance(rear,end);
        if(path.lastLeg||range<5)goal=fminf(goal,sqrtf(3*fmaxf(0,range-.18f)));
        float lock=.60f/(1+speed*speed*.0035f),steer=HClamp(atanf(compact.wheelbase*curvature)/lock,-1,1);
        HarborInput input={.move={steer,0},.gas=HClamp((goal-speed)*.55f,0,1),.brake=speed>.4f?HClamp((speed-goal)*.55f,0,1):0};
        if(path.lastLeg&&range<.35f)input=(HarborInput){.brake=speed>.4f?1:0};
        [w tick:input dt:dt aspect:16.f/9];
        float step=simd_distance(before,car.position);before=car.position;metres+=step;peakStep=fmaxf(peakStep,step);
        HCheck(w.currentCar==car&&car.damage==0&&step<.4f);
        [poses addObject:@[@(car.position.x),@(car.position.y),@(car.yaw)]];
        if(!(tick%900)){printf("%s t=%.1f path=%ld/%lu speed=%.2f metres=%.1f rear range=%.2f\n",name.UTF8String,w.elapsed,(long)path.next,(unsigned long)points.count,car.speed,metres,range);fflush(stdout);}
        // The finite route can stop centimeters before its very last 0.2m waypoint.
        // Require near-end progress and physical stop, not crossing the final sample index.
        if(path.next>=(NSInteger)points.count-2&&range<.7f&&fabsf(car.speed)<.25f){reached=YES;break;}
    }
    printf("%s reached=%d real metres %.2f seconds %.2f peak step %.3f damage %u\n",name.UTF8String,reached,metres,w.elapsed,peakStep,car.damage);fflush(stdout);
    HCheck(reached&&metres>310&&metres<360&&poses.count>1000);
    return poses;
}
int main(int argc,const char *argv[]){@autoreleasepool{
    HCheck(argc==3&&MTLCreateSystemDefaultDevice());NSError *error=nil;
    NSDictionary *paths=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[1])] options:0 error:&error];HCheck(paths.count==2&&!error);
    NSMutableDictionary *poses=[NSMutableDictionary dictionary];
    for(NSString *name in @[@"Ash Extension",@"Briar Extension"])poses[name]=Drive(name,paths[name]);
    NSData *data=[NSJSONSerialization dataWithJSONObject:poses options:0 error:&error];HCheck(data&&!error&&[data writeToFile:@(argv[2]) atomically:YES]);
    return 0;
}}
