#import "Checks.h"
// Isolated controller inputs, not witnessed passenger events. World and live
// actors never advance here. Start from the measured original 1715/1769 exit.
static HCarControls Check(HCar *bus,HCar *park,HCar *driver,NSNumber *signal,BOOL withPerson) {
    HCar *co=[bus copy];HCarObstacle one={park.position,park.model.halfSize,park,NAN};
    simd_float2 foot=co.position+HForward(co.yaw)*(co.model.halfSize.y+1.f);
    HTrafficSnapshot t={.cars=&one,.carCount=1,.driver=driver,.walkerCount=withPerson?1:0,.walkers=withPerson?&foot:NULL};
    return [co trafficControls:1.f/30 player:LC2(0,0) traffic:t approach:signal];
}
int main(void){@autoreleasepool {
    HWorld *world=HTestWorld();HCar *co=nil,*park=nil;
    for(HCar *c in world.cars){if([c.identifier isEqual:@"bus-1-1"])co=[c copy];
        if(!park&&[c.model.identifier isEqual:@"sirocco"])park=[c copy];}
    HCheck(co&&park&&co.civilianDriver&&co.patrol.route.count==1769);co.position=LC2(817.76,-381.84);co.yaw=-1.491f;co.speed=0;
    co.patrol.next=1715;[co.bus startAtIndex:1714];HCheck(co.bus.dwell==0);
    park.patrol=nil;park.bus=nil;park.civilianDriver=nil;park.civilianPassenger=nil;park.speed=0;park.damage=0;
    simd_float3 parked=[world.city parkingPose:897];park.position=parked.xy;park.yaw=parked.z;
    HCheck(simd_distance(park.position,LC2(810.7826,-384.7))<.01f);
    HCarControls open=Check(co,park,nil,nil,NO);
    HCheck(open.drive>0&&open.clearance>0&&open.clearance<.30f);
    HCheck(Check(co,park,nil,@0,NO).drive==0); // red light or yielding
    HCheck(Check(co,park,nil,nil,YES).drive==0); // real pedestrian crossing path
    HCheck(Check(co,park,park,nil,NO).drive==0); // controllable player car
    park.speed=.1f;HCheck(Check(co,park,nil,nil,NO).drive==0);park.speed=0; // curb departure
    park.civilianDriver=co.civilianDriver;HCheck(Check(co,park,nil,nil,NO).drive==0);park.civilianDriver=nil;
    park.patrol=[co.patrol copy];HCheck(Check(co,park,nil,nil,NO).drive==0);park.patrol=nil; // traffic queue
    park.yaw+=.6f;HCheck(Check(co,park,nil,nil,NO).drive==0);park.yaw=parked.z;
    park.position=co.position+HForward(co.yaw)*(co.model.halfSize.y+park.model.halfSize.y+.8f);
    HCheck(Check(co,park,nil,nil,NO).drive==0); // same lane, nominal .8m bumper gap
    HCheck(co.speed==0&&co.patrol.next==1715&&simd_distance(parked.xy,LC2(810.7826,-384.7))<.01);
    printf("PASS physical curb controls: genuine clear parallel case admitted at <=.75m/s with a %.3fm measured travel budget; real red light, pedestrian, player vehicle, moving or occupied curb car, queue, oblique bay, same-lane obstruction all still hold.\n",open.clearance);
    return 0;
}}