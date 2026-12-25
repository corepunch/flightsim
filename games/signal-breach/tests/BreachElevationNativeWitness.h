#pragma once
#import "TacticsNativeWitness.h"

// Only read actual actor nodes and native BSP. Orders still use the ordinary
// campaign inputs; neither the actor nor the collision/camera receives a QA pose.
@protocol BreachElevatedWitnessMode <PerihelionWitnessMode>
- (simd_float3)presentedActorGroundPoint:(int)unit;
- (BOOL)presentedActorVisible:(int)unit;
- (BOOL)cellAt:(CGPoint)p into:(BreachTacticsCell *)cell;
@end
typedef struct {
    int up,down,frames,raisedPicks,treadPicks,occluded,upVideoFrames,downVideoFrames;
    float largestSupportError;
    bool upImage,downImage,treadImage;
} BreachElevationEvidence;

static inline NSString *ElevationCaptureName(SceneKitRefresh *rf,NSString *suffix) {
    NSString *level=((BreachDepot *)rf.worldScene.renderer).levelIdentifier;
    NSString *prefix=[level isEqual:@"thermal-plant"]?@"thermal":level;
    return [NSString stringWithFormat:@"%@-%@",prefix,suffix];
}
static inline bool ElevationGround(BreachDepot *depot,simd_float3 p,float *support) {
    if(!isfinite(p.x)||!isfinite(p.y)||!isfinite(p.z))return false;
    simd_float3 high=p+(simd_float3){0,.36f,0},low=p-(simd_float3){0,.36f,0};
    WorldTrace tr=[depot.staticCollision traceFrom:high to:low mins:0 maxs:0 purpose:WorldTraceSolid];
    if(!tr.hit||tr.startSolid||tr.normal.y<.8f)return false;
    *support=high.y+(low.y-high.y)*tr.fraction;return true;
}
static inline bool ElevationPick(id<BreachElevatedWitnessMode> mode,SceneKitRefresh *rf,BreachDepot *depot,
                                 simd_float3 ground,const BreachTacticsMap *map,GridCell expected,
                                 bool tread,SCNRenderer *r,CGSize image,NSURL *out,BreachElevationEvidence *e) {
    CGPoint p;ground.y+=.015f;
    if(![rf projectPoint:ground to:&p])return true;
    CGSize size=mode.overlay.size;
    if(p.x<5||p.y<5||p.x>size.width-5||p.y>size.height-5)return true;
    // Do not demand a pick through a wall that genuinely hides this point.
    simd_float3 eye=rf.cameraNode.simdWorldPosition;
    // The game camera looks through the authored cutaway ceiling. Start at
    // the same visible upper section of its perspective line, not at a hidden
    // solid ceiling behind which the renderer deliberately displays the room.
    const float upper=BreachElevationMax*BreachElevationMeters+3.0f;
    if(eye.y<=upper || eye.y<=ground.y)return false;
    simd_float3 high=ground+(eye-ground)*((upper-ground.y)/(eye.y-ground.y));
    WorldTrace direct=[depot.staticCollision traceFrom:high to:ground mins:0 maxs:0 purpose:WorldTraceSolid];
    if(direct.hit||direct.startSolid){e->occluded++;return true;}
    GridCell got={0};
    if(![mode cellAt:p into:&got]||!Same(got,expected)){
        fprintf(stderr,"elevation pick mismatch: expected %d,%d, got %d,%d (height %.3f point %.1f,%.1f)\\n",expected.x,expected.z,got.x,got.z,ground.y,p.x,p.y);
        return false;
    }
    if(tread){
        e->treadPicks++;
        if(!e->treadImage){if(!Snapshot(r,image,out,ElevationCaptureName(rf,@"tread-pick.png")))return false;e->treadImage=true;}
    } else if(BreachElevationAt(map,expected))e->raisedPicks++;
    return true;
}
static inline bool ElevationSample(id<BreachElevatedWitnessMode> mode,SceneKitRefresh *rf,BreachDepot *depot,
                                   const BreachTacticsMap *map,int unit,SCNRenderer *r,CGSize size,NSURL *out,
                                   BreachElevationEvidence *e,bool picks) {
    simd_float3 root=[mode presentedActorGroundPoint:unit];float support=0;
    if(!ElevationGround(depot,root,&support)){
        fprintf(stderr,"no physical support beneath actual moving actor %d at %.3f %.3f %.3f\\n",unit,root.x,root.y,root.z);
        return false;
    }
    const float error=fabsf(root.y-support);e->largestSupportError=fmaxf(e->largestSupportError,error);e->frames++;
    if(error>.04f){fprintf(stderr,"actual carrier floats/sinks %.3fm at %.3f %.3f %.3f\\n",error,root.x,root.y,root.z);return false;}
    if(picks){
        GridCell cell=BreachCellAtDeckPoint(map,root.x,root.z,0);
        simd_float3 centre=BreachBoardCenter(map,cell,0);
        if(fabsf(root.x-centre.x)<.60f&&fabsf(root.z-centre.z)<.60f &&
           fabsf(support-centre.y)>.07f){
            root.y=support;
            if(!ElevationPick(mode,rf,depot,root,map,cell,true,r,size,out,e))return false;
        }
    }
    return true;
}
// Call after commitHeldMoveTo on the normal player route, replacing Settle
// for this order only. All other moves/shots retain their original playback.
static inline bool ElevationObserveMoveNamed(id<PerihelionWitnessMode> raw,SceneKitRefresh *rf,SCNRenderer *r,
                                       CGSize lens,NSURL *out,const BreachTactics *old,int unit,GridCell destination,
                                       BreachElevationEvidence *e,NSString *clipTag) {
    if(!old->map->elevation)return Settle(raw);
    id<BreachElevatedWitnessMode> mode=(id)raw;BreachDepot *depot=(BreachDepot *)rf.worldScene.renderer;
    GridCell path[BreachTacticsMaxAP],prev=old->units[unit].cell;
    int count=BreachTacticsPath(old,unit,destination,path);if(count<=0)return false;
    int ups=0,downs=0;
    for(int k=0;k<count;k++){
        int delta=(int)BreachElevationAt(old->map,path[k])-(int)BreachElevationAt(old->map,prev);
        ups+=delta>0;downs+=delta<0;prev=path[k];
    }
    // Capture one ordinary whole ascent and descent at every fourth real
    // display update (15 fps at the existing 60 Hz simulation); a four-AP
    // marine route is well within the bounded 32-frame clip. No QA camera,
    // reordered motion, special pause or forced actor pose.
    bool recordUp=ups&&!e->upVideoFrames,recordDown=downs&&!e->downVideoFrames;
    int f=0;simd_float3 initialRoot=[mode presentedActorGroundPoint:unit];float initial=initialRoot.y;
    for(;f<3600&&[mode busy];f++){
        Advance(mode,1);
        if(clipTag&&f%4==0&&f<128){
            NSString *file=ElevationCaptureName(rf,[NSString stringWithFormat:@"%@-%03d.png",clipTag,f/4]);
            if(!Snapshot(r,lens,out,file))return false;
        }
        if(!ElevationSample(mode,rf,depot,old->map,unit,r,lens,out,e,ups||downs))return false;
        simd_float3 root=[mode presentedActorGroundPoint:unit];float y=root.y;
        if(f%4==0&&recordUp&&e->upVideoFrames<32){
            NSString *file=ElevationCaptureName(rf,[NSString stringWithFormat:@"stair-up-%03d.png",e->upVideoFrames++]);
            if(!Snapshot(r,lens,out,file))return false;
        }
        if(f%4==0&&recordDown&&e->downVideoFrames<32){
            NSString *file=ElevationCaptureName(rf,[NSString stringWithFormat:@"stair-down-%03d.png",e->downVideoFrames++]);
            if(!Snapshot(r,lens,out,file))return false;
        }
        if(ups&&!e->upImage&&y>initial+.07f){if(!Snapshot(r,lens,out,ElevationCaptureName(rf,@"stair-up.png")))return false;e->upImage=true;}
        if(downs&&!e->downImage&&y<initial-.07f){if(!Snapshot(r,lens,out,ElevationCaptureName(rf,@"stair-down.png")))return false;e->downImage=true;}
    }
    if(f>=3600||!Same([mode drawnCell:unit],destination))return false;
    const simd_float3 actual=[mode presentedActorGroundPoint:unit],expected=BreachBoardCenter(old->map,destination,0);
    if(simd_distance(actual,expected)>.04f)return false;
    if(!ElevationPick(mode,rf,depot,actual,old->map,destination,false,r,lens,out,e))return false;
    e->up+=ups;e->down+=downs;return true;
}
static inline bool ElevationObserveMove(id<PerihelionWitnessMode> raw,SceneKitRefresh *rf,SCNRenderer *r,
                                       CGSize lens,NSURL *out,const BreachTactics *old,int unit,GridCell destination,
                                       BreachElevationEvidence *e) {
    return ElevationObserveMoveNamed(raw,rf,r,lens,out,old,unit,destination,e,nil);
}
// Record the actual first *visible* continuous wide-enemy walk during
// normal resolved enemy playback. A hidden off-screen logical snap is not
// filmed or claimed as animation. Viewpoint/visibility are never overridden.
static inline bool CaptureVisibleWideWalk(id<PerihelionWitnessMode> raw,SceneKitRefresh *rf,SCNRenderer *r,CGSize lens,
                                          NSURL *out,int unit,int *captured) {
    id<BreachElevatedWitnessMode> mode=(id)raw;
    simd_float3 prior=[mode presentedActorGroundPoint:unit];
    int frame=0,ticks=0;bool active=false,finished=false;
    for(int f=0;f<3600;f++){
        if(![mode busy]){
            if(frame>=3)*captured=frame;
            return true;
        }
        Advance(mode,1);
        simd_float3 now=[mode presentedActorGroundPoint:unit];
        float step=hypotf(now.x-prior.x,now.z-prior.z);prior=now;
        if(finished)continue;
        // The rendered root is the actual sampled carrier, not the
        // authoritative next cell. Require its visible torso inside the
        // real current tactical camera before recording a movement frame.
        CGPoint screen;
        const CGSize visibleSize=mode.overlay.size;
        bool inFrame=[rf projectPoint:now+(simd_float3){0,.65f,0} to:&screen] &&
            screen.x>5 && screen.x<visibleSize.width-5 && screen.y>5 && screen.y<visibleSize.height-5;
        bool moving=isfinite(step)&&step>.001f&&step<.25f&&[mode presentedActorVisible:unit]&&inFrame;
        if(moving){
            if(!active){active=true;ticks=0;frame=0;}
            if(ticks++%4==0&&frame<32){
                NSString *file=ElevationCaptureName(rf,[NSString stringWithFormat:@"titan-walk-%03d.png",frame++]);
                if(!Snapshot(r,lens,out,file))return false;
            }
        }else if(active){
            active=false;
            if(frame>=3)finished=true;
            else frame=0;
        }
    }
    return false;
}
// Same full closed-hull census as elevation_geometry.wide_counts, but
// this invokes the actual Apple BSP provider and typed movement kernel.
static inline bool ElevationAuditWide(const BreachTacticsMap *map) {
    if(!map->elevation)return true;
    for(int n=2;n<=3;n++){
        BreachTacticsMap m=*map;m.unitCount=2;m.heldUnits=0;m.destinationCount=0;m.corporal=0;
        m.starts[1]=(BreachTacticsUnit){.hp=5,.enemy=true,.role=n==2?BreachTitanRole:BreachRegentRole};
        int fit=0,moved=0,rejected=0;BreachTactics g;
        for(int z=0;z<m.height;z++)for(int x=0;x<m.width;x++){
            GridCell a={x,z,0};m.starts[1].cell=a;
            BreachTacticsTile t=BreachTacticsTileAt(&m,a);
            if(t!=BreachTacticsFloor&&t!=BreachTacticsExit)continue;
            if(!BreachTacticsInit(&g,&m)){rejected++;continue;}fit++;
            for(GridDirection d=GridNorth;d<=GridNorthWest;d++)if(d!=GridUp&&d!=GridDown){
                GridCell off=GridSteps[d],b={x+off.x,z+off.z,0};
                if(BreachTacticsCanStep(&g,1,a,b))moved++;
            }
        }
        if(!fit||!moved||!rejected)return false;
        printf("Native raised terrain %dx%d closed hull: %d valid anchors, %d directed sweeps, %d rejected floor anchors\n",n,n,fit,moved,rejected);
    }
    return true;
}
static inline bool ElevationComplete(BreachElevationEvidence e){
    printf("Native raised terrain: %d ascents, %d descents, %d actor support frames; max actual root/support error %.4fm; %d raised surface picks, %d physical tread picks (%d occluded)\\n",
           e.up,e.down,e.frames,e.largestSupportError,e.raisedPicks,e.treadPicks,e.occluded);
    return e.up>0&&e.down>0&&e.upVideoFrames>=3&&e.downVideoFrames>=3&&e.frames>60&&e.raisedPicks>0&&e.treadPicks>0&&e.upImage&&e.downImage&&e.treadImage&&e.largestSupportError<=.04f;
}
