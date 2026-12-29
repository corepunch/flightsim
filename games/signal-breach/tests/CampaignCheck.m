// Launch each shipped deck the same way a normal --mission entry resolves it.
// Captures are live, with tactical HUD/fog, default lens and actual accepted orders.
#import "TacticsNativeWitness.h"
#include <limits.h>
#import "../game/BreachWorldEvents.h"
#import "BreachElevationNativeWitness.h"
#import "BreachPrismNativeWitness.h"
#define REQUIRE(p,msg) do{if(!(p)){NSLog(@"Campaign native: %@",(msg));return 1;}}while(0)
@protocol BreachFramingWitnessMode <BreachElevatedWitnessMode, BreachPrismWitnessMode>
- (void)panBy:(CGPoint)delta;
- (void)endPanWithMomentum:(BOOL)momentum;
@end

static BOOL FrameVisibleEnemy(id<PerihelionWitnessMode> raw,SceneKitRefresh *refresh,int unit) {
    id<BreachFramingWitnessMode> mode=(id)raw;
    if (![mode presentedActorVisible:unit]) return NO;
    const CGSize size=mode.overlay.size;
    const CGRect safe=CGRectMake(size.width*.23,size.height*.21,size.width*.58,size.height*.58);
    const CGPoint center=CGPointMake(CGRectGetMidX(safe),CGRectGetMidY(safe));
    // Use the ordinary board pan. The enemy stays on its actual map cell
    // with regular squad fog and the normal portrait camera orientation.
    BOOL framed=NO;
    for (int attempt=0;attempt<12;attempt++) {
        CGPoint projected;
        if (![refresh projectPoint:[mode aimPoint:unit] to:&projected]) break;
        if (CGRectContainsPoint(safe,projected)) {framed=YES;break;}
        [mode panBy:CGPointMake(clampf((center.x-projected.x)*.75,-size.width*.65,size.width*.65),
                                clampf((center.y-projected.y)*.75,-size.height*.45,size.height*.45))];
        Advance(raw,1);
    }
    [mode endPanWithMomentum:NO];
    return framed && [mode presentedActorVisible:unit];
}

int main(int argc,const char **argv){
 @autoreleasepool {
    if(argc<4||argc>5||strcmp(argv[2],"--mission"))return 2;
    const bool optionalWest=argc==5&&!strcmp(argv[4],"--optional-west");
    const bool optionalCold=argc==5&&!strcmp(argv[4],"--archive-cold");
    const bool bspOnly=argc==5&&!strcmp(argv[4],"--bsp-only");
    if(argc==5&&!optionalWest&&!optionalCold&&!bspOnly)return 2;
    [NSApplication sharedApplication];EngineRegisterPackages(EngineRegistry.shared);FSSetGame(@"SignalBreach");
    NSString *level=@(argv[3]); NSURL *out=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();REQUIRE(device,@"Metal device unavailable; no native render claim");
    CGSize lens=CGSizeMake(540,1170);
    SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];
    SceneKitRefresh *rf=[[SceneKitRefresh alloc] initWithRenderer:r size:lens];[rf buildLocalWorld];
    Class cls=[EngineRegistry.shared localGameMode:FSGame()];REQUIRE(cls,@"Missing registered mode");
    id<PerihelionWitnessMode> mode=[[cls alloc]initWithRefresh:rf size:lens];
    r.scene=rf.scene;r.pointOfView=rf.cameraNode;r.overlaySKScene=mode.overlay;
    Advance(mode,45);[rf.worldScene bakeWithQueue:r.commandQueue];
    BreachDepot *depot=(BreachDepot*)rf.worldScene.renderer;
    REQUIRE([depot.levelIdentifier isEqual:[BreachDepot defaultLevelIdentifier]]&&
            ![depot.levelIdentifier isEqual:level]&&depot.collision,@"Expected to start on the normal default mission");
    NSArray<NSDictionary *> *catalog=[BreachDepot availableLevels];
    REQUIRE(catalog.count==9&&TapAction(mode,@"missions"),@"Catalog or mission entry missing");
    Advance(mode,2);
    for(NSUInteger page=1;page<(catalog.count+4)/5&&!ActionNode(mode.overlay,[@"mission:" stringByAppendingString:level]);page++){REQUIRE(TapAction(mode,@"mission-page"),@"Second mission page inaccessible");Advance(mode,2);}
    REQUIRE(TapAction(mode,[@"mission:" stringByAppendingString:level]),@"Real catalog tap inaccessible");
    Advance(mode,45);[rf.worldScene bakeWithQueue:r.commandQueue];
    BreachDepot *selected=(BreachDepot *)rf.worldScene.renderer;
    REQUIRE(selected!=depot&&[selected.levelIdentifier isEqual:level]&&selected.collision,@"Chooser did not switch to the selected deck");
    if (bspOnly) {
        REQUIRE([r snapshotAtTime:2 withSize:lens antialiasingMode:SCNAntialiasingModeNone],@"No boarding frame");
    } else {
        REQUIRE(Snapshot(r,lens,out,[level stringByAppendingString:@"-boarding.png"]),@"No native boarding frame");
    }
    NSDictionary *stats=selected.staticWorld.metalGeometryStats;
    REQUIRE([stats[@"encodedFrames"] unsignedIntegerValue] && [stats[@"lastDraws"] unsignedIntegerValue] &&
            [stats[@"lightmapPages"] unsignedIntegerValue] && !selected.staticWorld.node.childNodes.count &&
            !selected.staticWorld.node.geometry,@"Live mission is missing its Metal BSP draws");
    if (bspOnly) {
        printf("PASS %s BSP %lu/%lu draws\n",level.UTF8String,(unsigned long)[stats[@"lastDraws"] unsignedIntegerValue],
               (unsigned long)[stats[@"draws"] unsignedIntegerValue]);
        return 0;
    }
    const CFAbsoluteTime started=CFAbsoluteTimeGetCurrent();
    BOOL thermal=[level isEqual:@"thermal-plant"],sump=[level isEqual:@"flooded-maintenance"],
         infirmary=[level isEqual:@"quarantine-infirmary"],archive=[level isEqual:@"memory-archive"],
         vector=[level isEqual:@"vector-control"],habitat=[level isEqual:@"outer-habitat"],wideMission=thermal||sump||archive,hasPrism=infirmary||archive,raised=wideMission||infirmary||vector||habitat;
    REQUIRE(!optionalWest||thermal,@"This independent optional route belongs only to Thermal");
    REQUIRE(!optionalCold||archive,@"This independent optional cold route belongs only to The Archive");
    const GridCell coldGoal={43,9,0};bool coldVisited=false;
    const GridCell westGoal={8,28,0},westMouth={5,28,0};
    int westSlot=-1,westReleaseTurn=0,westGrace=0;
    bool westVisited=false,westReleased=false;
    NSArray<NSString *> *labels=habitat?@[@"bus",@"coupler",@"reserve-power",@"atmosphere",@"rally",@"shelter"]:vector?@[@"decoder",@"relay",@"amplifier",@"array",@"alignment",@"service-lock"]:thermal?@[@"cold-feed",@"furnace",@"return-manifold",@"spillway"]:sump?@[@"intake",@"filter-relay",@"east-gauge",@"dewatering",@"return-pump",@"dry-lock"]:infirmary?@[@"triage",@"isolation",@"observation",@"surgery",@"emergency-power",@"decon-exit"]:archive?@[@"index",@"memory-vault",@"cold-backup",@"transfer",@"dispatch",@"courier-lock"]:@[@"manifest",@"crane",@"tug"];
    int moves=0,shots=0,uses=0,wideSteps=0,wideWalkFrames=0,ventFrames=0;bool sawSpawn=false,caughtBattle=false,sawMuster=false,caughtTitan=false,sawWetGallery=false;unsigned milestones=0;
    BreachElevationEvidence elevation={0};
    bool caughtLantern=false,caughtHabitatVent=false,sawSunDeck=false,sawOpenDoor=false;
    BreachDepot *activeDepot=(BreachDepot *)rf.worldScene.renderer;
    if(habitat){
        REQUIRE(activeDepot.worldEvents.doorCount==1&&[activeDepot.worldEvents boundsForDoor:0].max.y==2380,
                @"The actual shelter door did not begin closed");
    }
    int rallyStage=(archive||vector||habitat)?4:infirmary?3:thermal?2:1,wideTarget=-1,prismTarget=-1;bool prismDodged=false;PrismReviewDodge dodgeResponse={0};
    BreachTactics initial=[mode presentedTacticsState];
    REQUIRE(initial.map&&initial.map->destinationCount==(int)labels.count,@"Objective deck differs from authored witness");
    if(optionalWest){
        for(int u=0;u<initial.unitCount;u++)
            if(initial.units[u].enemy&&Same(initial.map->starts[u].cell,westMouth))westSlot=u;
        REQUIRE(westSlot>=0&&(initial.heldUnits&(1u<<westSlot)),@"Optional west mouth has no actual held creature");
    }
    const uint16_t westBit=westSlot<0?0:1u<<westSlot;
    if(habitat)REQUIRE(!BreachTacticsHasSight(initial.map,(GridCell){26,7,0},(GridCell){27,7,0}),@"Closed shelter panel did not block the actual lane");
    if(raised)REQUIRE(ElevationAuditWide(initial.map),@"Native wide hull census failed");
    for(int u=0;u<initial.unitCount;u++)
        if(initial.units[u].enemy&&BreachFootprintSide(initial.units[u])>1){
            REQUIRE(wideTarget<0,@"Expected only one large creature in this mission");wideTarget=u;
        }
    for(int u=0;u<initial.unitCount;u++)if(initial.units[u].enemy&&initial.units[u].role==BreachPrismRole){REQUIRE(prismTarget<0,@"Expected one actual Prism");prismTarget=u;}
    REQUIRE((wideMission&&wideTarget>=0&&BreachFootprintSide(initial.units[wideTarget])==2)||(!wideMission&&wideTarget<0),@"The wide mission must load its actual two-cell Titan");
    if(vector){
        NSUInteger lanterns=0;
        for(int u=0;u<initial.unitCount;u++)
            if(initial.units[u].enemy&&initial.units[u].role==BreachLanternRole)lanterns++;
        REQUIRE(lanterns==1,@"Interchange must load its original Lantern specialist");
    }
    REQUIRE((hasPrism&&prismTarget>=0)||(!hasPrism&&prismTarget<0),@"A charged-guard mission must load the actual Prism");

    for(int orders=0;orders<520;orders++) @autoreleasepool {
        BreachTactics old=[mode presentedTacticsState];REQUIRE(old.map&&old.unitCount>=5,@"No active tactical state");
        if(old.status!=BreachTacticsPlaying)break;
        int stage=old.destinationIndex;
        GridCell next=BreachTacticsDestination(&old);
        for(int u=0;u<old.unitCount && stage<(int)labels.count && !(milestones&(1u<<stage));u++) {
            GridCell a=old.units[u].cell;
            if(old.units[u].enemy||old.units[u].hp<=0||MAX(abs(a.x-next.x),abs(a.z-next.z))>BreachTacticsMaxAP)continue;
            REQUIRE(TapAction(mode,[NSString stringWithFormat:@"unit-%d",u]),@"Cannot center regular tactical lens");
            Advance(mode,38);
            REQUIRE(Snapshot(r,lens,out,[NSString stringWithFormat:@"%@-%@.png",level,labels[stage]]),@"No objective approach frame");
            milestones|=1u<<stage;
        }
        // This is a separate legal player strategy, not an altered map,
        // QA spawn, position override or mandatory new campaign route.
        if(optionalWest&&!westVisited)for(int u=0;u<old.unitCount;u++)
            if(!old.units[u].enemy&&old.units[u].hp>0&&Same(old.units[u].cell,westGoal)){
                REQUIRE(TapAction(mode,[NSString stringWithFormat:@"unit-%d",u]),@"Cannot center actual west compressor visit");
                Advance(mode,38);
                REQUIRE(Snapshot(r,lens,out,@"thermal-west-compressor.png"),@"No actual west visit frame");
                westVisited=true;break;
            }
        // Separate truthful optional play: ordinary moves through the recessed
        // cold aisle after taking the vault, then resume the real objective.
        if(optionalCold&&!coldVisited&&stage==2)for(int u=0;u<old.unitCount;u++)
            if(!old.units[u].enemy&&old.units[u].hp>0&&Same(old.units[u].cell,coldGoal)){
                REQUIRE(BreachElevationAt(old.map,coldGoal)==4,@"Cold aisle is not actual lower terrain");
                REQUIRE(TapAction(mode,[NSString stringWithFormat:@"unit-%d",u]),@"Cannot center actual cold aisle visit");
                Advance(mode,38);REQUIRE(Snapshot(r,lens,out,@"memory-archive-recessed-cold-aisle.png"),@"No actual recessed cold aisle frame");
                coldVisited=true;break;
            }
        const bool coldExploring=optionalCold&&stage==2&&!coldVisited;
        const bool exploring=optionalWest&&!(westVisited&&westReleased);
        const bool dodge=hasPrism&&!prismDodged&&ReviewVisiblePrismDodge(&old,&dodgeResponse);
        if(dodge)REQUIRE(PrismMeaningfulChargeFrame(mode,rf,r,lens,out,level,dodgeResponse),@"Missing actual visible Prism marked tile in the normal camera");
        int use=-1;if(!exploring&&!coldExploring&&!dodge)for(int u=0;u<old.unitCount;u++)if(BreachTacticsCanUse(&old,u)){use=u;break;}
        bool wideWalk=false;
        ReviewOrder order=dodge?(ReviewOrder){.kind=ReviewMove,.unit=dodgeResponse.victim,.cell=dodgeResponse.escape}:
                           use>=0?(ReviewOrder){0}:exploring?ReviewChooseGoal(&old,westGoal):coldExploring?ReviewChooseGoal(&old,coldGoal):ReviewChoose(&old);
        if(use>=0) {
            REQUIRE(TapAction(mode,[NSString stringWithFormat:@"unit-%d",use])&&TapAction(mode,@"execute"),@"Console HUD action refused");uses++;
        }else if(order.kind==ReviewMove) {
            REQUIRE(TapAction(mode,[NSString stringWithFormat:@"unit-%d",order.unit]),@"Marine portrait missing");
            [mode commitHeldMoveTo:order.cell unit:order.unit heading:BreachFacingNone];REQUIRE([mode busy],@"Ordinary movement rejected");moves++;
        }else if(order.kind==ReviewShot){
            REQUIRE(TapAction(mode,[NSString stringWithFormat:@"unit-%d",order.unit]),@"Marine portrait missing");
            BreachAttackLine line=BreachTacticsAttackLine(&old,order.unit,old.units[order.unit].cell,order.target);
            REQUIRE(line.damage>0,@"QA selected an illegal exposed target cell");
            [mode previewCell:line.to];
            if(vector&&!caughtLantern&&old.units[order.target].role==BreachLanternRole){
                REQUIRE(Snapshot(r,lens,out,@"vector-control-lantern-target.png"),@"No actual visible Lantern target frame");
                caughtLantern=true;
            }
            if(raised&&order.target==wideTarget&&!caughtTitan&&wideSteps>0) {
                REQUIRE(Snapshot(r,lens,out,[level stringByAppendingString:@"-titan-target.png"]),@"No actual native Titan target");
                REQUIRE(TapAction(mode,@"execute")&&[mode busy],@"Titan target shot refused");shots++;
                for(int f=0;f<18;f++) {Advance(mode,4);REQUIRE(Snapshot(r,lens,out,[NSString stringWithFormat:@"%@-titan-%03d.png",level,f]),@"Real Titan shot sequence missing");}
                caughtTitan=true;
                if(!caughtBattle)caughtBattle=true;
            }else {
                REQUIRE(TapAction(mode,@"execute")&&[mode busy],@"Shot did not begin");shots++;
            }
            if(!caughtBattle){
                // One uninterrupted sequence of frames from the live first shot.
                for(int f=0;f<18;f++) { Advance(mode,4); REQUIRE(Snapshot(r,lens,out,[NSString stringWithFormat:@"%@-shot-%03d.png",level,f]),@"Real shot sequence capture failed"); }
                REQUIRE(Snapshot(r,lens,out,[level stringByAppendingString:@"-first-shot.png"]),@"No encounter frame");caughtBattle=true;
            }
        }else{
            // The presented state exposes the old DRAWN cell until actual
            // playback. For the new large archive, an ordinary squad view
            // from a marine who can see the real wide target avoids filming
            // a different room. Never reveal or warp an unseen actor.
            wideWalk=raised&&!optionalWest&&wideTarget>=0&&!wideWalkFrames&&
                old.units[wideTarget].hp>0&&!(old.heldUnits&(1u<<wideTarget));
            if(archive&&wideWalk){
                int cameraMarine=-1,nearest=INT_MAX;
                GridCell anchor=old.units[wideTarget].cell;
                for(int u=0;u<old.unitCount;u++){
                    if(old.units[u].enemy||old.units[u].hp<=0)continue;
                    GridCell from=old.units[u].cell;
                    int side=BreachFootprintSide(old.units[wideTarget]);
                    for(int z=0;z<side;z++)for(int x=0;x<side;x++){
                        GridCell to={anchor.x+x,anchor.z+z,anchor.level};
                        int dist=abs(to.x-from.x)+abs(to.z-from.z);
                        if(dist<nearest&&BreachTacticsHasSight(old.map,from,to)){cameraMarine=u;nearest=dist;}
                    }
                }
                if(cameraMarine>=0){REQUIRE(TapAction(mode,[NSString stringWithFormat:@"unit-%d",cameraMarine]),@"Real tactical guard-view portrait unavailable");Advance(mode,38);}
            }
            REQUIRE(TapAction(mode,@"end"),@"End turn not available");
        }
        REQUIRE(wideWalk ? CaptureVisibleWideWalk(mode,rf,r,lens,out,wideTarget,&wideWalkFrames) : order.kind==ReviewMove && use<0 ? ElevationObserveMoveNamed(mode,rf,r,lens,out,&old,order.unit,order.cell,&elevation,dodge?@"prism-dodge":nil) : Settle(mode), @"Order animation/support failed");
        BreachTactics now=[mode presentedTacticsState];
        if(habitat&&use<0&&order.kind==ReviewMove){
            GridCell c=now.units[order.unit].cell;
            if(stage==1&&!sawSunDeck&&c.x>=25&&c.x<=36&&BreachElevationAt(now.map,c)==8){
                REQUIRE(TapAction(mode,[NSString stringWithFormat:@"unit-%d",order.unit]),@"Cannot center live sun-deck crossing");
                Advance(mode,38);
                REQUIRE(Snapshot(r,lens,out,@"outer-habitat-sun-deck.png"),@"No native upper branch frame");
                sawSunDeck=true;
            }
            if(stage==5&&c.x<=26&&c.z>=6&&c.z<=9){
                REQUIRE([activeDepot.worldEvents boundsForDoor:0].max.y<0&&BreachTacticsHasSight(now.map,(GridCell){26,7,0},(GridCell){27,7,0}),@"Shelter lane crossed before physical door opened");
                sawOpenDoor=true;
            }
        }
        if(dodge){
            REQUIRE(ReviewPrismLockVacated(&now,dodgeResponse)&&ObservePrismCancel(mode,rf,r,lens,out,level,dodgeResponse),@"Actual lawful Prism dodge did not cancel its charge without a replacement shot");
            prismDodged=true;now=[mode presentedTacticsState];
        }
        if(sump&&!sawWetGallery&&order.kind==ReviewMove && use<0){
            GridCell c=now.units[order.unit].cell;
            // Document the real upper wet-well overlook without moving or
            // rotating a QA camera. The unit arrived through legal orders.
            if(c.z>=10&&c.z<=12&&((c.x>=12&&c.x<=20)||(c.x>=28&&c.x<=34))&&BreachElevationAt(now.map,c)>0){
                REQUIRE(TapAction(mode,[NSString stringWithFormat:@"unit-%d",order.unit]),@"Cannot center actual upper wet-well gallery");
                Advance(mode,38);
                REQUIRE(Snapshot(r,lens,out,@"flooded-maintenance-wet-overlook.png"),@"No true wet-well overlook from actual tactical camera");
                sawWetGallery=true;
            }
        }
        if(optionalWest&&order.kind==ReviewEndTurn&&use<0&&(old.freshArrivals&westBit)){
            REQUIRE(old.units[westSlot].hp>0&&now.units[westSlot].hp==old.units[westSlot].hp&&Same(old.units[westSlot].cell,now.units[westSlot].cell)&&!(now.freshArrivals&westBit),@"Live new west creature did not remain still through its fair response turn");
            westGrace++;
        }
        if(wideTarget>=0&&!(old.heldUnits&(1u<<wideTarget))&&old.units[wideTarget].hp>0&&now.units[wideTarget].hp>0&&!Same(old.units[wideTarget].cell,now.units[wideTarget].cell))wideSteps+=MAX(abs(old.units[wideTarget].cell.x-now.units[wideTarget].cell.x),abs(old.units[wideTarget].cell.z-now.units[wideTarget].cell.z));
        if(stage==rallyStage&&!sawMuster && now.status==BreachTacticsPlaying){
            for(int u=0;u<now.unitCount;u++) {
                if(now.units[u].enemy||now.units[u].hp<=0||!Same(now.units[u].cell,next))continue;
                REQUIRE(TapAction(mode,[NSString stringWithFormat:@"unit-%d",u]),@"Muster portrait not available");
                Advance(mode,45);
                REQUIRE(Snapshot(r,lens,out,[level stringByAppendingString:@"-muster-center.png"]),@"No actual central marine view at the hoist");
                sawMuster=true;break;
            }
        }
        uint16_t arrivals=(old.heldUnits & ~now.heldUnits);
        if(optionalWest&&(arrivals&westBit)){
            REQUIRE(!westReleased&&now.units[westSlot].hp>0&&Same(now.units[westSlot].cell,westMouth)&&(now.freshArrivals&westBit),@"Optional creature did not emerge alive at its actual mouth with grace");
            westReleased=true;westReleaseTurn=now.turn;
        }
        if(arrivals&&(!sawSpawn||raised)) {
            // Use an ordinary marine portrait to show the true vent response
            // turn with the normal fog/OCC state, never an omniscient camera.
            int ally=-1,nearest=INT_MAX;
            for(int e=0;e<now.unitCount;e++) if(arrivals&(1u<<e))
                for(int u=0;u<now.unitCount;u++) {
                    if(now.units[u].enemy||now.units[u].hp<=0)continue;
                    GridCell a=now.units[u].cell,b=now.units[e].cell;
                    int d=abs(a.x-b.x)+abs(a.z-b.z);
                    if(d<nearest){nearest=d;ally=u;}
                }
            REQUIRE(ally>=0&&TapAction(mode,[NSString stringWithFormat:@"unit-%d",ally]),@"Vent response turn had no living squad view");
            Advance(mode,38);
            NSString *frame=ventFrames==0?[level stringByAppendingString:@"-vent-response.png"]:[NSString stringWithFormat:@"%@-vent-response-%02d.png",level,ventFrames];
            REQUIRE(Snapshot(r,lens,out,frame),@"No actual emergence response frame");ventFrames++;
            if(optionalWest&&(arrivals&westBit))REQUIRE(Snapshot(r,lens,out,@"thermal-west-vent.png"),@"No actual optional west response frame");
            if(habitat&&!caughtHabitatVent)for(int e=0;e<now.unitCount;e++){
                if(!(arrivals&(1u<<e))||!(now.freshArrivals&(1u<<e))||now.units[e].hp<=0||
                   !Same(now.units[e].cell,now.map->starts[e].cell)||!FrameVisibleEnemy(mode,rf,e))continue;
                REQUIRE(Snapshot(r,lens,out,@"outer-habitat-vent-emergence.png"),@"No visible creature at its true habitat vent");
                caughtHabitatVent=true;break;
            }
            sawSpawn=true;
        }
    }
    BreachTactics final=[mode presentedTacticsState];
    REQUIRE(moves&&shots&&uses==(archive?2:(sump||infirmary||vector||habitat)?3:1)&&caughtBattle&&sawSpawn,@"Missing real movement, shot, console use or vent");
    REQUIRE(final.status==BreachTacticsWon,@"Did not complete actual native mission");
    REQUIRE(milestones==((1u<<labels.count)-1)&&sawMuster,@"Missing an actual objective approach or central rally frame");
    if(wideMission&&!optionalWest){
        printf("Native wide evidence: %d actual settled anchor displacement, %d visible walk frames, %d genuine target sequence\n",wideSteps,wideWalkFrames,caughtTitan);
        REQUIRE(caughtTitan&&wideSteps>0&&wideWalkFrames>=3,@"Missing genuine visible wide-creature walk and target sequence");
    }
    if(optionalWest){
        REQUIRE(westVisited&&westReleased&&westGrace==1,@"Missing actual voluntary west route, release or one response turn");
        printf("Native optional west: physical visit, emergence on turn %d, one response turn, full ordinary mission win\n",westReleaseTurn);
    }

    if(raised)REQUIRE(ElevationComplete(elevation),@"Missing true stair support/picking proof");
    if(hasPrism)REQUIRE(prismDodged,@"Missing genuine charged Prism, legal escape/real playback cancellation");
    if(optionalCold){REQUIRE(coldVisited,@"No genuine voluntary recessed cold aisle visit");printf("Native optional Archive cold aisle: actual lower floor visit and full mission win\n");}
    if(vector)REQUIRE(caughtLantern,@"No ordinary attack on the actual Lantern");
    if(archive||vector||habitat)REQUIRE(!final.heldUnits,@"A finite mission wave remained unreleased");
    if(habitat){
        REQUIRE(sawSunDeck&&sawOpenDoor&&caughtHabitatVent,@"Missing actual sun-deck crossing, open shelter passage or visible vent arrival");
        int living=0;
        for(int i=0;i<final.unitCount;i++)if(!final.units[i].enemy&&final.units[i].hp>0)living++;
        printf("Native Habitat turn=%d living crew=%d measured playback wall seconds=%.3f\n",final.turn,living,CFAbsoluteTimeGetCurrent()-started);
    }
    if(sump)REQUIRE(sawWetGallery,@"No actual accessible upper wet-well overlook on the ordinary route");
    REQUIRE(Snapshot(r,lens,out,[level stringByAppendingString:@"-in-play.png"]),@"No settled gameplay image");
    printf("%s actual game moves=%d shots=%d console=%d vent=%d wideAnchorDisplacement=%d titanTarget=%d wideWalkFrames=%d\n",argv[3],moves,shots,uses,sawSpawn,wideSteps,caughtTitan,wideWalkFrames);return 0;
 }
}
