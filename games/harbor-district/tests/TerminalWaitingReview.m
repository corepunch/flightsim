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
@property(nonatomic,readonly) HPerson *yieldTo;
@property(nonatomic,readonly) NSDictionary *nodesAt,*gates;
@end
@interface HWalkNetwork (TerminalTraceReadOnly)
- (nullable HPerson *)blocker:(HPerson *)person at:(simd_float2)point;
@end
@interface HVisitTrail : NSObject
@property(nonatomic) simd_float2 last,start,goalPoint;
@property(nonatomic) NSInteger goal,lastTick;
@property(nonatomic) float distance,arrivalTime,dwellSeconds;
@property(nonatomic) BOOL arrived,departed,lostContinuity;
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
    NSString *mode=@(argv[4]);HCheck([@[@"view",@"walk",@"live",@"liveLong",@"trace"] containsObject:mode]);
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
    if([mode isEqual:@"trace"]){
        // Passive causal census of the two actual upstream physical footway
        // knots measured in the original 1200-second ordinary observer.
        // Observer remains at the same actual entrance; no actor, agenda,
        // signal, collision, walk geometry or destination is changed.
        HWalkNetwork *live=[w valueForKey:@"walkNetwork"];HCheck(live);
        NSMutableSet<NSString*> *seen=[NSMutableSet set];
        for(int tick=0;tick<=350*60;++tick)@autoreleasepool{
            if(tick)Step(w,(HarborInput){0});if(tick%60)continue;
            for(HPerson *p in w.npcs)if(p.activity==HActivityOnFoot&&p.agenda&&p.patrol){
                simd_float2 pos=p.position;int site=simd_distance(pos,LC2(819.4f,935.2f))<5?0:simd_distance(pos,LC2(820,909.3f))<5?1:-1;
                if(site<0)continue;HWalkAgenda *a=p.agenda;HPatrol *path=p.patrol;
                NSInteger i=a.retreat>=0?a.retreat:path.next;if(i<0||i>=(NSInteger)path.route.count)continue;
                simd_float2 target=HVec(path.route[i]),d=target-pos;float length=simd_length(d);
                simd_float2 next=length>.001f?pos+d*(fminf(length,(a.retreat>=0?.85f:path.speed)/60)/length):pos;
                HPerson *blocker=[live blocker:p at:next];float gap=blocker?simd_distance(blocker.position,next):INFINITY;
                NSNumber *surface=[w.city groundSurfaceAt:next];
                BOOL wall=[w.city blocks:next radius:.24f altitude:[w.city surface:next from:nil] travelHeight:nil];
                printf("KNOT\t%d\t%d\t%s\t%ld\t%ld\t%.3f\t%.3f\t%.3f\t%.2f\t%ld\t%ld\t%ld\t%.3f\t%.3f\t%.3f\t%.3f\t%d\t%d\t%s\t%.3f\t%s\t%d\t%d\n",
                    tick,site,p.identifier.UTF8String,(long)a.seed,(long)a.goal,pos.x,pos.y,p.speed,a.blockedAge,(long)a.lastNode,(long)path.next,(long)a.retreat,target.x,target.y,next.x,next.y,path.waiting,path.crossing?[path.crossing allowsWalkingAt:w.elapsed]:1,
                    blocker?blocker.identifier.UTF8String:"-",gap,a.yieldTo?a.yieldTo.identifier.UTF8String:"-",surface!=nil,wall);
                NSString *key=[NSString stringWithFormat:@"%d/%@/%ld/%ld",site,p.identifier,(long)a.goal,(long)path.next];
                if([seen containsObject:key])continue;[seen addObject:key];
                printf("KNOT ROUTE %d %d %s last%ld next%ld",tick,site,p.identifier.UTF8String,(long)a.lastNode,(long)path.next);
                for(NSInteger j=MAX(0,path.next-2);j<MIN((NSInteger)path.route.count,path.next+9);++j){
                    simd_float2 q=HVec(path.route[j]);printf(" [%ld %.3f %.3f node=%ld gate=%d]",(long)j,q.x,q.y,(long)([a.nodesAt[@(j)] intValue]),a.gates[@(j)]!=nil);
                }
                puts("");
            }
        }
        printf("END PASSIVE TERMINAL UPSTREAM OBSERVATION 350s\n");return 0;
    }
    // Same native world, normal scheduling. A valid witness must begin on
    // an original public node, preserve the same goal and actual walking,
    // dwell at the real fitted leaf, then leave under ordinary agenda.
    NSMutableDictionary<NSString*,HVisitTrail*> *trails=[NSMutableDictionary dictionary];
    NSMutableSet<NSString*> *arrivals=[NSMutableSet set],*departures=[NSMutableSet set];NSUInteger photos=0;
    NSMutableSet<NSString*> *selected=[NSMutableSet set],*observed=[NSMutableSet set];
    int horizon=[mode isEqual:@"liveLong"]?1200:600;
    for(int tick=0;tick<=horizon*60;++tick)@autoreleasepool{
        if(tick)Step(w,(HarborInput){0});if(tick%6)continue;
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
                    if(tick-trail.lastTick>6||simd_distance(trail.last,p.position)>.30f)trail.lostContinuity=YES;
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
            trail.arrived=YES;trail.arrivalTime=w.elapsed;[arrivals addObject:p.identifier];
            printf("ACTUAL TERMINAL VISIT %s seed%ld goal%ld %s t%.2f start %.2f %.2f walked%.2fm real dwell %.3f %.3f\n",p.identifier.UTF8String,(long)a.seed,(long)a.goal,[goal[@"kind"] UTF8String],w.elapsed,trail.start.x,trail.start.y,trail.distance,p.position.x,p.position.y);
            if(photos<4&&EventView(r,v,w,cam,out,[NSString stringWithFormat:@"real-terminal-visitor-%lu.jpg",(unsigned long)photos],p))photos++;
        }
        if(arrivals.count>=2&&departures.count>=1&&photos>=1)break;
    }
    printf("ACTUAL TERMINAL WITNESS horizon%ds distinct goal selections%lu continuously observed original origins%lu arrived%lu departed%lu photos%lu at%.2fs\n",horizon,(unsigned long)selected.count,(unsigned long)observed.count,(unsigned long)arrivals.count,(unsigned long)departures.count,(unsigned long)photos,w.elapsed);
    HCheck(arrivals.count>=2&&departures.count>=1&&photos>=1);return 0;
}}
