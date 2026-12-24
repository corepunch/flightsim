#import "DCrewDuty.h"
#import "DHumanContact.h"
#import "Sandbox.h"
#import <math.h>

// Feet root is at the floor, same 0.32m half-width / 1.65m standing hull as
// player. The smaller floor probe verifies centre support before a hull trace.
static const simd_float3 DMin = {-.32f,.06f,-.32f}, DMax={.32f,1.65f,.32f};
static simd_float3 DVec(NSArray *a) { return (simd_float3){[a[0] floatValue],[a[1] floatValue],[a[2] floatValue]}; }
static BOOL DHull(id<WorldCollisionV1> c, simd_float3 a, simd_float3 b) {
    WorldTrace t=[c traceFrom:a to:b mins:DMin maxs:DMax purpose:WorldTraceMovement];
    return !t.startSolid && !t.hit;
}
static float DHorizontal(simd_float3 a, simd_float3 b) { return hypotf(a.x-b.x,a.z-b.z); }
static BOOL DGround(id<WorldCollisionV1> c, simd_float3 p, simd_float3 *out) {
    simd_float3 top=p+(simd_float3){0,.36f,0}, bottom=p-(simd_float3){0,.65f,0};
    simd_float3 mini={-.025f,0,-.025f}, maxi={.025f,.02f,.025f};
    WorldTrace t=[c traceFrom:top to:bottom mins:mini maxs:maxi purpose:WorldTraceMovement];
    if (!t.hit || t.startSolid || t.normal.y<.71f) return NO;
    float centre=top.y-(top.y-bottom.y)*t.fraction;
    // Support the footprint on a slope, not just its centre. Still require
    // the centre ray above, so a nearby ledge cannot invent a walkable floor.
    WorldTrace sole=[c traceFrom:top to:bottom mins:(simd_float3){-.28f,0,-.28f} maxs:(simd_float3){.28f,.02f,.28f} purpose:WorldTraceMovement];
    if (!sole.hit || sole.startSolid || sole.normal.y<.71f) return NO;
    float support=top.y-(top.y-bottom.y)*sole.fraction;
    if (fabsf(support-centre)>.18f) return NO;
    p.y=fmaxf(centre,support)+.02f;
    if (!DHull(c,p,p)) return NO;
    *out=p; return YES;
}

@interface DDutyPost : NSObject
@property(nonatomic,copy) NSString *key, *room;
@property(nonatomic) simd_float3 pos;
@property(nonatomic) float yaw;
@end
@implementation DDutyPost @end
@interface DDutyShift : NSObject
@property(nonatomic,strong) DPerson *person;
@property(nonatomic,copy) NSArray<NSString *> *goals;
@property(nonatomic,copy) NSArray<NSNumber *> *rest;
@property(nonatomic,copy) NSArray<NSString *> *path;
@property(nonatomic,copy) NSString *current;
@property(nonatomic) NSUInteger goalIndex, pathIndex;
@property(nonatomic) float remaining, preferredSpeed, hurrySpeed;
@property(nonatomic,copy) NSString *hurryGoal;
@end
@implementation DDutyShift @end

@implementation DCrewDuty {
    id<WorldCollisionV1> _collision;
    NSMutableDictionary<NSString *, DDutyPost *> *_posts;
    NSMutableDictionary<NSString *, NSMutableDictionary<NSString *,NSNumber *> *> *_links;
    NSMutableArray<DDutyShift *> *_shifts;

}
- (NSArray<DPerson *> *)people {
    return [_shifts valueForKey:@"person"];
}
- (BOOL)clearEdge:(DDutyPost *)a to:(DDutyPost *)b {
    float d=DHorizontal(a.pos,b.pos);
    // Use real hull and real centre support, not a ray through air over a pit.
    if (d<.01f || d>18.f || fabsf(a.pos.y-b.pos.y)>1.1f) return NO;
    int n=(int)ceilf(d/.40f); simd_float3 prev=a.pos;
    for (int i=1;i<=n;i++) {
        simd_float3 p=a.pos+(b.pos-a.pos)*((float)i/n), grounded;
        if (!DGround(_collision,p,&grounded) || fabsf(p.y-grounded.y)>.26f || fabsf(prev.y-grounded.y)>.29f
            || !DHull(_collision,prev,grounded)) return NO;
        prev=grounded;
    }
    return YES;
}
- (NSArray<NSString *> *)pathFrom:(NSString *)source to:(NSString *)target {
    if (!source || !target || !_posts[source] || !_posts[target]) return nil;
    NSMutableDictionary *distance=[NSMutableDictionary dictionaryWithObject:@0 forKey:source], *parent=[NSMutableDictionary dictionary];
    NSMutableSet *open=[NSMutableSet setWithArray:_posts.allKeys];
    while (open.count) {
        NSString *u=nil; float best=INFINITY;
        // Deterministic tie break (important for resume/review).
        for (NSString *key in [open.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
            NSNumber *d=distance[key]; if(d&&d.floatValue<best){best=d.floatValue;u=key;}
        }
        if (!u) break;
        if ([u isEqualToString:target]) {
            NSMutableArray *result=[NSMutableArray arrayWithObject:u];
            while (parent[u]) {u=parent[u];[result addObject:u];}
            return [[result reverseObjectEnumerator] allObjects];
        }
        [open removeObject:u];
        for (NSString *v in _links[u]) {
            float w=best+[_links[u][v] floatValue];
            if ([open containsObject:v] && (!distance[v] || w<[distance[v] floatValue])) {distance[v]=@(w);parent[v]=u;}
        }
    }
    return nil;
}
- (instancetype)initWithInterior:(NSString *)interior specification:(NSDictionary *)spec collision:(id<WorldCollisionV1>)collision {
    if (!(self=[super init])) return nil;
    _collision=collision; _posts=[NSMutableDictionary dictionary];_links=[NSMutableDictionary dictionary];_shifts=[NSMutableArray array];
    if (!collision) { _rejectedAssignments=[spec[@"crew"] count]; return self; }
    NSDictionary *posts=spec[@"posts"];
    for (NSString *key in [posts.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSDictionary *row=posts[key]; NSArray *p=row[@"pos"]; simd_float3 grounded;
        if (![p isKindOfClass:NSArray.class] || p.count!=3 || !DGround(collision,DVec(p),&grounded)) { _rejectedNodes++; NSLog(@"Crew %@ rejected unsupported post %@",interior,key); continue; }
        DDutyPost *node=[DDutyPost new];node.pos=grounded;node.key=key;node.room=row[@"room"]?:@"transit";node.yaw=[row[@"yaw"] floatValue]*(float)M_PI/180.f;
        _posts[key]=node;_links[key]=[NSMutableDictionary dictionary];
    }
    // Only the designer's meaningful door/aisle links are searched. Cut a
    // particular connection on any real obstruction; malformed input cannot
    // manufacture a path through a wall/console/airlock.
    for (NSArray *pair in spec[@"links"]) {
        if (![pair isKindOfClass:NSArray.class] || pair.count!=2) continue;
        DDutyPost *a=_posts[pair[0]],*b=_posts[pair[1]];
        if (!a||!b || ![self clearEdge:a to:b]) { NSLog(@"Crew %@ obstructed link %@",interior,pair); continue; }
        NSNumber *d=@(simd_distance(a.pos,b.pos));_links[a.key][b.key]=d;_links[b.key][a.key]=d;
    }
    NSMutableSet *owned=[NSMutableSet set];
    for (NSDictionary *row in spec[@"crew"]) {
        NSArray *goals=row[@"goals"], *rest=row[@"wait"];
        BOOL valid=goals.count>0 && goals.count==rest.count && row[@"id"] && row[@"role"] && row[@"appearance"];
        NSString *first=goals.firstObject;
        for (NSUInteger i=0;valid && i<goals.count;i++) {
            NSString *key=goals[i];
            valid=_posts[key]!=nil && ![owned containsObject:key] && [rest[i] floatValue]>=1.f;
            if (valid && goals.count>1) valid=[self pathFrom:key to:goals[(i+1)%goals.count]].count>1;
        }
        if (!valid) { _rejectedAssignments++; NSLog(@"Crew %@ rejected disconnected or invalid assignment %@",interior,row[@"id"]); continue; }
        [owned addObjectsFromArray:goals];
        DDutyShift *shift=[DDutyShift new];shift.goals=goals;shift.rest=rest;shift.current=first;shift.remaining=MAX(.35f,[row[@"startAfter"] floatValue]);
        shift.preferredSpeed=MIN(1.7f,MAX(.9f,[row[@"walkSpeed"] floatValue]));
        shift.hurryGoal=row[@"hurryGoal"];shift.hurrySpeed=MIN(4.f,MAX(1.9f,[row[@"hurrySpeed"] floatValue]));
        DPerson *npc=[DPerson new];npc.identifier=[NSString stringWithFormat:@"%@-duty-%@",interior,row[@"id"]];npc.appearance=row[@"appearance"];npc.role=row[@"role"];
        npc.dutyTask=[row[@"task"] isKindOfClass:NSString.class]?row[@"task"]:nil;
        npc.uniform=row[@"uniform"];
        npc.position=_posts[first].pos;npc.yaw=_posts[first].yaw;npc.crew=YES;npc.dutyRoom=_posts[first].room;npc.dutyDestination=first;npc.dutyState=@"working";npc.dutyVisits=1;
        shift.person=npc;[_shifts addObject:shift];
    }
    NSLog(@"Crew %@: %lu real hull posts, %lu assignments, %lu bad posts/%lu disconnected assignments",interior,(unsigned long)_posts.count,(unsigned long)_shifts.count,(unsigned long)_rejectedNodes,(unsigned long)_rejectedAssignments);
    return self;
}
- (BOOL)gapAt:(simd_float3)pos forPerson:(DPerson *)npc player:(DPerson *)player {
    // Ignore floor-separated actors; do not make a stair or doorway become an
    // invisible wall merely because a different deck contains an actor.
    if (player && DHumanHeightOverlap(pos.y,player.position.y) && DHorizontal(pos,player.position)<DHumanPairGap
        && DHorizontal(pos,player.position)<DHorizontal(npc.position,player.position)) return NO;
    for (DDutyShift *other in _shifts) {
        DPerson *p=other.person;if (p==npc || !DHumanHeightOverlap(p.position.y,pos.y)) continue;
        if (DHorizontal(pos,p.position)<DHumanCrewGap && DHorizontal(pos,p.position)<DHorizontal(npc.position,p.position)) return NO;
    }
    return YES;
}
- (void)step:(float)dt player:(DPerson *)player {
    if(dt<=0 || !isfinite(dt)) return; dt=MIN(dt,.10f);
    for (DDutyShift *shift in _shifts) {
        DPerson *npc=shift.person;
        if (!shift.path.count) {
            npc.speed=0;
            DDutyPost *work = _posts[shift.current];
            float face = work.yaw;
            npc.yaw += atan2f(sinf(face-npc.yaw),cosf(face-npc.yaw))*MIN(1.f,dt*7.f);
            if (shift.goals.count==1) continue; // actively staffed desk, not a patrol.
            if ((shift.remaining-=dt)>0) continue;
            NSUInteger next=(shift.goalIndex+1)%shift.goals.count; NSString *goal=shift.goals[next];
            NSArray *path=[self pathFrom:shift.current to:goal];
            if(path.count<2){shift.remaining=4.f;continue;}
            shift.goalIndex=next;shift.path=path;shift.pathIndex=1;
            npc.dutyState=@"travelling";npc.dutyDestination=goal;
        }
        DDutyPost *target=_posts[shift.path[shift.pathIndex]];
        simd_float3 delta=target.pos-npc.position;delta.y=0;float d=simd_length(delta);
        if (d<.008f) {
            shift.current=target.key; npc.dutyRoom=target.room;
            if (++shift.pathIndex>=shift.path.count) {
                shift.path=nil;npc.speed=0;npc.dutyState=@"working";npc.dutyVisits++;
                shift.remaining=[shift.rest[shift.goalIndex] floatValue] + .25f*(npc.dutyVisits%5);
            }
            // Turn toward the actual work surface, not a fixed sequence yaw.
            float yaw=shift.path.count?atan2f(delta.x,delta.z):target.yaw;
            npc.yaw+=atan2f(sinf(yaw-npc.yaw),cosf(yaw-npc.yaw))*MIN(1.f,dt*7.f);
            continue;
        }
        simd_float3 direction=delta/d;
        float wish=[npc.dutyDestination isEqualToString:shift.hurryGoal]?shift.hurrySpeed:shift.preferredSpeed;
        // Slow approaching corners/workstation. Long workroom traversals can
        // use the actual running clip, rather than sliding a walking pose.
        float desired=MIN(wish, MAX(.55f,d*3.1f));
        float v=MIN(desired,npc.speed+2.9f*dt), travel=MIN(d,v*dt);
        simd_float3 old=npc.position,next=old+direction*travel,grounded;
        // Carry the current floor elevation forward, never teleport to target.
        BOOL moving=DGround(_collision,next,&grounded) && fabsf(grounded.y-old.y)<.22f && DHull(_collision,old,grounded) && [self gapAt:grounded forPerson:npc player:player];
        if (!moving) {
            // Yield sideways only when there is a legal local floor and room.
            // This resolves face-to-face yielding in wide aisles without a warp.
            simd_float3 right={direction.z,0,-direction.x};
            for(int side=0;side<2&&!moving;side++) {
                simd_float3 p=old+simd_normalize(direction*.28f+right*(side?-.96f:.96f))*MIN(travel,.55f*dt);
                moving=DGround(_collision,p,&grounded) && fabsf(grounded.y-old.y)<.22f && DHull(_collision,old,grounded) && [self gapAt:grounded forPerson:npc player:player];
            }
        }
        if (moving) {
            npc.position=grounded;npc.speed=DHorizontal(old,grounded)/dt;
            simd_float3 motion=grounded-old;
            float yaw=atan2f(motion.x,motion.z);npc.yaw+=atan2f(sinf(yaw-npc.yaw),cosf(yaw-npc.yaw))*MIN(1.f,dt*9.f);
            npc.dutyState=@"travelling";
        } else { npc.speed=0;npc.dutyState=@"yielding"; }
    }
}
@end
