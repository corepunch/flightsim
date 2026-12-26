#import "../cgame/BreachBoard.h"

// Probe constraints affect the squad planner only. Enemies retain all routes.
typedef struct {
    GridSize size;
    int row, lane[BreachTacticsMaxWidth], probe;
    int open[BreachTacticsMaxPath], closed[BreachTacticsMaxPath];
} Plan;

static bool Walk(const void *ctx,GridCell from,GridCell to,GridDirection direction) {
    BreachTacticsTile t=BreachTacticsTileAt(ctx,to);
    return t==BreachTacticsFloor || t==BreachTacticsExit;
}

static void Distances(Plan *p,const BreachTacticsMap *map,const uint8_t *edges,int destination,int *dist) {
    uint8_t mask[BreachTacticsMaxPath];
    int prev[BreachTacticsMaxPath],queue[BreachTacticsMaxPath];
    memcpy(mask,edges,GridCellCount(p->size));
    for (int x=0;x<map->width;x++) if (p->probe && p->lane[x]!=p->probe) {
        int i=p->row*map->width+x;
        mask[i]|=1<<GridSouth;
        mask[i+map->width]|=1<<GridNorth;
    }
    GridSearch(p->size,mask,map->destinations[destination],GridCellCount(p->size),true,Walk,map,dist,prev,queue);
}

static int Cost(const Plan *p,GridCell c,bool opened) {
    int i=GridIndex(p->size,c),viaDoor=p->open[i],without=p->closed[i];
    if (viaDoor<0) return BreachTacticsMaxPath;
    if (opened || viaDoor==without) return viaDoor;
    return without<0 ? viaDoor+BreachTacticsDoorCost : MIN(without,viaDoor+BreachTacticsDoorCost);
}

static float Jitter(uint32_t *state) {
    *state=*state*747796405u+2891336453u;
    return (float)(*state>>8)/16777216.f;
}

static float Risk(const BreachTactics *g,GridCell at,const bool *seen) {
    float exposure=0;
    for (int i=0;i<g->unitCount;i++) if (seen[i]) {
        GridCell enemy=g->units[i].cell;
        exposure+=BreachTacticsShotDamage(g,enemy,at)*BreachTacticsHitChance(enemy,at)*.01f;
    }
    return exposure;
}

static NSDictionary *Run(const BreachTactics *initial,const Plan *mainPlan,const Plan *support,
                         uint32_t seed,int style,int limit,bool campaign) {
    BreachTactics g=*initial;
    g.shotSeed=seed;
    uint32_t policy=seed^0x59dceab1u;
    // Rush, balanced, cautious. Randomise near-ties independently of combat rolls.
    const float caution[]={.06f,.55f,1.3f}, fire[]={.43f,1.25f,1.85f};
    NSMutableArray *steps=[NSMutableArray array],*shots=[NSMutableArray array];
    NSMutableArray *advances=[NSMutableArray array];
    NSMutableArray *fireLines=campaign ? [NSMutableArray array] : nil;
    NSMutableArray *incoming=[NSMutableArray array],*protectedHits=[NSMutableArray array];
    int first=0,damage=0,played=0,crossed=0,casualties=0,eliminated=0,idleTurns=0;
    int targets=campaign ? g.map->destinationCount : 1;
    NSMutableArray *checkpoints=[NSMutableArray array];
    bool right[BreachTacticsMaxUnits]={0};
    int squad[BreachTacticsMaxUnits],count=0;
    for (int i=0;i<g.unitCount;i++) if (!g.units[i].enemy) {
        squad[count++]=i;
        [steps addObject:@(GridIndex(mainPlan->size,g.units[i].cell))];
    }
    // Keep the corporal on the direct approach. Assign escorts before shuffling initiative.
    if (support) for (int k=0;k<count/2;k++) {
        int pick=-1;
        for (int j=0;j<count;j++) {
            int i=squad[j];
            if (i==g.map->corporal || right[i]) continue;
            if (pick<0 || g.units[i].cell.x>g.units[pick].cell.x) pick=i;
        }
        right[pick]=true;
    }
    while (g.destinationIndex<targets && g.status==BreachTacticsPlaying && g.turn<=limit) {
        played=g.turn;
        bool acted=false;
        for (int i=count-1;i>0;i--) {
            int k=(int)(Jitter(&policy)*(i+1)),temp=squad[k];
            squad[k]=squad[i]; squad[i]=temp;
        }
        for (int j=0;j<count && g.destinationIndex<targets;j++) {
            int u=squad[j];
            BreachTacticsUnit *actor=&g.units[u];
            int past[BreachTacticsMaxAP],n=0;
            while (actor->hp && actor->ap && g.destinationIndex<targets) {
                const Plan *p=right[u] ? support : &mainPlan[g.destinationIndex];
                const int destination=g.destinationIndex;
                GridCell here=actor->cell,next=here;
                int index=GridIndex(p->size,here),target=-1;
                bool seen[BreachTacticsMaxUnits]={0};
                float best=0;
                for (int e=0;e<g.unitCount;e++) if (g.units[e].enemy && g.units[e].hp) {
                    GridCell at=g.units[e].cell;
                    for (int a=0;a<count && !seen[e];a++) {
                        BreachTacticsUnit ally=g.units[squad[a]];
                        seen[e]=ally.hp && BreachTacticsGameHasSight(&g,ally.cell,at);
                    }
                    int hit=BreachTacticsAttackDamage(&g,u,e);
                    if (!hit || !seen[e]) continue;
                    float value=fire[style]*(hit+(hit>=g.units[e].hp?.8f:0))*BreachTacticsHitChance(here,at)*.01f;
                    if (value>best) { target=e; best=value; }
                }
                int remaining=Cost(p,here,g.doorOpen);
                float doorValue=campaign && remaining==Cost(p,here,true) ? 0 : 1.05f;
                bool open=BreachTacticsCanOpenDoor(&g,u) && (campaign || !p->probe || p->probe==1) && best<doorValue;
                if (open) { best=doorValue; target=-1; }
                float risk=Risk(&g,here,seen);
                for (int dir=GridNorth;dir<=GridNorthWest;dir++) {
                    if (dir==GridUp || dir==GridDown) continue;
                    GridCell d=GridSteps[dir],to={here.x+d.x,here.z+d.z,0};
                    if (!GridContains(p->size,to)) continue;
                    int at=GridIndex(p->size,to);
                    bool repeat=false;
                    for (int i=0;i<n;i++) if (past[i]==at) repeat=true;
                    int after=Cost(p,to,g.doorOpen);
                    if ((repeat && (!campaign || after)) || BreachTacticsPath(&g,u,to,NULL)!=1) continue;
                    if (p->probe && MIN(to.z,here.z)==p->row && to.z!=here.z &&
                        (p->lane[here.x]!=p->probe || p->lane[to.x]!=p->probe)) continue;
                    if (after>=BreachTacticsMaxPath) continue;
                    float score=remaining-after+caution[style]*(risk-Risk(&g,to,seen))+.38f*Jitter(&policy)-.12f;
                    if (campaign && after<remaining) score+=.45f;
                    if (campaign && !remaining) score+=10;
                    if (!after) score+=10;
                    if (score>best) { best=score; next=to; target=-1; open=false; }
                }
                if (open) {
                    if (!BreachTacticsOpenDoor(&g,u)) abort();
                } else if (target>=0) {
                    if (!BreachTacticsAttack(&g,u,target)) abort();
                    [shots addObject:@(index)];
                } else if (best>0) {
                    if (!BreachTacticsMove(&g,u,next)) abort();
                    past[n++]=index;
                    [steps addObject:@(GridIndex(p->size,next))];
                    if (campaign) {
                        // Record the actual edge crossed. Merely standing in front of
                        // a gate or visiting its row from the side is not a crossing.
                        if (next.z<here.z) [advances addObject:@(GridIndex(p->size,next))];
                        if (g.destinationIndex!=destination) {
                            [checkpoints addObject:@(g.turn)];
                            n=0;
                        }
                    } else if (here.z==p->row+1 && next.z==p->row) {
                        if (!first) first=p->lane[next.x];
                        crossed|=1<<p->lane[next.x];
                    }
                } else break;
                acted=true;
            }
        }
        if (g.destinationIndex==targets) break;
        idleTurns+=!acted;
        BreachTacticsEnemyAction events[BreachTacticsMaxUnits];
        int actions=BreachTacticsResolveTurn(&g,events);
        for (int a=0;a<actions;a++) if (events[a].target>=0) {
            NSNumber *cell=@(GridIndex(mainPlan->size,g.units[events[a].target].cell));
            [incoming addObject:cell];
            // Defenders can move before shooting. Use the actual firing cell.
            if (campaign) {
                int source=GridIndex(mainPlan->size,g.units[events[a].unit].cell);
                [fireLines addObject:@[@(played),cell,@(source)]];
            }
            if (events[a].damage==1) [protectedHits addObject:cell];
        }
    }
    for (int j=0;j<count;j++) {
        damage+=initial->units[squad[j]].hp-g.units[squad[j]].hp;
        casualties+=!g.units[squad[j]].hp;
    }
    for (int j=0;j<g.unitCount;j++) eliminated+=g.units[j].enemy && !g.units[j].hp;
    if (campaign) {
        int contacts=0;
        for (int j=0;j<count;j++) for (int k=0;k<initial->unitCount;k++)
            if (initial->units[k].enemy && BreachTacticsGameHasSight(initial,
                initial->units[squad[j]].cell,initial->units[k].cell)) contacts++;
        return @{@"fireLines":fireLines,@"advances":advances,@"spawnContacts":@(contacts),@"success":@(g.status==BreachTacticsWon),@"lost":@(g.status==BreachTacticsLost),
                 @"turn":@(played),@"damage":@(damage),@"opened":@(g.doorOpen),
                 @"steps":steps,@"attacks":shots,@"incoming":incoming,@"protected":protectedHits,
                 @"checkpoints":checkpoints,@"casualties":@(casualties),@"eliminated":@(eliminated),
                 @"idleTurns":@(idleTurns)};
    }
    return @{@"success":@(g.destinationIndex>0),@"lost":@(g.status==BreachTacticsLost),
             @"turn":@(played),@"damage":@(damage),@"route":@(first),@"opened":@(g.doorOpen),
             @"crossed":@(crossed),@"steps":steps,@"attacks":shots,@"incoming":incoming,@"protected":protectedHits};
}

static void WriteRun(NSDictionary *run) {
    NSData *line=[NSJSONSerialization dataWithJSONObject:run options:0 error:nil];
    fwrite(line.bytes,1,line.length,stdout);
    putchar('\n');
}

static BOOL CampaignRuns(const BreachTactics *initial,int runs,uint32_t seed,int limit,NSDictionary *probe) {
    const BreachTacticsMap *map=initial->map;
    Plan plans[2]={0};
    for (int i=0;i<map->destinationCount;i++) {
        Plan *p=&plans[i];
        p->size=(GridSize){map->width,map->height,map->levels};
        if (probe) {
            // Only the squad planner is constrained. Enemy routes, combat,
            // orders, door costs and turn resolution still use the real board.
            p->row=[probe[@"row"] intValue];
            int left=[probe[@"left"] intValue], right=[probe[@"right"] intValue];
            if (p->row<0 || p->row>=map->height-1 || left<0 || right<left || right>=map->width) return NO;
            p->probe=1;
            for (int x=left;x<=right;x++) p->lane[x]=1;
        }
        Distances(p,map,map->edgeMask,i,p->open);
        Distances(p,map,BreachTacticsMovementEdges(initial),i,p->closed);
    }
    for (int i=0;i<runs;i++) @autoreleasepool {
        uint32_t roll=seed+0x9e3779b9u*(uint32_t)i;
        WriteRun(Run(initial,plans,NULL,roll,i%3,limit,true));
    }
    return YES;
}

int main(void) {
    @autoreleasepool {
        NSData *data=NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
        NSDictionary *request=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        BreachBoardStorage store;
        BreachTacticsMap map;
        BreachTactics initial;
        if (!BreachLoadGrid(request[@"grid"],&map,&store) || !BreachTacticsInit(&initial,&map) ||
            !map.destinationCount || !map.edgeMask) return 2;
        int runs=[request[@"runs"] intValue],limit=[request[@"limit"] intValue];
        uint32_t seed=[request[@"seed"] unsignedIntValue];
        if ([request[@"campaign"] boolValue]) {
            if (map.destinationCount>2 || runs<3 || runs>10000 || limit<1 || limit>100) return 2;
            id probe=request[@"probe"];
            if (probe && ![probe isKindOfClass:NSDictionary.class]) return 2;
            return CampaignRuns(&initial,runs,seed,limit,probe) ? 0 : 2;
        }
        if (!map.doorEdgeCount) return 2;
        Plan plan={.size={map.width,map.height,map.levels},.row=map.doorEdges[0].from.z};
        NSArray *lanes=request[@"lanes"];
        if (lanes.count!=map.width || plan.row+1>=map.height) return 2;
        for (int i=0;i<map.width;i++) plan.lane[i]=[lanes[i] intValue];
        for (NSNumber *probe in request[@"probes"]) {
            BOOL split=probe.intValue==4;
            plan.probe=split ? 1 : probe.intValue;
            Distances(&plan,&map,map.edgeMask,0,plan.open);
            Distances(&plan,&map,BreachTacticsMovementEdges(&initial),0,plan.closed);
            Plan support;
            if (split) {
                support=plan;
                support.probe=3;
                Distances(&support,&map,map.edgeMask,0,support.open);
                Distances(&support,&map,BreachTacticsMovementEdges(&initial),0,support.closed);
            }
            for (int i=0;i<runs;i++) @autoreleasepool {
                uint32_t roll=seed+0x9e3779b9u*(uint32_t)i;
                WriteRun(Run(&initial,&plan,split ? &support : NULL,roll,i%3,limit,false));
            }
        }
    }
    return 0;
}
