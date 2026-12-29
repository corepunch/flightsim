#import "BreachWorldEvents.h"
#import "ActionBindings.h"
#include <math.h>

typedef struct { WTMover definition; WTMoverState state; } DoorState;

static bool ReadFinite(id n,double low,double high,double *out) {
    if(![n isKindOfClass:NSNumber.class])return false;
    double v=[n doubleValue]; if(!isfinite(v)||v<low||v>high)return false;
    *out=v; return true;
}
static bool ReadU32(id n,uint32_t max,uint32_t *out) {
    double v; if(!ReadFinite(n,0,max,&v)||v!=trunc(v))return false;
    *out=(uint32_t)v; return true;
}
static bool ReadMillimetres(id a,WTPoint *out) {
    if(![a isKindOfClass:NSArray.class]||[a count]!=3)return false;
    int32_t k[3]; for(int i=0;i<3;i++) {
        double v; if(!ReadFinite(a[i],INT32_MIN,INT32_MAX,&v)||v!=trunc(v))return false;
        k[i]=(int32_t)v;
    }
    *out=(WTPoint){k[0],k[1],k[2]}; return true;
}
static bool ValidName(id s) { return [s isKindOfClass:NSString.class]&&[s length]>0; }
static WTPoint CellPoint(const BreachTacticsMap *map,BreachTacticsCell c) {
    return (WTPoint){(int32_t)llround(1000.*(map->originX + c.x*BreachTacticsCellMeters)),
                     (int32_t)llround(1000.*BreachGroundHeight(map,c))+1000,
                     (int32_t)llround(1000.*(map->originZ + c.z*BreachTacticsCellMeters))};
}
static WTPoint ActorCenter(const BreachTacticsMap *m,GridCell a,int side) {
    WTPoint p=CellPoint(m,a);int32_t d=(int32_t)lroundf(1000*BreachFootprintOffset(side));
    p.x+=d;p.z+=d;return p;
}
static bool BodyBlocksDoor(const BreachTacticsMap *map,BreachTacticsUnit unit,WTBox old,WTBox next) {
    int n=BreachFootprintSide(unit);
    WTPoint p=ActorCenter(map,unit.cell,n);
    int half=n==1?325:(int)lroundf(500*n*BreachTacticsCellMeters);
    WTPoint q={p.x-(next.min.x-old.min.x),p.y-(next.min.y-old.min.y),p.z-(next.min.z-old.min.z)};
    return WTMoverTrace(old,p,q,(WTPoint){-half,-1000,-half},(WTPoint){half,820,half},NULL);
}
static int CompareU32(const void *p,const void *q) {
    uint32_t a=*(const uint32_t*)p,b=*(const uint32_t*)q; return (a>b)-(a<b);
}
@interface BreachWorldEvents ()
- (void)commitFrom:(BreachTacticsCell)origin steps:(const BreachTacticsCell *)steps count:(int)count
             actor:(int)actor game:(BreachTactics *)game;
- (void)advanceIn:(BreachTactics *)game;
- (void)dispatch:(WTEvent)event;
@end
static void Dispatch(void *ctx,WTEvent event) { [(__bridge BreachWorldEvents *)ctx dispatch:event]; }

@implementation BreachWorldEvents {
    WTWorld *_world; NSData *_initial;
    NSMutableData *_doorBytes,*_move,*_sight;
    const uint8_t *_baseMove,*_baseSight;
    BreachTacticsMap *_map;
    NSArray<NSString *> *_surfaces;
    NSDictionary<NSNumber *,FSBoundActions> *_plans;
    NSUInteger _doorCount;
    uint64_t _tick;
    uint16_t _pending;
    NSData *_waveMasks;
    uint64_t _layout;
}
- (void)dealloc { WTWorldDestroy(_world); }
- (instancetype)initWithDocument:(NSDictionary *)doc battlefield:(NSDictionary *)field map:(BreachTacticsMap *)map {
    if(!(self=[super init]))return nil;
    if(!map||map->width<1||map->width>BreachTacticsMaxWidth||map->height<1||map->height>BreachTacticsMaxHeight||
       map->levels!=1||map->unitCount<1||map->unitCount>BreachTacticsMaxUnits||!map->edgeMask||
       !isfinite(map->originX)||!isfinite(map->originZ)||fabs(map->originX)>1000000||fabs(map->originZ)>1000000||
       ![doc isKindOfClass:NSDictionary.class]||![doc[@"schema"] isEqual:@1])return nil;
    NSArray *doors=doc[@"doors"],*waves=doc[@"waves"],*plans=doc[@"targets"],*vol=doc[@"volumes"];
    for(id a in @[doors?:NSNull.null,waves?:NSNull.null,plans?:NSNull.null,vol?:NSNull.null])
        if(![a isKindOfClass:NSArray.class]||[a count]>1024)return nil;
    if(!plans.count||!vol.count)return nil;
    NSArray *gates=field[@"route"][@"gates"],*groups=field[@"tactics"][@"encounters"];
    if(![gates isKindOfClass:NSArray.class]||![groups isKindOfClass:NSArray.class])return nil;
    _map=map; _doorCount=doors.count; _doorBytes=[NSMutableData dataWithLength:doors.count*sizeof(DoorState)];
    DoorState *ds=_doorBytes.mutableBytes;
    NSMutableArray *surfaces=[NSMutableArray new];
    NSMutableDictionary *doorIDs=[NSMutableDictionary new],*waveMasks=[NSMutableDictionary new];
    for(NSUInteger i=0;i<doors.count;i++) {
        NSDictionary *d=doors[i]; if(![d isKindOfClass:NSDictionary.class]||!ValidName(d[@"name"])||doorIDs[d[@"name"]]||!ValidName(d[@"surface"]))return nil;
        uint32_t gate,height,depth,duration,base=0; WTPoint travel;
        if((map->elevation||d[@"baseMM"])&&!ReadU32(d[@"baseMM"],100000,&base))return nil;
        if(!ReadU32(d[@"gate"],UINT32_MAX,&gate)||gate>=gates.count||!ReadU32(d[@"heightMM"],100000,&height)||!height||
           !ReadU32(d[@"depthMM"],100000,&depth)||!depth||!ReadU32(d[@"durationTicks"],UINT16_MAX,&duration)||!duration||!ReadMillimetres(d[@"travelMM"],&travel))return nil;
        NSArray *g=gates[gate]; if(![g isKindOfClass:NSArray.class]||g.count<5)return nil;
        double x,z,nx,nz,half;
        if(!ReadFinite(g[0],-1000000,1000000,&x)||!ReadFinite(g[1],-1000000,1000000,&z)||
           !ReadFinite(g[2],-1,1,&nx)||!ReadFinite(g[3],-1,1,&nz)||!ReadFinite(g[4],0.001,1000,&half)||
           !((fabs(nx)==1&&nz==0)||(nx==0&&fabs(nz)==1)))return nil;
        double hx=nz?half*1000:depth*.5,hz=nx?half*1000:depth*.5;
        if(map->elevation){
            // A mover in an elevated map needs a flat threshold. Probe both
            // sides of its full lane against the same authoritative deck.
            bool hasCrossing=false;
            int stepX=nx!=0,stepZ=nz!=0;
            GridDirection forward=stepX?GridEast:GridSouth,back=stepX?GridWest:GridNorth;
            for(int j=0;j<map->height;j++)for(int i=0;i<map->width;i++){
                double dx=map->originX+i*BreachTacticsCellMeters-x;
                double dz=map->originZ+j*BreachTacticsCellMeters-z;
                if(fabs(nx?dx:dz)>BreachTacticsCellMeters || fabs(nx?dz:dx)>=half)continue;
                GridCell c={i,j,0};
                BreachTacticsTile tile=BreachTacticsTileAt(map,c);
                if(tile!=BreachTacticsFloor&&tile!=BreachTacticsExit)continue;
                if(lroundf(1000*BreachGroundHeight(map,c))!=base)return nil;
                double axial=stepX?dx:dz;
                if(axial>=0 || axial+BreachTacticsCellMeters<0)continue;
                GridCell other={i+stepX,j+stepZ,0};
                BreachTacticsTile opposite=BreachTacticsTileAt(map,other);
                if(opposite!=BreachTacticsFloor&&opposite!=BreachTacticsExit)continue;
                if(!(map->edgeMask[j*map->width+i]&(1u<<forward))&&
                   !(map->edgeMask[other.z*map->width+other.x]&(1u<<back)))hasCrossing=true;
            }
            if(!hasCrossing)return nil;
        }
        WTMover m={{{(int32_t)llround(x*1000-hx),(int32_t)base,(int32_t)llround(z*1000-hz)},
                    {(int32_t)llround(x*1000+hx),(int32_t)(base+height),(int32_t)llround(z*1000+hz)}},travel,(uint16_t)duration};
        if(llabs((long long)travel.x)>1000000000||llabs((long long)travel.y)>1000000000||llabs((long long)travel.z)>1000000000||!WTMoverValid(&m))return nil;
        ds[i].definition=m; doorIDs[d[@"name"]]=@(i); [surfaces addObject:d[@"surface"]];
    }
    uint16_t held=0;
    for(id w in waves) {
        uint32_t k; if(![w isKindOfClass:NSDictionary.class]||!ValidName(w[@"name"])||waveMasks[w[@"name"]]||
                          !ReadU32(w[@"encounter"],UINT32_MAX,&k)||k>=groups.count)return nil;
        NSArray *cells=groups[k]; if(![cells isKindOfClass:NSArray.class])return nil;
        uint16_t mask=0;
        for(id cell in cells) {
            WTPoint p; if(!ReadMillimetres(cell,&p))return nil;
            uint16_t slot=0;
            for(int i=0;i<map->unitCount;i++) {
                BreachTacticsUnit u=map->starts[i];
                if(u.enemy&&u.cell.x==p.x&&u.cell.z==p.y&&u.cell.level==p.z)slot=(uint16_t)(1u<<i);
            }
            if(!slot||(mask&slot))return nil;
            mask|=slot;
        }
        if(!mask||(mask&held))return nil;
        waveMasks[w[@"name"]]=@(mask); held|=mask;
    }
    NSMutableData *maskBytes=[NSMutableData dataWithLength:waves.count*sizeof(uint16_t)];
    uint16_t *maskList=maskBytes.mutableBytes; for(NSUInteger i=0;i<waves.count;i++)maskList[i]=[waveMasks[waves[i][@"name"]] unsignedShortValue];
    _waveMasks=maskBytes;
    FSActionBindings *actions=[FSActionBindings new];
    [actions registerName:@"open" handler:^(id argument,id owner){
        NSNumber *slot=argument; BreachWorldEvents *ctx=owner;
        DoorState *d=(DoorState*)ctx->_doorBytes.mutableBytes+slot.unsignedIntegerValue;
        WTMoverSetGoal(&d->definition,&d->state,true);
    }];
    [actions registerName:@"close" handler:^(id argument,id owner){
        NSNumber *slot=argument; BreachWorldEvents *ctx=owner;
        DoorState *d=(DoorState*)ctx->_doorBytes.mutableBytes+slot.unsignedIntegerValue;
        WTMoverSetGoal(&d->definition,&d->state,false);
    }];
    [actions registerName:@"spawn" handler:^(id value,id owner){ BreachWorldEvents *ctx=owner;ctx->_pending|=[value unsignedShortValue]; }];
    NSMutableDictionary *bound=[NSMutableDictionary new];
    NSMutableData *tid=[NSMutableData dataWithLength:plans.count*sizeof(uint32_t)];
    uint32_t *ids=tid.mutableBytes;
    for(NSUInteger i=0;i<plans.count;i++) {
        NSDictionary *t=plans[i]; uint32_t ident;
        if(![t isKindOfClass:NSDictionary.class]||!ReadU32(t[@"id"],UINT32_MAX,&ident)||!ident||bound[@(ident)])return nil;
        NSArray *seq=t[@"actions"]; if(![seq isKindOfClass:NSArray.class]||!seq.count)return nil;
        NSMutableArray *cooked=[NSMutableArray new];
        for(id step in seq) {
            if(![step isKindOfClass:NSDictionary.class]||[step count]!=1)return nil;
            NSString *key=[step allKeys].firstObject; id name=step[key]; if(!ValidName(key)||!ValidName(name))return nil;
            NSNumber *arg=[key isEqual:@"spawn"]?waveMasks[name]:doorIDs[name]; if(!arg)return nil;
            [cooked addObject:@{key:arg}];
        }
        FSBoundActions program=[actions bind:cooked error:NULL]; if(!program)return nil;
        bound[@(ident)]=program; ids[i]=ident;
    }
    qsort(ids,plans.count,sizeof(*ids),CompareU32);
    NSMutableData *vd=[NSMutableData dataWithLength:vol.count*sizeof(WTVolume)]; WTVolume *v=vd.mutableBytes;
    for(NSUInteger i=0;i<vol.count;i++) {
        id a=vol[i]; if(![a isKindOfClass:NSDictionary.class])return nil;
        uint32_t once;
        if(!ReadMillimetres(a[@"minMM"],&v[i].bounds.min)||!ReadMillimetres(a[@"maxMM"],&v[i].bounds.max)||
           !ReadU32(a[@"id"],UINT32_MAX,&v[i].id)||!ReadU32(a[@"target"],UINT32_MAX,&v[i].target)||
           !ReadU32(a[@"teamBits"],3,&v[i].teams)||!ReadU32(a[@"once"],1,&once)||
           !ReadU32(a[@"cooldownTicks"]?:@0,UINT32_MAX,&v[i].cooldownTicks)||
           !ReadU32(a[@"delayTicks"]?:@0,UINT32_MAX,&v[i].delayTicks))return nil;
        v[i].once=once;
    }
    _world=WTWorldCreate(v,vol.count,ids,plans.count); if(!_world)return nil;
    NSMutableData *initial=[NSMutableData dataWithLength:WTWorldSaveSize(_world)];
    if(!WTWorldSave(_world,initial.mutableBytes,initial.length))return nil;
    _initial=initial; _surfaces=surfaces.copy; _plans=bound.copy;
    // Publish only after every input and named action has been validated.
    // Bind snapshots to the resolved map, not just sensor IDs. Kept only as
    // an eight-byte layout tag; source JSON does not stay alive.
    NSData *canonical=[NSJSONSerialization dataWithJSONObject:@[doc,gates,groups,field[@"tactics"][@"units"]?:@[]] options:NSJSONWritingSortedKeys error:NULL];
    if(!canonical)return nil;
    _layout=UINT64_C(14695981039346656037);
    const uint8_t *bytes=canonical.bytes;
    for(NSUInteger i=0;i<canonical.length;i++)_layout=(_layout^bytes[i])*UINT64_C(1099511628211);
    // A wide-role revision changes the meaning of a saved door pose. Preserve
    // old one-cell layout IDs, but do not load a snapshot from another roster.
    for(int i=0;i<map->unitCount;i++)if(BreachFootprintSide(map->starts[i])>1){
        _layout=(_layout^i)*UINT64_C(1099511628211);
        _layout=(_layout^map->starts[i].role)*UINT64_C(1099511628211);
        _layout=(_layout^BreachFootprintSide(map->starts[i]))*UINT64_C(1099511628211);
    }
    if(map->elevation){
        _layout=(_layout^UINT64_C(0x484549474854))*UINT64_C(1099511628211);
        _layout=(_layout^map->width)*UINT64_C(1099511628211);
        _layout=(_layout^map->height)*UINT64_C(1099511628211);
        for(int i=0;i<map->width*map->height;i++)_layout=(_layout^map->elevation[i])*UINT64_C(1099511628211);
    }
    _baseMove=map->edgeMask; _baseSight=map->sightMask?:map->edgeMask;
    NSUInteger count=(NSUInteger)map->width*map->height;
    _move=[NSMutableData dataWithLength:count]; _sight=[NSMutableData dataWithLength:count];
    map->edgeMask=_move.bytes; map->sightMask=_sight.bytes; map->heldUnits=held;
    [self reset]; return self;
}
- (NSUInteger)doorCount { return _doorCount; }
- (WTBox)boundsForDoor:(NSUInteger)i {
    WTBox b={0}; if(i<_doorCount){const DoorState *d=(const DoorState*)_doorBytes.bytes+i;WTMoverBounds(&d->definition,d->state,&b);}return b;
}
- (NSString *)surfaceForDoor:(NSUInteger)i { return _surfaces[i]; }
- (void)refreshCollision {
    uint8_t *move=_move.mutableBytes,*sight=_sight.mutableBytes;
    memcpy(move,_baseMove,_move.length); memcpy(sight,_baseSight,_sight.length);
    for(NSUInteger d=0;d<_doorCount;d++) {
        WTBox b=[self boundsForDoor:d];
        // Limit work to the projected mover plus one cell on either side.
        int x0=MAX(0,(int)floor((b.min.x*.001-_map->originX)/BreachTacticsCellMeters)-2);
        int x1=MIN(_map->width-1,(int)ceil((b.max.x*.001-_map->originX)/BreachTacticsCellMeters)+2);
        int z0=MAX(0,(int)floor((b.min.z*.001-_map->originZ)/BreachTacticsCellMeters)-2);
        int z1=MIN(_map->height-1,(int)ceil((b.max.z*.001-_map->originZ)/BreachTacticsCellMeters)+2);
        for(int z=z0;z<=z1;z++)for(int x=x0;x<=x1;x++) {
            WTPoint p=CellPoint(_map,(GridCell){x,z,0}); size_t j=(size_t)z*_map->width+x;
            for(int k=0;k<2;k++) {
                GridDirection dir=k?GridSouth:GridEast;
                GridCell other={x+!k,z+k,0}; if(other.x>=_map->width||other.z>=_map->height)continue;
                WTPoint q=CellPoint(_map,other);
                if(WTMoverTrace(b,p,q,(WTPoint){-325,-1000,-325},(WTPoint){325,820,325},NULL))move[j]|=1u<<dir;
                if(WTMoverTrace(b,p,q,(WTPoint){0},(WTPoint){0},NULL))sight[j]|=1u<<dir;
            }
        }
    }
}
- (void)reset {
    WTWorldRestore(_world,_initial.bytes,_initial.length); _tick=0; _pending=0;
    DoorState *d=_doorBytes.mutableBytes; for(NSUInteger i=0;i<_doorCount;i++)d[i].state=(WTMoverState){0};
    [self refreshCollision];
}
- (NSDictionary *)checkpointFor:(const BreachTactics *)g {
    if(!g||g->map!=_map)return nil;
    NSMutableData *kernel=[NSMutableData dataWithLength:WTWorldSaveSize(_world)];
    if(!WTWorldSave(_world,kernel.mutableBytes,kernel.length))return nil;
    const DoorState *doors=_doorBytes.bytes;
    NSMutableData *poses=[NSMutableData dataWithLength:3*_doorCount];uint8_t *p=poses.mutableBytes;
    for(NSUInteger i=0;i<_doorCount;i++,p+=3) {
        p[0]=(uint8_t)doors[i].state.phase;p[1]=(uint8_t)(doors[i].state.phase>>8);p[2]=doors[i].state.direction+1;
    }
    return @{@"version":@1,@"layout":@(_layout),@"triggers":kernel.copy,@"doors":poses.copy,@"pending":@(_pending),@"held":@(g->heldUnits)};
}
- (BOOL)restoreCheckpoint:(NSDictionary *)save game:(const BreachTactics *)g {
    if(!g||g->map!=_map||![save isKindOfClass:NSDictionary.class]||![save[@"version"] isEqual:@1]||
       ![save[@"layout"] isEqual:@(_layout)]||![save[@"held"] isEqual:@(g->heldUnits)])return NO;
    uint32_t pending;if(!ReadU32(save[@"pending"],UINT16_MAX,&pending)||(pending&~g->heldUnits))return NO;
    const uint16_t *masks=_waveMasks.bytes;
    for(NSUInteger i=0;i<_waveMasks.length/2;i++)if((pending&masks[i])&&(pending&masks[i])!=masks[i])return NO;
    NSData *poses=save[@"doors"],*kernel=save[@"triggers"];
    if(![poses isKindOfClass:NSData.class]||poses.length!=3*_doorCount||![kernel isKindOfClass:NSData.class])return NO;
    const uint8_t *p=poses.bytes;DoorState *doors=_doorBytes.mutableBytes;
    for(NSUInteger i=0;i<_doorCount;i++,p+=3) {
        WTBox b;WTMoverState state={(uint16_t)(p[0]|(p[1]<<8)),(int8_t)(p[2]-1)};
        if(p[2]>2||(!state.phase&&state.direction<0)||(state.phase==doors[i].definition.duration&&state.direction>0)||
           !WTMoverBounds(&doors[i].definition,state,&b))return NO;
        for(int u=0;u<g->unitCount;u++)if(g->units[u].hp>0 && BreachFootprintSide(g->units[u])>1 &&
            BodyBlocksDoor(g->map,g->units[u],b,b))return NO;
    }
    if(!WTWorldRestore(_world,kernel.bytes,kernel.length))return NO;
    p=poses.bytes;for(NSUInteger i=0;i<_doorCount;i++,p+=3)
        doors[i].state=(WTMoverState){(uint16_t)(p[0]|(p[1]<<8)),(int8_t)(p[2]-1)};
    _tick=WTWorldTick(_world);_pending=(uint16_t)pending;[self refreshCollision];return YES;
}
- (void)dispatch:(WTEvent)e { FSBoundActions plan=_plans[@(e.target)]; plan(self); }
static bool Obstructed(void *ctx,WTBox old,WTBox next) {
    const BreachTactics *game=ctx;
    for(int i=0;i<game->unitCount;i++)if(game->units[i].hp>0 &&
        BodyBlocksDoor(game->map,game->units[i],old,next))return true;
    return false;
}
- (void)applyIn:(BreachTactics *)game {
    bool changed=false; DoorState *d=_doorBytes.mutableBytes;
    for(NSUInteger i=0;i<_doorCount;i++)changed|=WTMoverStep(&d[i].definition,&d[i].state,Obstructed,game);
    if(changed)[self refreshCollision];
    _pending&=game->heldUnits;
    const uint16_t *masks=_waveMasks.bytes;
    for(NSUInteger i=0;_pending&&i<_waveMasks.length/sizeof(*masks);i++)
        if((_pending&masks[i])==masks[i]&&BreachTacticsSpawnHeld(game,masks[i]))_pending&=~masks[i];
}
- (void)commitFrom:(GridCell)origin steps:(const GridCell *)steps count:(int)n actor:(int)actor game:(BreachTactics *)g {
    if(g->map!=_map||actor<0||actor>=g->unitCount||!steps||n<1||n>BreachTacticsMaxAP)return;
    if(_tick==UINT64_MAX)return;
    int side=BreachFootprintSide(g->units[actor]);
    ++_tick;
    for(int j=0;j<n;j++) {
        WTWorldMove(_world,(uint32_t)actor+1,g->units[actor].enemy?2:1,ActorCenter(_map,origin,side),ActorCenter(_map,steps[j],side),_tick,Dispatch,(__bridge void*)self);
        origin=steps[j];
    }
    [self applyIn:g]; // Each accepted order uses one physical collision pose.
}
- (void)advanceIn:(BreachTactics *)g {
    if(g->map!=_map||_tick==UINT64_MAX)return;
    WTWorldAdvance(_world,++_tick,Dispatch,(__bridge void*)self); [self applyIn:g];
}
@end

static void CommittedEnemyPath(void *ctx,BreachTactics *g,int actor,GridCell origin,const GridCell *steps,int n) {
    [(__bridge BreachWorldEvents *)ctx commitFrom:origin steps:steps count:n actor:actor game:g];
}
int BreachSessionMove(BreachWorldEvents *events,BreachTactics *g,int actor,GridCell to,GridCell *origin,GridCell *steps) {
    if(!events)return BreachTacticsCommitMove(g,actor,to,origin,steps);
    GridCell start,path[BreachTacticsMaxAP];if(!origin)origin=&start;if(!steps)steps=path;
    int n=BreachTacticsCommitMove(g,actor,to,origin,steps);
    if(n)[events commitFrom:*origin steps:steps count:n actor:actor game:g];
    return n;
}
int BreachSessionEndTurn(BreachWorldEvents *events,BreachTactics *g,BreachTacticsEnemyAction out[BreachTacticsMaxUnits]) {
    if(!events)return BreachTacticsResolveTurn(g,out);
    if(!g||g->status!=BreachTacticsPlaying)return 0;
    [events advanceIn:g];
    return BreachTacticsResolveTurnObserving(g,out,CommittedEnemyPath,(__bridge void*)events);
}
