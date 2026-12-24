#import "Review.h"
#import "../../../games/harbor-district/tests/HDeviceDrive.h"
// Isolated verification only: prove that the *actual* player car can traverse the track with
// the unmodified normal population. These fixed-step values are never physical performance data.
int main(int argc,char **argv){
 @autoreleasepool {
    if(argc!=2)return 2;
    HWorld *world=ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);HDeviceRoute *test=[HDeviceRoute new];
    if(![test configure:world]){fprintf(stderr,"Travel setup/anchor/clearance rejected.\n");return 2;}
    NSUInteger cars=world.cars.count,people=world.npcs.count;unsigned last=0;
    for(int tick=0;tick<60*900;tick++) @autoreleasepool {
      [test frame];HarborInput input=[test controls]; [world tick:input dt:1.f/60 aspect:16.f/9];
      if(tick%600==0 || test.checkpointCount!=last){
         printf("native-input-route t=%.1f passed=%ld xy=(%.2f,%.2f) speed=%.1f vehicles=%lu peds=%lu damage=%u\n",
         tick/60.,(long)test.checkpointCount,world.player.position.x,world.player.position.y,world.currentCar.speed,(unsigned long)world.cars.count,(unsigned long)world.npcs.count,world.currentCar.damage);fflush(stdout);
      }
      last=(unsigned)test.checkpointCount;
      if(test.arrived && !world.currentCar.damage){printf("PASS: all four checkpoints; stopped at %.2f m/s; zero damage; start fleet/peds %lu/%lu. Not physical FPS.\n",world.currentCar.speed,(unsigned long)cars,(unsigned long)people);return 0;}
      if(test.finished)break;
    }
    fprintf(stderr,"Route could not be completed with traffic; not accepting this measurement.\n");return 1;
 }
}
