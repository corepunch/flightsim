// Real waterfront visitor, native physical promenade and ordinary player
// input proof. Only the initial observer ingress and render camera are set;
// all resident identities, assignments, traffic and animation stay stock.
#import "Checks.h"
#import "Common.h"
#import <Metal/Metal.h>

@interface HWalkAgenda (TerminalWitness)
@property(nonatomic,readonly) NSInteger goal,current,lastNode;
@property(nonatomic,readonly) BOOL dwelling,visiting;
@property(nonatomic,readonly) float blockedAge;
@property(nonatomic,readonly) NSInteger retreat;
@end
@interface HVisitTrail : NSObject
@property(nonatomic) simd_float2 last,start,goalPoint;
@property(nonatomic) NSInteger goal,lastTick;
@property(nonatomic) float distance,arrivalTime,dwellSeconds;
@property(nonatomic) BOOL arrived,departed,lostContinuity;
@property(nonatomic) NSInteger arrivalTrips;
@property(nonatomic) NSUInteger benchSamples;
@property(nonatomic) float benchLastPhase,benchMaxStep;
@property(nonatomic) NSInteger benchLastTick;
@property(nonatomic) simd_float2 benchLastPosition;
@property(nonatomic) BOOL benchLowering,benchIdle,benchRising,benchReturned;
@property(nonatomic,strong) HPerson *benchIdentity;
@property(nonatomic,strong) SCNNode *benchModelNode;
@property(nonatomic,copy) NSString *benchModel;
@end
@implementation HVisitTrail @end

static void Step(HWorld *w,HarborInput in){
    [w tick:in dt:1.f/60 aspect:16.f/9];HCheck(!w.transitPilotFault);
}
static simd_float2 TerminalPoint(id row){simd_float2 p;HCheck(HPoint(row,&p));return p;}
static BOOL Walk(HWorld *w,NSArray<NSValue *> *route,float *distance){
    for(NSValue *row in route){
        simd_float2 goal=HVec(row);float best=INFINITY,stuck=0;
        for(int tick=0;tick<60*48;++tick){
            float d=simd_distance(w.player.position,goal);if(d<.20f)break;
            if(d+.02f<best){best=d;stuck=0;}else stuck+=1.f/60;
            if(stuck>12)return NO;
            simd_float2 u=simd_normalize(goal-w.player.position);
            float turn=HClamp(HShortAngle(HBearing(u)-w.cameraYaw),-.045f,.045f);
            simd_float2 f=HForward(w.cameraYaw+turn),r={-f.y,f.x};float strength=fminf(.30f,fmaxf(.07f,d*.4f));
            simd_float2 before=w.player.position;
            Step(w,(HarborInput){.move={simd_dot(u,r)*strength,simd_dot(u,f)*strength},.lookDelta={turn,0}});
            float moved=simd_distance(before,w.player.position);HCheck(moved<.115f);*distance+=moved;
        }
        if(simd_distance(w.player.position,goal)>.32f)return NO;
    }
    return YES;
}
static void NativeView(SCNRenderer *r,HRenderer *v,HWorld *w,SCNNode *cam,NSURL *out,NSString *filename,simd_float3 eye,simd_float3 target){
    CGSize size={1280,720};
    for(int i=0;i<8;i++){[v updateWorld:w dt:1.f/60 viewport:size];[SCNTransaction flush];}
    cam.simdPosition=eye;[cam simdLookAt:target up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];[SCNTransaction flush];
    NSBitmapImageRep *b=[NSBitmapImageRep imageRepWithData:[r snapshotAtTime:w.elapsed withSize:size antialiasingMode:SCNAntialiasingModeNone].TIFFRepresentation];
    NSData *jpg=[b representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor:@.82}];
    HCheck(jpg.length&&[jpg writeToURL:[out URLByAppendingPathComponent:filename] atomically:YES]);
}
static BOOL EventView(SCNRenderer*r,HRenderer*v,HWorld*w,SCNNode*cam,NSURL*out,NSString*name,HPerson*actor){
    simd_float2 q=actor.position;float floor=[w.city surface:q from:actor.transitHeight];
    static const simd_float2 offsets[]={{-5,-5},{5,-5},{-5,4},{4,5}};
    simd_float3 target={q.x,floor+1.00f,q.y};
    for(int i=0;i<4;i++){
        simd_float2 eye=q+offsets[i];float y=[w.city surface:eye from:nil]+3.25f;BOOL clear=YES;
        for(int k=0;k<20;++k){
            float t=k/20.f;simd_float2 p=simd_mix(eye,q,t);float h=y+(target.y-y)*t;
            if([w.city blocks:p radius:.15f altitude:h travelHeight:nil]){clear=NO;break;}
        }
        if(!clear)continue;NativeView(r,v,w,cam,out,name,(simd_float3){eye.x,y,eye.y},target);return YES;
    }
    return NO;
}
// Native close-up of this actual attached bench actor. The same model
// node must publish the actual semantic phase and return to normal; no
// new model, forced pose, or synthetic visitor is used.
static void TerminalSeatCapture(SCNRenderer *r,HRenderer *v,HWorld *w,SCNNode *cam,NSURL *out,HPerson *p,HVisitTrail *trail,NSArray *row,NSString *stage){
    float yaw=[row[5] floatValue],floor=[row[3] floatValue];
    simd_float3 center={[row[2] floatValue],floor+.80f,[row[4] floatValue]},forward={sinf(yaw),0,cosf(yaw)},right={cosf(yaw),0,-sinf(yaw)};
    simd_float3 eye=center+forward*2.7f+right*2.1f+(simd_float3){0,.32f,0};
    if([w.city cameraScale:center boom:eye-center]<.95f)eye=center+forward*2.7f-right*2.1f+(simd_float3){0,.32f,0};
    NSString *file=[NSString stringWithFormat:@"real-terminal-seat-%@-%@.jpg",p.identifier,stage];
    NativeView(r,v,w,cam,out,file,eye,center);
    NSDictionary *receipt=[v characterReceiptForIdentity:p.identifier];
    SCNNode *root=[v.scene.rootNode childNodeWithName:[@"Harbor:pedestrian:" stringByAppendingString:p.identifier] recursively:YES];
    HCheck(root&&!root.hidden&&root.childNodes.count==1);
    BOOL external=[receipt[@"provider"]isEqual:@"external"];NSString *model;
    if(external){HCheck([receipt[@"visible"]boolValue]&&[receipt[@"worldPose"]length]&&root.childNodes.firstObject.geometry);model=receipt[@"model"];}
    else{HCheck([receipt[@"provider"]isEqual:@"stock"]&&[receipt[@"tracks"]count]&&[root childNodeWithName:@"Pelvis" recursively:YES]);model=[@"stock:" stringByAppendingString:p.appearance];}
    HCheck(model.length);
    if(!trail.benchModelNode){trail.benchModelNode=root.childNodes.firstObject;trail.benchModel=model;}
    HCheck(trail.benchModelNode==root.childNodes.firstObject&&[trail.benchModel isEqual:model]);
    if(p.benchProgress)HCheck([receipt[@"semantic"]isEqual:@"bench"]&&fabsf([receipt[@"phase"]floatValue]-p.benchProgress.floatValue)<.003f);
    else HCheck(![receipt[@"semantic"]isEqual:@"bench"]);
    printf("ACTUAL TERMINAL NATIVE SEAT %s stage %s model %s t%.2f progress%.4f physical %.3f %.3f\n",
           p.identifier.UTF8String,stage.UTF8String,model.UTF8String,w.elapsed,p.benchProgress.floatValue,p.position.x,p.position.y);
}
static void CheckLand(id<HCity> city,simd_float2 a,simd_float2 b,NSUInteger flags,NSUInteger *samples){
    simd_float2 d=b-a;float span=simd_length(d);HCheck(span>.015f);
    simd_float2 u=d/span,side={-u.y,u.x};
    int steps=MAX(1,(int)ceilf(span/.22f));
    for(int sign=-1;sign<=1;++sign){
        if((sign==1&&!(flags&1))||(sign==-1&&!(flags&2)))continue;
        for(int i=0;i<=steps;++i){simd_float2 p=simd_mix(a,b,(float)i/steps)+side*(sign*.68f);
            NSNumber *floor=[city groundSurfaceAt:p];HCheck(floor&&![city blocks:p radius:.24f altitude:floor.floatValue travelHeight:nil]);(*samples)++;
        }
    }
}
int main(int argc,char **argv){@autoreleasepool{
    HCheck(argc==5);FSSetGame(@"HarborDistrict");
    NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*spec=[NSURL fileURLWithPath:@(argv[2])],*out=[NSURL fileURLWithPath:@(argv[3]) isDirectory:YES];
    NSString *mode=@(argv[4]);HCheck([@[@"view",@"walk",@"live",@"liveLong",@"liveBench"] containsObject:mode]);
    NSDictionary *receipt=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:spec] options:0 error:nil];
    NSArray *sites=receipt[@"terminalWaiting"];HCheck(sites.count==1);NSDictionary *site=sites[0];
    simd_float2 ingress=TerminalPoint(site[@"entry"]);
    HCheck([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:nil]);
    SCNScene*scene=SCNScene.scene;SCNNode*cam=SCNNode.node;[scene.rootNode addChildNode:cam];
    WorldScene*gallery=[[WorldScene alloc]initWithParent:scene.rootNode];
    __attribute__((objc_precise_lifetime)) HSession *session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:cam parent:scene.rootNode worldScene:gallery];
    HWorld*w=[session valueForKey:@"game"];HRenderer*v=[session valueForKey:@"renderer"];HCheck(w&&v&&w.ambientPopulationEnabled&&w.transitSchedulePilotEnabled);
    HCheck([w.city groundSurfaceAt:ingress]&&![w.city blocks:ingress radius:.38f altitude:-INFINITY travelHeight:nil]);
    [w.player enter:HActivityOnFoot vehicle:nil at:ingress];w.player.yaw=w.cameraYaw=HBearing(LC2(0,1));
    for(int i=0;i<180;++i)Step(w,(HarborInput){0});
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();HCheck(device);
    SCNRenderer*r=[SCNRenderer rendererWithDevice:device options:nil];r.scene=scene;r.pointOfView=cam;HCheck(r);
    if([mode isEqual:@"view"]){
        simd_float2 eye=ingress+LC2(-3,-8);float y=[w.city surface:eye from:nil]+5.5f;
        HCheck(![w.city blocks:eye radius:.20f altitude:y travelHeight:nil]);
        NativeView(r,v,w,cam,out,@"same-public-entrance.jpg",(simd_float3){eye.x,y,eye.y},(simd_float3){903,1.20f,944});
        // A second matched actual camera from the original dry shore
        // exposes the land-to-water deck rather than the seating alone.
        NSDictionary *shore=site[@"pier"];
        simd_float2 center=TerminalPoint(shore[@"point"]);float angle=[shore[@"yaw"] floatValue];
        simd_float2 forward={sinf(angle),cosf(angle)},side={-forward.y,forward.x};
        simd_float2 shoreEye=center-forward*21.5f-side*8.f;
        float shoreY=[w.city surface:shoreEye from:nil]+6.5f;
        HCheck([w.city contains:shoreEye margin:.20f]&&![w.city blocks:shoreEye radius:.20f altitude:shoreY travelHeight:nil]);
        NativeView(r,v,w,cam,out,@"same-real-shore-edge.jpg",(simd_float3){shoreEye.x,shoreY,shoreEye.y},(simd_float3){center.x,.45f,center.y});
        return 0;
    }
    NSDictionary *packet=w.city.pedestrianNetwork,*tail=packet[@"visitOnly"];HCheck(tail);
    HWalkNetwork *network=[[HWalkNetwork alloc]initWithData:packet city:w.city];HCheck(network);
    NSData *data=[network valueForKey:@"nodes"];const simd_float2 *points=data.bytes;NSUInteger count=data.length/sizeof(*points);
    int first=[tail[@"first"] intValue],end=[tail[@"end"] intValue],anchor=[site[@"anchor"] intValue];HCheck(first>0&&anchor<first&&end<=count);
    NSMutableDictionary *parents=[NSMutableDictionary dictionary];NSUInteger samples=0;
    for(NSArray *edge in site[@"links"]){
        NSUInteger a=[edge[0] unsignedIntegerValue],b=[edge[1] unsignedIntegerValue],flags=[edge[2] unsignedIntegerValue];
        HCheck(a<count&&b<count&&b>=first&&b<end&&a<b&&!parents[@(b)]&&flags<4);
        parents[@(b)]=@(a);CheckLand(w.city,points[a],points[b],flags,&samples);
    }
    HCheck(parents.count==end-first);
    NSDictionary *pier=site[@"pier"];simd_float2 center=TerminalPoint(pier[@"point"]);float yaw=[pier[@"yaw"] floatValue];
    simd_float2 along={sinf(yaw),cosf(yaw)},land=center-along*14.5f;
    NSUInteger deckOnly=0,deckSamples=0;
    for(int i=0;i<=130;++i){
        simd_float2 p=land+along*(29.f*i/130);NSNumber *deck=[w.city deckSurfaceAt:p elevation:.13f tolerance:.20f];
        HCheck(deck&&fabsf(deck.floatValue-.13f)<.061f&&![w.city blocks:p radius:.24f altitude:deck.floatValue travelHeight:deck]);
        deckOnly+=![w.city groundSurfaceAt:p];deckSamples++;
    }
    HCheck(deckOnly>40);printf("ACTUAL TERMINAL GEOMETRY %lu native dry footway samples, %lu deck profile contacts, %lu water-only deck supports, original logical residents %lu\n",(unsigned long)samples,(unsigned long)deckSamples,(unsigned long)deckOnly,(unsigned long)network.logicalCount);
    NSDictionary *goals=[NSDictionary dictionaryWithObjects:site[@"visits"] forKeys:[site[@"visits"] valueForKey:@"node"]];
    if([mode isEqual:@"walk"]){
        NSNumber *shore=nil;float distance=0,best=-INFINITY;
        for(NSNumber *key in goals){simd_float2 p=points[key.intValue];float x=simd_dot(p-land,along);if(x>best){best=x;shore=key;}}
        HCheck(shore);NSMutableArray *back=[NSMutableArray array];
        for(NSNumber *node=shore;node.intValue!=anchor;node=parents[node]){HCheck(node&&parents[node]);[back addObject:HBox(points[node.intValue])];}
        NSArray<NSValue*> *path=[[back reverseObjectEnumerator] allObjects];HCheck(Walk(w,path,&distance));
        NSMutableArray *deckWalk=[NSMutableArray array];
        for(int i=0;i<=6;++i)[deckWalk addObject:HBox(land+along*(4.4f*i))];
        HCheck(Walk(w,deckWalk,&distance));HCheck(fabsf(w.playerBase-.13f)<.22f&&simd_distance(w.player.position,land+along*26.4f)<.32f);
        NativeView(r,v,w,cam,out,@"real-player-on-pier.jpg",(simd_float3){center.x-6,5.0f,center.y-8},(simd_float3){w.player.position.x,1.0f,w.player.position.y});
        HCheck(Walk(w,[[deckWalk reverseObjectEnumerator] allObjects],&distance));
        HCheck(Walk(w,back,&distance)&&Walk(w,@[HBox(ingress)],&distance));
        printf("PASS: actual player input walked through every original/new dry connector onto the supported liner deck and back, %.2fm physical movement, no position changes after ingress.\n",distance);return 0;
    }
    // Same native world, normal scheduling. A valid witness must begin on
    // an original public node, preserve the same goal and actual walking,
    // dwell at the real fitted leaf, then leave under ordinary agenda.
    NSMutableDictionary<NSString*,HVisitTrail*> *trails=[NSMutableDictionary dictionary];
    NSMutableSet<NSString*> *arrivals=[NSMutableSet set],*departures=[NSMutableSet set];NSUInteger photos=0;
    NSMutableSet<NSString*> *selected=[NSMutableSet set],*observed=[NSMutableSet set];
    BOOL needSeat=[mode isEqual:@"liveBench"];int horizon=([mode isEqual:@"liveLong"]||needSeat)?1200:600;
    NSMutableDictionary<NSNumber*,NSArray*> *benchRows=[NSMutableDictionary dictionary];
    for(NSArray *row in packet[@"benchSeating"][@"anchors"])if(goals[row[0]])benchRows[row[0]]=row;
    if(needSeat)HCheck(benchRows.count==2);
    NSMutableSet<NSString*> *completedSeats=[NSMutableSet set];
    for(int tick=0;tick<=horizon*60;++tick)@autoreleasepool{
        if(tick)Step(w,(HarborInput){0});
        // Check the actual seat lifecycle at 60Hz so the precise first
        // standing return isn't missed by the ordinary 10Hz route census.
        if(needSeat)for(HPerson *p in w.npcs){
            HVisitTrail *trail=trails[p.identifier];if(!trail.arrived||trail.departed||trail.lostContinuity||trail.benchReturned)continue;
            NSArray *row=benchRows[@(trail.goal)];if(!row)continue;
            if(trail.benchIdentity){
                HCheck(p==trail.benchIdentity&&tick==trail.benchLastTick+1);
                float step=simd_distance(trail.benchLastPosition,p.position);HCheck(step<.14f);
                trail.benchMaxStep=fmaxf(trail.benchMaxStep,step);trail.benchLastPosition=p.position;trail.benchLastTick=tick;
            }
            if(p.benchProgress){
                HCheck(p.agenda.goal==trail.goal&&p.agenda.completedTrips==trail.arrivalTrips&&p.benchFixture.unsignedIntegerValue==[row[1] unsignedIntegerValue]&&p.benchFloor&&fabsf(p.benchFloor.floatValue-[row[3] floatValue])<.025f);
                HBenchMotion *clip=HBenchMotionForAppearance(p.appearance);HCheck(clip&&clip.frames>1);
                float phase=p.benchProgress.floatValue,frame=phase*(clip.frames-1);
                HCheck(phase>=0&&phase<=1);
                if(trail.benchSamples&&phase+1e-4f<trail.benchLastPhase){
                    float previous=trail.benchLastPhase*(clip.frames-1);
                    // The native action intentionally repeats its original
                    // captured seated-idle subrange, never its lowering or rising.
                    HCheck(trail.benchIdle&&previous>=clip.idleEnd-.501f&&previous<=clip.idleEnd+.001f&&frame>=clip.idleStart-.001f&&frame<=clip.idleStart+.501f);
                }
                if(!trail.benchIdentity){trail.benchIdentity=p;trail.benchLastTick=tick;trail.benchLastPosition=p.position;}
                HCheck(p==trail.benchIdentity);trail.benchSamples++;trail.benchLastPhase=phase;
                if(!trail.benchLowering&&frame>.15f*clip.idleStart&&frame<.85f*clip.idleStart){TerminalSeatCapture(r,v,w,cam,out,p,trail,row,@"lowering");trail.benchLowering=YES;}
                if(!trail.benchIdle&&frame>=clip.idleStart&&frame<=clip.idleEnd){TerminalSeatCapture(r,v,w,cam,out,p,trail,row,@"seated");trail.benchIdle=YES;}
                float riseLength=clip.frames-1-clip.idleEnd;
                if(!trail.benchRising&&frame>clip.idleEnd+.15f*riseLength&&frame<clip.idleEnd+.85f*riseLength){TerminalSeatCapture(r,v,w,cam,out,p,trail,row,@"rising");trail.benchRising=YES;}
            }else if(trail.benchRising&&trail.benchLastPhase>.90f&&simd_distance(p.position,trail.goalPoint)<.045f){
                HCheck(p==trail.benchIdentity&&p.agenda.goal==trail.goal&&p.agenda.completedTrips==trail.arrivalTrips&&trail.benchSamples>60&&trail.benchLowering&&trail.benchIdle&&!p.benchFixture&&!p.benchFloor);
                TerminalSeatCapture(r,v,w,cam,out,p,trail,row,@"standing-return");
                trail.benchReturned=YES;[completedSeats addObject:p.identifier];
                printf("ACTUAL TERMINAL SEAT RETURN %s original goal%ld fixture%lu real simultaneous action ticks%lu max physical tick%.4f, same native model\n",p.identifier.UTF8String,(long)trail.goal,(unsigned long)[row[1] unsignedIntegerValue],(unsigned long)trail.benchSamples,trail.benchMaxStep);
            }
        }
        if(tick%6)continue;
        for(HPerson *p in w.npcs)if(p.activity==HActivityOnFoot&&p.agenda&&p.agenda.seed>=0&&p.agenda.seed<first&&[p.identifier hasPrefix:@"resident-"]){
            HWalkAgenda *a=p.agenda;HVisitTrail *trail=trails[p.identifier];NSDictionary *goal=goals[@(a.goal)];
            if(goal){
                NSString *key=[NSString stringWithFormat:@"%@:%ld",p.identifier,(long)a.goal];
                HPatrol *path=p.patrol;
                if(![selected containsObject:key]){
                    [selected addObject:key];
                    printf("TERMINAL SELECT %s seed%ld goal%ld %s t%.2f physical %.2f %.2f fromNode%ld current%ld goalDistance%.2f dwell%d\n",
                        p.identifier.UTF8String,(long)a.seed,(long)a.goal,[goal[@"kind"] UTF8String],w.elapsed,p.position.x,p.position.y,
                        (long)a.lastNode,(long)a.current,simd_distance(p.position,points[a.goal]),a.dwelling);
                }
                if(tick%(30*60)==0){
                    simd_float2 aim=path&&path.next>=0&&path.next<(NSInteger)path.route.count?HVec(path.route[path.next]):p.position;
                    printf("TERMINAL PROGRESS %s t%.2f pos%.3f %.3f speed%.3f age%.2f lastNode%ld next%ld/%lu target%.3f %.3f wait%d retreat%ld dwell%d\n",
                        p.identifier.UTF8String,w.elapsed,p.position.x,p.position.y,p.speed,a.blockedAge,(long)a.lastNode,
                        (long)path.next,(unsigned long)path.route.count,aim.x,aim.y,path.waiting,(long)a.retreat,a.dwelling);
                }
            }
            if(trail&&trail.arrived){
                if(!trail.departed&&!trail.lostContinuity){
                    if(tick-trail.lastTick>6||(simd_distance(trail.last,p.position)>.30f&&!(trail.benchIdentity==p&&trail.benchLastTick==tick)))trail.lostContinuity=YES;
                    else{
                        trail.last=p.position;trail.lastTick=tick;
                        if(a.dwelling&&a.visiting&&a.goal==trail.goal)trail.dwellSeconds+=.1f;
                        if(!a.dwelling&&p.speed>.05f&&simd_distance(p.position,trail.goalPoint)>2.f&&trail.dwellSeconds>=1.f){
                            trail.departed=YES;[departures addObject:p.identifier];
                            printf("ACTUAL TERMINAL LEAVE %s t%.2f same seed%ld observed dwell%.2fs physical position %.2f %.2f\n",p.identifier.UTF8String,w.elapsed,(long)a.seed,trail.dwellSeconds,p.position.x,p.position.y);
                        }
                    }
                }
                continue;
            }
            if(!goal){[trails removeObjectForKey:p.identifier];continue;}
            if(trail&&(trail.goal!=a.goal||tick-trail.lastTick>6||simd_distance(trail.last,p.position)>.30f)){
                printf("TERMINAL OBSERVATION RESET %s t%.2f goal%ld→%ld gap%ld travel%.3f walked%.2f\n",
                    p.identifier.UTF8String,w.elapsed,(long)trail.goal,(long)a.goal,(long)(tick-trail.lastTick),simd_distance(trail.last,p.position),trail.distance);
                [trails removeObjectForKey:p.identifier];trail=nil;
            }
            if(!trail){
                if(a.dwelling||a.lastNode>=first||simd_distance(points[a.goal],p.position)<6)continue;
                trail=[HVisitTrail new];trail.start=trail.last=p.position;trail.goal=a.goal;trail.goalPoint=points[a.goal];trail.lastTick=tick;trails[p.identifier]=trail;[observed addObject:p.identifier];
            }else{
                trail.distance+=simd_distance(trail.last,p.position);trail.last=p.position;trail.lastTick=tick;
            }
            if(!a.dwelling||!a.visiting||a.lastNode!=a.goal||a.current!=a.goal||simd_distance(p.position,trail.goalPoint)>.10f||trail.distance<6.f)continue;
            trail.arrived=YES;trail.arrivalTime=w.elapsed;trail.arrivalTrips=p.agenda.completedTrips;[arrivals addObject:p.identifier];
            printf("ACTUAL TERMINAL VISIT %s seed%ld goal%ld %s t%.2f start %.2f %.2f walked%.2fm real dwell %.3f %.3f\n",p.identifier.UTF8String,(long)a.seed,(long)a.goal,[goal[@"kind"] UTF8String],w.elapsed,trail.start.x,trail.start.y,trail.distance,p.position.x,p.position.y);
            if(photos<4&&EventView(r,v,w,cam,out,[NSString stringWithFormat:@"real-terminal-visitor-%lu.jpg",(unsigned long)photos],p))photos++;
        }
        if(arrivals.count>=2&&departures.count>=1&&photos>=1&&(!needSeat||completedSeats.count>=1))break;
    }
    printf("ACTUAL TERMINAL WITNESS horizon%ds distinct goal selections%lu continuously observed original origins%lu arrived%lu departed%lu photos%lu at%.2fs\n",horizon,(unsigned long)selected.count,(unsigned long)observed.count,(unsigned long)arrivals.count,(unsigned long)departures.count,(unsigned long)photos,w.elapsed);
    printf("ACTUAL TERMINAL SEATED COMPLETE %lu original visitors\n",(unsigned long)completedSeats.count);
    HCheck(arrivals.count>=2&&departures.count>=1&&photos>=1&&(!needSeat||completedSeats.count>=1));return 0;
}}
