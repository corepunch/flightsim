// Use the same surveyed parked-car selection as the player-action check.
#define main PlayerActionsMain
#import "../../games/harbor-district/tests/PlayerActionsReview.m"
#undef main

static void Drive(HSession *session,ReviewedWorldScene *presentation,SCNRenderer *renderer) {
    HWorld *w=session.world;
    PlayerWitness *q=[PlayerWitness new];q.world=w;
    HCarTracks *track=nil;
    HCar *car=ChooseCar(q,HCarSideLeft,&track,NO);HCheck(car&&track);
    simd_float2 spawn=w.player.position;
    float yaw=w.cameraYaw,heading=w.player.yaw;
    [w.player enter:HActivityOnFoot vehicle:nil at:[car worldPoint:track.stance]];
    w.cameraYaw=car.yaw;
    void (^advance)(HarborInput)=^(HarborInput input) {
        @autoreleasepool {[session tick:1.f/30 input:input viewport:ReviewSize];}
    };
    for(int i=0;i<12;i++) advance((HarborInput){0});
    advance((HarborInput){.interact=true});
    HCheck(w.carTransition);
    for(int i=0;i<240&&w.carTransition;i++) advance((HarborInput){0});
    HCheck(w.currentCar==car && w.driverPose.seated);
    Settle(session,presentation,NULL);Draw(session,renderer,@"seated",NO);
    simd_float2 start=car.position;
    for(int i=0;i<50;i++) {
        advance((HarborInput){.gas=.42f});
        if(i==24) Draw(session,renderer,@"moving",NO);
    }
    for(int i=0;i<90&&fabsf(car.speed)>.15f;i++) advance((HarborInput){.brake=.85f});
    float distance=simd_distance(car.position,start);
    printf("DRIVE metres=%.3f\n",distance);HCheck(distance>1 && fabsf(car.speed)<.2f);
    Settle(session,presentation,NULL);Draw(session,renderer,@"parked",NO);
    advance((HarborInput){.interact=true});
    for(int i=0;i<240&&w.carTransition;i++) advance((HarborInput){0});
    HCheck(!w.occupiedCar && w.player.activity==HActivityOnFoot);
    // Reset only the actor's stance for a same-position memory sample.
    [w.player enter:HActivityOnFoot vehicle:nil at:spawn];w.cameraYaw=yaw;w.player.yaw=heading;
    advance((HarborInput){0});
    Settle(session,presentation,NULL);Draw(session,renderer,@"spawn-return",NO);
}
