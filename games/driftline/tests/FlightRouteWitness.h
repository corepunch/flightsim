// The real DInput flight driver shared by the continuous economy and fleet witnesses.
static DInput Steer(DCraft *c,simd_float3 direction,float throttle){
    simd_float3 v=simd_act(simd_inverse(c.orientation),simd_normalize(direction));
    simd_float3 u=simd_act(simd_inverse(c.orientation),(simd_float3){0,1,0});
    DInput i={0};i.yaw=clampf(atan2f(v.x,-v.z)*1.8f,-1,1);
    i.pitch=clampf(atan2f(v.y,hypotf(v.x,v.z))*1.8f,-1,1);
    i.roll=clampf(atan2f(u.x,u.y)*1.25f,-1,1);
    i.throttle=throttle*clampf((-v.z-.65f)/.3f,0,1);
    return i;
}
static void FlyTo(DWorld *w,simd_float3 goal,float vmax,float tolerance){
    DCraft *c=[w craftNamed:w.trade.ledger.ship];float max=[w.trade maxSpeedForShip:c.identifier];
    for(int k=0;k<6000;k++){
        if(w.activity!=DFlying){fprintf(stderr,"Flight interrupted at %.2f %.2f %.2f, hull %.1f toast %s\n",c.position.x,c.position.y,c.position.z,w.hull,w.toast.UTF8String);exit(1);}
        simd_float3 d=goal-c.position;float rem=simd_length(d);
        if(rem<tolerance && Speed(c)<2) {printf("PASS continuous flight waypoint (%.1f %.1f %.1f), error %.2f\n",goal.x,goal.y,goal.z,rem);fflush(stdout);return;}
        DInput i=Steer(c,rem>.0001f?d:QuatForward(c.orientation),rem<tolerance*.5f?0:fminf(vmax,rem*.85f)/max);
        Tick(w,i);
    }
    fprintf(stderr,"blocked flight: goal %.2f %.2f %.2f actual %.2f %.2f %.2f speed %.2f\n",goal.x,goal.y,goal.z,c.position.x,c.position.y,c.position.z,Speed(c));exit(1);
}
static void Align(DWorld *w,simd_float3 heading){
    DCraft *c=[w craftNamed:w.trade.ledger.ship];
    for(int k=0;k<1200;k++){
        if(simd_dot(QuatForward(c.orientation),heading)>.99995f && Speed(c)<.3f && simd_dot(QuatUp(c.orientation),(simd_float3){0,1,0})>.999f)return;
        Tick(w,Steer(c,heading,0));CHECK(w.activity==DFlying);
    }
    CHECK(NO);
}
static void GateTravel(DWorld *w,NSString *sid,BOOL inward,BOOL boostAfterGate){
    DCraft *c=[w craftNamed:w.trade.ledger.ship];
    NSDictionary *record=FSJSON(FSURL(@"maps",sid,@"json"))[@"dockingPortal"];
    DGate g=DGateRead(record);CHECK(g.valid);
    simd_float4x4 mat=[w sectorFromPort:sid];
    simd_float3 center=mat.columns[3].xyz+g.center.x*mat.columns[0].xyz+g.center.y*mat.columns[1].xyz+g.center.z*mat.columns[2].xyz;
    simd_float3 out=simd_normalize(g.out.x*mat.columns[0].xyz+g.out.y*mat.columns[1].xyz+g.out.z*mat.columns[2].xyz);
    float max=[w.trade maxSpeedForShip:c.identifier];
    BOOL outer=![sid isEqual:@"drift"];
    // High-speed ordinary travel: the outer sector has real pirates within
    // 980m of Cinder. Align outside their range and do not stop in the
    // hostile approach. No combat/traffic/collision state is bypassed.
    float alignedDepth=outer?1120.f:g.outside+22.f;
    if(!inward){
        float leaveDepth=outer?1120.f:g.outside+25.f;
        simd_float3 side=simd_normalize(simd_cross(out,(simd_float3){0,1,0}));
        float lane=0;
        for(int k=0;k<1800 && simd_dot(c.position-center,out)<leaveDepth;k++){
            float d=simd_dot(c.position-center,out),hullBefore=w.hull;
            simd_float3 desired=out;
            if(boostAfterGate&&d>g.outside+25.f){
                // Ordinary pilot chooses an open departure lane using actual
                // visible hostile locations, not straight thrust into a
                // pursuer. Once chosen, stay in that lane through the exit.
                if(lane==0){
                    float earliest=INFINITY;simd_float3 threat=0;
                    for(DBody *body in w.bodies)if(body.pirate&&body.hull>0){
                        simd_float3 delta=body.position-c.position;
                        float ahead=simd_dot(delta,out),lateral=simd_length(delta-out*ahead);
                        if(ahead>0&&ahead<700&&lateral<180&&ahead<earliest){earliest=ahead;threat=delta;}
                    }
                    if(earliest<INFINITY){
                        lane=simd_dot(threat,side)>0?-260.f:260.f;
                        printf("ordinary evasive departure lane %.0fm from actual visible threat at %.1fm\n",lane,earliest);
                    }
                }
                if(lane!=0)desired=center+out*(leaveDepth+60)+side*lane-c.position;
                if(simd_length_squared(desired)<1.e-6f)desired=out;
            }
            DInput i=Steer(c,desired,outer?.90f:.18f);
            // Ordinary boost only after clearing the true finite mooring
            // aperture. No bypass or synthetic velocity assignment.
            i.boost=boostAfterGate&&d>g.outside+25.f;
            Tick(w,i);
            if(k%30==0||w.hull<hullBefore-.01f||w.activity!=DFlying){
                float pd=INFINITY,rd=INFINITY;
                for(DBody *body in w.bodies){
                    if(body.pirate&&body.hull>0)pd=fminf(pd,simd_distance(body.position,c.position));
                    if([body.identifier hasPrefix:@"rock"])rd=fminf(rd,simd_distance(body.position,c.position));
                }
                printf("departure %s tick%d depth%.2f speed%.2f hull%.1f (was %.1f) nearest pirate %.1f rock %.1f boost%d toast%s\n",sid.UTF8String,k,simd_dot(c.position-center,out),Speed(c),w.hull,hullBefore,pd,rd,i.boost,w.toast.UTF8String);
            }
            if(w.activity!=DFlying){
                fprintf(stderr,"Actual outbound flight failed %s: hull %.1f toast %s depth %.2f speed %.1f\n",sid.UTF8String,w.hull,w.toast.UTF8String,simd_dot(c.position-center,out),Speed(c));
                CHECK(NO);
            }
        }
        CHECK(simd_dot(c.position-center,out)>=leaveDepth && !w.dockedStation.length);return;
    }
    simd_float3 approach=center+out*alignedDepth;
    FlyTo(w,approach,outer?145:120,.6f);Align(w,-out);BOOL crossed=NO;
    simd_float3 aim=center+out*(g.inside+.4f);
    for(int k=0;k<2600 && w.activity==DFlying;k++){
        float before=simd_dot(c.position-center,out);
        simd_float3 d=aim-c.position;
        // Approach on the authored axis, correcting small lateral tracking errors
        // while preserving inward heading/velocity for the real dock check.
        simd_float3 lateral=d-simd_dot(d,out)*out;
        // Reach a low touchdown speed before the four-metre valid docking window.
        float speed=outer?fmaxf(6,fminf(145,(before-20)*.65f)):(before>8?22:7);
        // A look-ahead proportional to actual speed avoids oversteering at
        // cruise (the old 5.5m lookahead oscillated and slowed into pirates).
        // This is the witness driver only, not a change to ShipMove/game AI.
        float lookAhead=fmaxf(12.f,2.f*Speed(c));
        DInput i=Steer(c,-out+lateral/lookAhead,speed/max); i.confirm=true;
        Tick(w,i);float after=simd_dot(c.position-center,out);
        if(before>=0 && after<0)crossed=YES;
        if((k%60)==0) printf("gate %s depth %.3f speed %.3f hull %.1f lateral %.2f facing %.4f dock %s toast %s\n",sid.UTF8String,after,Speed(c),w.hull,simd_length(lateral),-simd_dot(QuatForward(c.orientation),out),w.lastDock.UTF8String,w.toast.UTF8String);
    }
    if(!(crossed && w.activity==DOnFoot && [w.dockedStation isEqual:sid] && [w.lastDock isEqual:sid])){
        fprintf(stderr,"Dock failed %s: crossed=%d activity=%ld position %.3f %.3f %.3f depth %.3f speed %.3f hull %.1f lastDock=%s toast=%s\n",sid.UTF8String,crossed,(long)w.activity,c.position.x,c.position.y,c.position.z,simd_dot(c.position-center,out),Speed(c),w.hull,w.lastDock.UTF8String,w.toast.UTF8String);exit(1);
    }
    printf("PASS actual approached, crossed and landed at %s\n",sid.UTF8String);fflush(stdout);
}
static void Gate(DWorld *w,NSString *sid,BOOL inward){GateTravel(w,sid,inward,NO);}
static void Nav(DWorld *w,NSString *sid){
    for(int k=0;k<8 && ![[w navTarget].identifier isEqual:sid];k++) Tick(w,(DInput){.market=true});
    CHECK([[w navTarget].identifier isEqual:sid]);
}
