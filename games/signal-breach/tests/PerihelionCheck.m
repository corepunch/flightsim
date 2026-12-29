// Actual production mission chooser, tactical renderer, collision, original
// shared orbital sky and live order playback; separate macOS QA executable.
#import "TacticsNativeWitness.h"
#define REQUIRE(p,why) do { if(!(p)){NSLog(@"Perihelion actual native: %@",(why));return 1;} }while(0)

static BOOL Walkable(unichar t){return t=='.'||t=='E';}
static BOOL Transparent(unichar t){return Walkable(t)||t=='C';}
static BOOL Inside(int x,int z,int w,int h){return x>=0&&x<w&&z>=0&&z<h;}
static const int DX[4]={0,1,0,-1},DZ[4]={-1,0,1,0};
static BOOL OpenEdge(NSString *tiles,NSArray *mask,int w,int h,int x,int z,int d){
    int X=x+DX[d],Z=z+DZ[d];
    return Inside(x,z,w,h)&&Inside(X,Z,w,h)&&Walkable([tiles characterAtIndex:z*w+x])&&Walkable([tiles characterAtIndex:Z*w+X])&&
        !([mask[z*w+x] intValue]&(1<<d))&&!([mask[Z*w+X] intValue]&(1<<((d+2)%4)));
}
static BreachTacticsCell Cell(NSArray *a){return (BreachTacticsCell){[a[0]intValue],[a[1]intValue],[a[2]intValue]};}
static simd_float3 AtCell(float ox,float oz,int x,int z,float y){return (simd_float3){ox+x*1.5f,y,oz+z*1.5f};}
static BOOL OpenSweep(id<WorldCollisionV1> world,simd_float3 a,simd_float3 b){
    WorldTrace move=[world traceFrom:a to:b mins:(simd_float3){-.476,0,-.476} maxs:(simd_float3){.476,0,.476} purpose:WorldTraceMovement];
    return !move.hit&&!move.startSolid;
}
static BOOL Occupied(NSArray *units,BreachTacticsCell p){for(NSArray *row in units)if(Same(Cell(row),p))return YES;return NO;}
static NSImage *RenderImage(SCNRenderer *renderer,CGSize size){return [renderer snapshotAtTime:2 withSize:size antialiasingMode:SCNAntialiasingModeNone];}
static NSUInteger ChangedPixels(NSImage *left,NSImage *right){
    CGImageRef a=[left CGImageForProposedRect:NULL context:nil hints:nil],b=[right CGImageForProposedRect:NULL context:nil hints:nil];
    if(!a||!b||CGImageGetWidth(a)!=CGImageGetWidth(b)||CGImageGetHeight(a)!=CGImageGetHeight(b))return 0;
    NSBitmapImageRep *x=[[NSBitmapImageRep alloc]initWithCGImage:a],*y=[[NSBitmapImageRep alloc]initWithCGImage:b];
    const NSUInteger width=CGImageGetWidth(a),height=CGImageGetHeight(a),xbpp=x.bitsPerPixel/8,ybpp=y.bitsPerPixel/8;
    if(xbpp<3||ybpp<3||!x.bitmapData||!y.bitmapData)return 0;
    NSUInteger changed=0;
    for(NSUInteger row=0;row<height;row++)for(NSUInteger col=0;col<width;col++){
        const uint8_t *p=x.bitmapData+row*x.bytesPerRow+col*xbpp,*q=y.bitmapData+row*y.bytesPerRow+col*ybpp;
        if(abs((int)p[0]-q[0])+abs((int)p[1]-q[1])+abs((int)p[2]-q[2])>18)++changed;
    }
    return changed;
}
int main(int argc,const char **argv){
    @autoreleasepool {
        if(argc!=4 || strcmp(argv[2],"--breach-level") || strcmp(argv[3],"perihelion-relay"))return 2;
        [NSApplication sharedApplication];
        NSURL *dir=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        EngineRegisterPackages(EngineRegistry.shared);FSSetGame(@"SignalBreach");
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();REQUIRE(device,@"Metal unavailable");
        SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];CGSize portrait=CGSizeMake(540,1170);
        SceneKitRefresh *refresh=[[SceneKitRefresh alloc] initWithRenderer:r size:portrait];[refresh buildLocalWorld];
        Class modeClass=[EngineRegistry.shared localGameMode:FSGame()];REQUIRE(modeClass,@"actual game registration missing");
        id<PerihelionWitnessMode> mode=[[modeClass alloc] initWithRefresh:refresh size:portrait];
        r.scene=refresh.scene;r.pointOfView=refresh.cameraNode;r.overlaySKScene=mode.overlay;
        Advance(mode,45);[refresh.worldScene bakeWithQueue:r.commandQueue];
        REQUIRE([((BreachDepot*)refresh.worldScene.renderer).levelIdentifier isEqual:@"perihelion-relay"],@"explicit actual new mission did not load");
        NSArray *catalog=[BreachDepot availableLevels];
        NSArray *expected=@[@"cold-return",@"perihelion-relay",@"freight-transfer",@"thermal-plant",@"flooded-maintenance",@"quarantine-infirmary",@"memory-archive",@"vector-control",@"outer-habitat"];
        REQUIRE([[catalog valueForKey:@"id"] isEqual:expected] && [[BreachDepot defaultLevelIdentifier] isEqual:@"cold-return"],@"Exact matched campaign pairs not catalogued");
        REQUIRE(Snapshot(r,portrait,dir,@"01-boarding-portrait.png"),@"initial native portrait capture failed");
        REQUIRE(ActionNode(mode.overlay,@"end"),@"initial real end-turn HUD missing");
        REQUIRE(TapAction(mode,@"missions"),@"mission selector real HUD tap unavailable");Advance(mode,10);
        REQUIRE(Snapshot(r,portrait,dir,@"02-mission-chooser.png"),@"actual mission chooser capture failed");
        __weak SCNNode *oldSky=[refresh.scene.rootNode childNodeWithName:@"Procedural sky" recursively:YES];
        REQUIRE(oldSky&&oldSky.parentNode==refresh.scene.rootNode,@"real shared sky must be an independent scene sibling");
        REQUIRE(TapAction(mode,@"mission:cold-return"),@"Cold Return mission real HUD tap unavailable");Advance(mode,25);
        REQUIRE([((BreachDepot*)refresh.worldScene.renderer).levelIdentifier isEqual:@"cold-return"],@"native chooser did not load original Cold Return");
        REQUIRE(![refresh.scene.rootNode childNodeWithName:@"Procedural sky" recursively:YES]&&!oldSky.parentNode,@"old orbital sky remains mounted in Cold Return");
        REQUIRE(TapAction(mode,@"missions")&&TapAction(mode,@"mission:perihelion-relay"),@"Perihelion mission real HUD tap unavailable");Advance(mode,45);
        [refresh.worldScene bakeWithQueue:r.commandQueue];
        BreachDepot *depot=(BreachDepot*)refresh.worldScene.renderer;
        REQUIRE([depot.levelIdentifier isEqual:@"perihelion-relay"]&&depot.collision,@"chooser could not return to native new map");
        SCNNode *sky=[refresh.scene.rootNode childNodeWithName:@"Procedural sky" recursively:YES];
        REQUIRE(sky&&sky.parentNode==refresh.scene.rootNode&&sky!=oldSky,@"reloaded mission lacks fresh shared orbital renderer");
        REQUIRE(simd_distance(sky.simdWorldPosition,refresh.cameraNode.simdWorldPosition)<.01f,@"sky did not follow actual camera");
        NSDictionary *meta=FSJSON(FSURL(@"environment/perihelion-relay",@"battlefield",@"json"));
        NSDictionary *g=meta[@"tactics"];NSString *tiles=g[@"tiles"];int w=[g[@"width"]intValue],h=[g[@"height"]intValue];
        NSArray *edges=g[@"edges"],*sight=g[@"sightEdges"],*units=g[@"units"];
        float ox=[g[@"origin"][0]floatValue],oz=[g[@"origin"][1]floatValue];simd_float3 zero={0};
        REQUIRE(w==35&&h==35&&tiles.length==(NSUInteger)(w*h)&&units.count==8&&[g[@"destinations"]count]==5,@"new board mismatch");
        int floor=0,cardinal=0,diagonal=0,sightOpen=0,sightBlocked=0;
        for(int z=0;z<h;++z)for(int x=0;x<w;++x){
            unichar t=[tiles characterAtIndex:z*w+x];if(!Transparent(t))continue;
            simd_float3 p=AtCell(ox,oz,x,z,.18f);
            if(Walkable(t)){
                WorldTrace support=[depot.collision traceFrom:p to:p-(simd_float3){0,.36,0} mins:zero maxs:zero purpose:WorldTraceSolid];
                REQUIRE(support.hit&&!support.startSolid&&support.fraction>.35f&&support.fraction<.6f,([NSString stringWithFormat:@"physical floor %d/%d missing",x,z]));++floor;
                for(int d=0;d<2;++d)if(OpenEdge(tiles,edges,w,h,x,z,d)){
                    REQUIRE(OpenSweep(depot.collision,p,AtCell(ox,oz,x+DX[d],z+DZ[d],.18f)),([NSString stringWithFormat:@"legal cardinal %d/%d dir%d obstructed",x,z,d]));++cardinal;
                }
                for(int d=1;d<=3;d+=2){int X=x+DX[d];
                    if(OpenEdge(tiles,edges,w,h,x,z,d)&&OpenEdge(tiles,edges,w,h,x,z,2)&&OpenEdge(tiles,edges,w,h,X,z,2)&&OpenEdge(tiles,edges,w,h,x,z+1,d)){
                        REQUIRE(OpenSweep(depot.collision,p,AtCell(ox,oz,X,z+1,.18f)),([NSString stringWithFormat:@"legal diagonal %d/%d dir%d obstructed",x,z,d]));++diagonal;
                    }
                }
            }
            for(int d=0;d<2;++d){int X=x+DX[d],Z=z+DZ[d];if(!Inside(X,Z,w,h)||!Transparent([tiles characterAtIndex:Z*w+X]))continue;
                WorldTrace ray=[depot.collision traceFrom:AtCell(ox,oz,x,z,1.26f) to:AtCell(ox,oz,X,Z,1.26f) mins:zero maxs:zero purpose:WorldTraceSolid];
                BOOL blocked=([sight[z*w+x]intValue]&(1<<d))!=0;
                REQUIRE(blocked==(ray.hit||ray.startSolid),([NSString stringWithFormat:@"physical sight mismatch %d/%d dir%d",x,z,d]));if(blocked)++sightBlocked;else ++sightOpen;
            }
        }
        REQUIRE(floor==547&&cardinal==908&&diagonal==702&&sightOpen>850,@"physical movement/sight coverage incomplete");
        // All 149,331 walkable-cell pairs: use the actual immutable native
        // rule map and real BSP collision provider. The Grid corner exception
        // is only a single zero-length point contact, independently proven
        // by the compiled brush interval oracle. A reverse trace must meet
        // the same point; no shot may traverse a positive solid interval.
        BreachTactics displayed=[mode presentedTacticsState];const BreachTacticsMap *map=displayed.map;
        REQUIRE(map&&map->width==w&&map->height==h,@"actual native state lacks the paired grid");
        int longClear=0,longBlocked=0,longPhysicalBlocked=0,nativeGrazes=0;
        for(int a=0;a<w*h;++a)if(Walkable([tiles characterAtIndex:a])){
            BreachTacticsCell from={a%w,a/w,0};simd_float3 p=AtCell(ox,oz,from.x,from.z,1.26f);
            for(int b=a+1;b<w*h;++b)if(Walkable([tiles characterAtIndex:b])){
                BreachTacticsCell to={b%w,b/w,0};simd_float3 q=AtCell(ox,oz,to.x,to.z,1.26f);
                BOOL clear=BreachTacticsHasSight(map,from,to);
                WorldTrace forward=[depot.collision traceFrom:p to:q mins:zero maxs:zero purpose:WorldTraceSolid];
                if(clear){
                    ++longClear;
                    if(forward.hit||forward.startSolid){
                        WorldTrace reverse=[depot.collision traceFrom:q to:p mins:zero maxs:zero purpose:WorldTraceSolid];
                        REQUIRE(forward.hit&&reverse.hit&&!forward.startSolid&&!reverse.startSolid&&fabsf(1.f-forward.fraction-reverse.fraction)<.00001f,
                            ([NSString stringWithFormat:@"logical clear shot crosses physical solid: %d,%d to %d,%d",from.x,from.z,to.x,to.z]));
                        ++nativeGrazes;
                    }
                }else{++longBlocked;if(forward.hit||forward.startSolid)++longPhysicalBlocked;}
            }
        }
        REQUIRE(longClear==38730&&longBlocked==110601&&longPhysicalBlocked>20000&&nativeGrazes<=119,@"full-board native LOS proof incomplete");
        printf("native long sight clear=%d blocked=%d real obstacles=%d zero-length corner grazes=%d\n",longClear,longBlocked,longPhysicalBlocked,nativeGrazes);
        for(int x=-1;x<=1;x+=2)for(int z=-1;z<=1;z+=2){
            simd_float3 p={x*7.5f,.2f,z*7.5f};
            WorldTrace h=[depot.collision traceFrom:p to:p-(simd_float3){0,.6f,0} mins:zero maxs:zero purpose:WorldTraceSolid];
            REQUIRE(!h.hit&&!h.startSolid,@"one of four genuine deck apertures has an unexpected solid floor");
        }
        // Keep the live camera, stencil shadows, bloom, HUD and time fixed.
        // Confirm that both the real game fog and the shot light reach BSP pixels.
        @autoreleasepool {
            NSImage *gameplay=RenderImage(r,portrait);
            NSDictionary *stats=depot.staticWorld.metalGeometryStats;
            NSUInteger frames=[stats[@"encodedFrames"] unsignedIntegerValue];
            REQUIRE(frames && [stats[@"lastDraws"] unsignedIntegerValue] && !depot.staticWorld.node.geometry &&
                    !depot.staticWorld.node.childNodes.count,@"actual orbital BSP did not encode Metal geometry draws");
            __block NSUInteger propBatches=0,propRGB=0;
            [depot.staticWorld enumerateVertexColors:^(NSString *name,const uint8_t *rgba,NSUInteger count,NSUInteger stride) {
                if (![name hasPrefix:@"textures/perihelion/prop_"]) return;
                propBatches++;
                for (NSUInteger i=0;i<count;i++,rgba+=stride)
                    if (rgba[0]<250 || rgba[1]<250 || rgba[2]<250) propRGB++;
            }];
            REQUIRE([stats[@"lightmapPages"] unsignedIntegerValue] && propBatches && propRGB>4000,
                    @"actual orbital BSP lightmaps or packed prop vertex colors missing");
            [depot.staticWorld setVisibilityTexture:nil bounds:(simd_float4){0}];
            NSImage *visible=RenderImage(r,portrait);
            NSUInteger fogPixels=ChangedPixels(gameplay,visible);
            REQUIRE(fogPixels>100,@"live tactical visibility did not change BSP pixels");
            simd_float3 position=refresh.cameraNode.simdWorldPosition+(simd_float3){0,-5,0};
            BreachEffectLight pulse={.position=position,.color={1,.55f,.2f},.radius=100,.energy=1};
            [depot updateEffectLight:pulse];
            NSUInteger lightPixels=ChangedPixels(visible,RenderImage(r,portrait));
            REQUIRE(lightPixels>25,@"Metal effect light did not change BSP pixels");
            [depot updateEffectLight:(BreachEffectLight){0}];
            [mode updateFog];
            REQUIRE([depot.staticWorld.metalGeometryStats[@"encodedFrames"] unsignedIntegerValue]>=frames+2,
                    @"BSP Metal world did not encode both lighting comparisons");
            printf("Metal BSP fogPixels=%lu lightPixels=%lu propRGB=%lu\n",
                   (unsigned long)fogPixels,(unsigned long)lightPixels,(unsigned long)propRGB);
        }
        int corporal=[g[@"corporal"]intValue];BreachTacticsCell start=Cell(units[corporal]),goal=start;
        REQUIRE(Same([mode drawnCell:corporal],start),@"actual corporal starts on wrong deck cell");
        for(int d=0;d<4;++d)if(OpenEdge(tiles,edges,w,h,start.x,start.z,d)){
            BreachTacticsCell candidate={start.x+DX[d],start.z+DZ[d],0};if(!Occupied(units,candidate)){goal=candidate;break;}
        }
        REQUIRE(!Same(start,goal),@"no real available first move");
        [mode commitHeldMoveTo:goal unit:corporal heading:BreachFacingNone];
        REQUIRE([mode busy],@"real held move did not start native playback");Advance(mode,6);
        REQUIRE(Snapshot(r,portrait,dir,@"03-actual-walk.png"),@"actual walk capture failed");
        REQUIRE(Settle(mode)&&Same([mode drawnCell:corporal],goal),@"actual player order did not reach the selected cell");Advance(mode,45);
        REQUIRE(Snapshot(r,portrait,dir,@"04-arrival-fog-portrait.png"),@"live arrival capture failed");
        [mode orbitBy:1.04 zoomBy:.4 about:CGPointMake(portrait.width/2,portrait.height/2)];Advance(mode,25);
        REQUIRE(Snapshot(r,portrait,dir,@"05-native-orbit-zoom.png"),@"real orbit and pinch capture failed");
        REQUIRE(simd_distance(sky.simdWorldPosition,refresh.cameraNode.simdWorldPosition)<.01f,@"shared sky lost real camera after orbit/zoom");
        REQUIRE(!ActionNode(mode.overlay,@"missions"),@"mission selector visible mid-encounter");
        [mode command:@"missions"];[mode command:@"mission:cold-return"];
        REQUIRE(refresh.worldScene.renderer==depot,@"in-progress encounter must not accept mission switch");
        // Complete the genuine mission through normal game commands. This
        // policy sees the presented state (not the RNG) and only considers
        // current visible enemies, real move previews and actual AP costs.
        int won=0,totalMoves=0,totalShots=0;
        for(int attempt=1;attempt<=3&&!won;++attempt){
            BreachTactics old=[mode presentedTacticsState];int moves=0,shots=0,orders=0;
            if(attempt>1){REQUIRE(TapAction(mode,@"retry"),@"retry real HUD button missing");Advance(mode,35);old=[mode presentedTacticsState];}
            while(old.status==BreachTacticsPlaying&&old.turn<80&&orders++<1000){
                ReviewOrder order=ReviewChoose(&old);BreachTacticsCell cell={0};int cost=0;
                if(order.kind==ReviewMove){
                    cost=BreachTacticsPath(&old,order.unit,order.cell,NULL);REQUIRE(cost>0,@"policy requested an illegal live move");
                    REQUIRE(TapAction(mode,[NSString stringWithFormat:@"unit-%d",order.unit]),@"real squad portrait unavailable");
                    [mode commitHeldMoveTo:order.cell unit:order.unit heading:BreachFacingNone];
                    REQUIRE([mode busy],@"actual campaign move did not start");moves++;
                }else if(order.kind==ReviewShot){
                    REQUIRE(BreachTacticsCanAttack(&old,order.unit,order.target),@"policy requested an illegal live shot");
                    cell=old.units[order.target].cell;cost=BreachTacticsAttackCost;
                    REQUIRE(TapAction(mode,[NSString stringWithFormat:@"unit-%d",order.unit]),@"real squad portrait unavailable");
                    [mode previewCell:cell];REQUIRE(TapAction(mode,@"execute"),@"real attack button unavailable");
                    REQUIRE([mode busy],@"actual campaign shot did not start");shots++;
                    if(shots==1){Advance(mode,18);REQUIRE(Snapshot(r,portrait,dir,[NSString stringWithFormat:@"campaign-%d-first-live-shot.png",attempt]),@"native aimed shot capture failed");}
                }else{REQUIRE(TapAction(mode,@"end"),@"real end-turn button unavailable");}
                REQUIRE(Settle(mode),@"actual campaign order did not settle");
                BreachTactics next=[mode presentedTacticsState];
                if(order.kind==ReviewMove){
                    REQUIRE(Same(next.units[order.unit].cell,order.cell)&&next.units[order.unit].ap==old.units[order.unit].ap-cost,@"actual legal move/AP mismatch");
                }else if(order.kind==ReviewShot){
                    REQUIRE(next.units[order.unit].ap==old.units[order.unit].ap-cost&&next.units[order.target].hp<=old.units[order.target].hp,@"actual shot/AP mismatch");
                }else{REQUIRE(next.status!=BreachTacticsPlaying||next.turn==old.turn+1,@"actual turn did not advance");}
                if(next.destinationIndex>old.destinationIndex){
                    Advance(mode,15);
                    REQUIRE(Snapshot(r,portrait,dir,[NSString stringWithFormat:@"campaign-%d-checkpoint-%d.png",attempt,next.destinationIndex]),@"native checkpoint capture failed");
                }
                old=next;
            }
            won=old.status==BreachTacticsWon;totalMoves+=moves;totalShots+=shots;
            printf("native live mission attempt=%d status=%d turn=%d checkpoints=%d moves=%d shots=%d corporalHP=%d\n",attempt,old.status,old.turn,old.destinationIndex,moves,shots,old.units[old.map->corporal].hp);
            if(won){
                REQUIRE(old.destinationIndex==5&&old.units[old.map->corporal].hp>0&&moves>20&&shots>0,@"victory did not actually traverse all objectives");
                REQUIRE(Snapshot(r,portrait,dir,[NSString stringWithFormat:@"campaign-%d-native-victory.png",attempt]),@"native victory capture failed");
            }else{REQUIRE(old.status==BreachTacticsLost,@"live playthrough exceeded the ordinary tactical turn/action budget");}
        }
        REQUIRE(won&&totalMoves>20&&totalShots>0,@"actual game did not complete the five waypoints and extraction in three normal attempts");
        // Clearly separate unmodified live gameplay screenshots above from
        // environment-only review cameras below. Clear the Metal visibility
        // mask and dynamic-node fog modifiers while keeping Q3/PVS/lighting.
        [depot.staticWorld setVisibilityTexture:nil bounds:(simd_float4){0}];
        WorldEnumerateStaticMaterials(depot,^(NSString *name,SCNMaterial *m){
            NSMutableDictionary *mods=[m.shaderModifiers mutableCopy];[mods removeObjectForKey:SCNShaderModifierEntryPointFragment];m.shaderModifiers=mods;
        });
        SCNScene *scene=[SCNScene scene];[depot.node removeFromParentNode];[scene.rootNode addChildNode:depot.node];
        [sky removeFromParentNode];[scene.rootNode addChildNode:sky];
        SCNNode *camera=[SCNNode node];camera.camera=[SCNCamera camera];[scene.rootNode addChildNode:camera];
        camera.camera.fieldOfView=64;camera.camera.zNear=.1;camera.camera.zFar=120;
        r.overlaySKScene=nil;r.pointOfView=camera;r.scene=scene;CGSize landscape=CGSizeMake(960,640);
        struct {const char *name;simd_float3 pos,target;} shots[]={
            {"06-environment-only-south-overview.png",{22,19,26},{0,-1,0}},
            {"07-environment-only-receiver-bridge.png",{13,6,-6},{-9,-3,8}},
            {"08-environment-only-crown.png",{-10,3,-16},{1,-2,-3}},
            {"09-environment-only-deep-reactor.png",{0,7,10},{2,-5,-5}},
            {"10-environment-only-warm-loading.png",{-10,3,14},{9,0,17}}
        };
        for(int i=0;i<(int)(sizeof(shots)/sizeof(shots[0]));++i){
            camera.simdPosition=shots[i].pos;[camera simdLookAt:shots[i].target up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];sky.simdWorldPosition=camera.simdWorldPosition;
            [depot updateForCamera:camera viewport:landscape time:2];[SCNTransaction flush];
            REQUIRE(Snapshot(r,landscape,dir,@(shots[i].name)),@"actual environment-only capture failed");
        }
        NSDictionary *finalStats=depot.staticWorld.metalGeometryStats;
        printf("PASS actual mission chooser and order playback, native GPU=%s physicalFloor=%d cardinal=%d diagonal=%d openSight=%d blockedSight=%d encodedFrames=%lu lastDraws=%lu\n",
               device.name.UTF8String,floor,cardinal,diagonal,sightOpen,sightBlocked,
               (unsigned long)[finalStats[@"encodedFrames"] unsignedIntegerValue],
               (unsigned long)[finalStats[@"lastDraws"] unsignedIntegerValue]);
        return 0;
    }
}
