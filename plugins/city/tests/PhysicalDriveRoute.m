#import "Review.h"
#import "../../../games/harbor-district/tests/HDeviceDrive.h"
// Isolated verification only: prove that the *actual* player car can traverse the track with
// the unmodified normal population. These fixed-step values are never physical performance data.
int main(int argc,char **argv){
 @autoreleasepool {
    if(argc!=2)return 2;
    // Match actual normal HSession startup, including current service-response role setup.
    NSError *error=nil;
    HWorld *world=[[HWorld alloc]initWithDirectory:[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]
        content:nil deferTraffic:YES error:&error];
    if(!world){NSLog(@"Cannot load survey: %@",error);return 2;}
    if([world.city respondsToSelector:@selector(serviceBays)]&&world.city.serviceBays.count)
        [world enableServiceResponsePilot];
    if(![world startTraffic:&error]){NSLog(@"Cannot start full traffic: %@",error);return 2;}
    // Match the exact scheduled-service HSession startup, not a cheaper fleet.
    [world startScheduledPassengers];
    HDeviceRoute *test=[HDeviceRoute new];
    if(![test configure:world]){fprintf(stderr,"Travel setup/anchor/clearance rejected.\n");return 2;}
    NSUInteger cars=world.cars.count,people=world.npcs.count;unsigned last=0;
    if(cars<=1||!people){fprintf(stderr,"Missing ordinary population at route start.\n");return 2;}
    for(int tick=0;tick<60*900;tick++) @autoreleasepool {
      [test frame];HarborInput input=[test controls]; [world tick:input dt:1.f/60 aspect:16.f/9];
      if(tick%300==0 || test.checkpointCount!=last){
         printf("native-input-route t=%.1f passed=%ld xy=(%.2f,%.2f) drivenM=%.1f speed=%.1f vehicles=%lu peds=%lu damage=%u\n",
         tick/60.,(long)test.checkpointCount,world.player.position.x,world.player.position.y,test.drivenMetres,world.currentCar.speed,(unsigned long)world.cars.count,(unsigned long)world.npcs.count,world.currentCar.damage);fflush(stdout);
         if(world.cars.count<=1||!world.npcs.count){fprintf(stderr,"Missing ordinary population during route.\n");return 1;}
      }
      last=(unsigned)test.checkpointCount;
      if(test.arrived && !world.currentCar.damage){
         if(!(test.drivenMetres>=3200&&test.drivenMetres<=3890)){fprintf(stderr,"Unexpected route distance %.1f m.\n",test.drivenMetres);return 1;}
         printf("PASS: all four checkpoints; driven %.1f m; stopped at %.2f m/s; zero damage; start fleet/peds %lu/%lu. Not physical FPS.\n",test.drivenMetres,world.currentCar.speed,(unsigned long)cars,(unsigned long)people);return 0;
      }
      if(test.finished)break;
    }
    fprintf(stderr,"Route could not be completed with traffic; not accepting this measurement.\n");return 1;
 }
}
