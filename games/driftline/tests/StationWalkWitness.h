// Helpers shared by the human-input native station witnesses.
static void Walk(DWorld *w,const simd_float3 *goals,size_t count) {
    NSString *station=w.interior;float metres=0,lo=w.player.position.y,hi=lo;
    for(size_t n=0;n<count;n++){
        simd_float3 goal=goals[n];float best=1.e7f;int stagnant=0;
        for(int tick=0;tick<6000;tick++){
            simd_float3 from=w.player.position,delta=goal-from;float rem=hypotf(delta.x,delta.z);
            if(rem<.145f)break;
            if(rem<best-.01f){best=rem;stagnant=0;}else if(++stagnant>100){
                fprintf(stderr,"%s blocked toward waypoint %zu at (%.3f %.3f %.3f), %.3fm left\n",station.UTF8String,n,from.x,from.y,from.z,rem);exit(1);
            }
            float a=w.lookYaw;
            simd_float2 input={delta.x*cosf(a)-delta.z*sinf(a),delta.x*sinf(a)+delta.z*cosf(a)};
            [w step:1.f/60 input:(DInput){.move=input*.74f/rem}];
            CHECK([w.interior isEqualToString:station]);float stride=simd_distance(w.player.position,from);
            CHECK(stride<.43f);metres+=stride;lo=fminf(lo,w.player.position.y);hi=fmaxf(hi,w.player.position.y);
        }
        simd_float3 d=w.player.position-goal;CHECK(hypotf(d.x,d.z)<.15f&&fabsf(d.y)<.22f);
        // The HUD reads this exact DWorld key every frame. Check real boots on
        // a floor, not the marker center or an arbitrary manually elevated sample.
        NSString *zone=nil;
        if ([station isEqualToString:@"ship"] && goal.z==21) zone=@"driftline.zone.avionics";
        if ([station isEqualToString:@"drift"] && goal.x==24) zone=@"driftline.zone.lounge";
        if ([station isEqualToString:@"freeport"] && goal.z>30) zone=@"driftline.zone.mess";
        if ([station isEqualToString:@"cinder"] && goal.z>26) zone=@"driftline.zone.furnace";
        if ([station isEqualToString:@"sluice"] && goal.z>30) zone=@"driftline.zone.filter";
        if(zone){CHECK([[w zoneName] isEqualToString:zone]);}

    }
    printf("PASS physical %s: %zu walking goals, %.2fm, %.2fm elevation change, no intermediate pose overrides\n",station.UTF8String,count,metres,hi-lo);
}
