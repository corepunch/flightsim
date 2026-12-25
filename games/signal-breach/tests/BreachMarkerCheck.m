// Normal native level and ordinary inputs. Count actual live and retained
// SceneKit marker nodes; verify positions, colors and the exact paused image
// when a fresh ring is reused for different cells and then returned.
#import "TacticsNativeWitness.h"
#import "../cgame/BreachBoard.h"
#define CHECK(v) do { if(!(v)){fprintf(stderr,"marker pool: %s (%d)\n",#v,__LINE__);return 1;} } while(0)

typedef struct {
    NSUInteger peak, distinct;
    uint8_t seen[BreachTacticsMaxPath];
} MarkerEvidence;

static NSArray<SCNNode *> *MarkerNodes(SCNRenderer *renderer) {
    NSMutableArray *nodes=[NSMutableArray array];
    [renderer.scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
        if([n.name isEqual:@"Tactical preview marker"]) [nodes addObject:n];
    }];
    return nodes;
}
static BOOL CheckMarkers(SCNRenderer *renderer,const BreachTacticsMap *map,
                         const GridCell *cells,int count,uint32_t tint,MarkerEvidence *e) {
    NSArray *nodes=MarkerNodes(renderer);int live=0;
    NSColor *color=[NSColor colorWithRed:(tint>>16)/255.f green:((tint>>8)&255)/255.f blue:(tint&255)/255.f alpha:1];
    // Paths and target footprints contain no duplicate coordinates on this
    // real Thermal mission, which has no charged ranged species.
    bool matched[BreachTacticsMaxPath]={0};
    for(SCNNode *node in nodes) {
        if(node.hidden)continue;
        int found=-1;
        for(int i=0;i<count;i++)if(simd_distance(node.simdPosition,BreachBoardCenter(map,cells[i],.026f))<.0001f){found=i;break;}
        SCNMaterial *material=node.geometry.firstMaterial;
        if(found<0||matched[found]||node.castsShadow||!material.readsFromDepthBuffer||!material.writesToDepthBuffer||
           !material.doubleSided||![material.diffuse.contents isEqual:color]){
            NSLog(@"Preview mismatch: position %.3f/%.3f/%.3f expected index %d, hidden %d, color %@ expected %@, depth %d/%d",
                  node.position.x,node.position.y,node.position.z,found,node.hidden,material.diffuse.contents,color,
                  material.readsFromDepthBuffer,material.writesToDepthBuffer);
            return NO;
        }
        matched[found]=true;live++;
        GridCell c=cells[found];size_t key=(c.level*map->height+c.z)*map->width+c.x;
        if(key>=sizeof e->seen)return NO;
        if(!e->seen[key]) {e->seen[key]=1;e->distinct++;}
    }
    if(live!=count){NSLog(@"Preview live=%d expected=%d retained=%lu",live,count,(unsigned long)nodes.count);return NO;}
    e->peak=MAX(e->peak,(NSUInteger)count);
    if(nodes.count!=e->peak){NSLog(@"Retained marker=%lu, actual high-water=%lu",(unsigned long)nodes.count,(unsigned long)e->peak);return NO;}
    return YES;
}
static BOOL SameState(BreachTactics a,BreachTactics b) {
    if(a.map!=b.map||a.unitCount!=b.unitCount||a.status!=b.status||a.turn!=b.turn||
       a.destinationIndex!=b.destinationIndex||a.heldUnits!=b.heldUnits)return NO;
    for(int i=0;i<a.unitCount;i++){
        BreachTacticsUnit x=a.units[i],y=b.units[i];
        if(!Same(x.cell,y.cell)||x.ap!=y.ap||x.hp!=y.hp||x.enemy!=y.enemy||x.role!=y.role)return NO;
    }
    return YES;
}
static NSData *PausedPixels(SCNRenderer *renderer,CGSize size,NSURL *dir,NSString *filename) {
    @autoreleasepool {
        [SCNTransaction flush];
        NSImage *photo=[renderer snapshotAtTime:2 withSize:size antialiasingMode:SCNAntialiasingModeNone];
        CGImageRef frame=[photo CGImageForProposedRect:NULL context:nil hints:nil];
        size_t w=size.width,h=size.height;
        if(!frame||CGImageGetWidth(frame)!=w||CGImageGetHeight(frame)!=h)return nil;
        NSMutableData *rgba=[NSMutableData dataWithLength:w*h*4];
        CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
        CGContextRef context=CGBitmapContextCreate(rgba.mutableBytes,w,h,8,w*4,space,
                            kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(space);if(!context)return nil;
        CGContextDrawImage(context,CGRectMake(0,0,w,h),frame);CGContextRelease(context);
        if(filename) {
            NSBitmapImageRep *rep=[[NSBitmapImageRep alloc]initWithCGImage:frame];
            NSData *png=[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
            if(png.length<3500||![png writeToURL:[dir URLByAppendingPathComponent:filename] atomically:YES])return nil;
        }
        return rgba;
    }
}
static BOOL ReuseSameImage(id<PerihelionWitnessMode> mode,SCNRenderer *r,CGSize lens,
                           NSURL *out,MarkerEvidence *e) {
    @autoreleasepool {
        BreachTactics initial=[mode presentedTacticsState];
        int u=initial.map->corporal,n=0,m=0;
        GridCell routeA[BreachTacticsMaxAP],routeB[BreachTacticsMaxAP],a={0},b={0};
        if(!TapAction(mode,[NSString stringWithFormat:@"unit-%d",u]))return NO;
        Advance(mode,45);initial=[mode presentedTacticsState];
        // Find two different ordinary available paths, preferably longer
        // than one cell, without teleporting the camera or any actor.
        for(int z=0;z<initial.map->height;z++)for(int x=0;x<initial.map->width;x++){
            GridCell c={x,z,0},p[BreachTacticsMaxAP];
            int len=BreachTacticsPath(&initial,u,c,p);
            if(len>n){n=len;a=c;memcpy(routeA,p,len*sizeof *p);}
        }
        if(n<2){NSLog(@"Marker witness: no initial legal path of two or more steps");return NO;}
        for(int z=0;z<initial.map->height;z++)for(int x=0;x<initial.map->width;x++){
            GridCell c={x,z,0},p[BreachTacticsMaxAP];int len=BreachTacticsPath(&initial,u,c,p);
            // The initial squad must pass through one legal first cell.
            // A different later path cell still moves a pooled ring; a
            // merely shorter prefix of A would only hide some rings.
            BOOL relocated=NO;
            for(int j=0;j<len&&j<n;j++)if(!Same(routeA[j],p[j]))relocated=YES;
            if(len>m&&!Same(a,c)&&relocated){m=len;b=c;memcpy(routeB,p,len*sizeof *p);}
        }
        if(m<1||MarkerNodes(r).count){NSLog(@"Marker witness: missing distinct legal later step, or preexisting pool: A=%d B=%d rings=%lu",n,m,(unsigned long)MarkerNodes(r).count);return NO;}
        NSLog(@"Marker witness: actual paths A=(%d,%d),%d steps B=(%d,%d),%d steps",a.x,a.z,n,b.x,b.z,m);
        [mode previewCell:a];
        if(!CheckMarkers(r,initial.map,routeA,n,0x68dbe5,e)){Snapshot(r,lens,out,@"marker-fresh-state-failed.png");return NO;}
        NSData *fresh=PausedPixels(r,lens,out,@"marker-fresh.png");
        NSData *stable=PausedPixels(r,lens,out,@"marker-fresh-repeat.png");
        if(!fresh||![fresh isEqualToData:stable]){NSLog(@"Marker witness: unchanged fresh image not repeatable");return NO;}
        [mode previewCell:b];
        if(!CheckMarkers(r,initial.map,routeB,m,0x68dbe5,e)){Snapshot(r,lens,out,@"marker-alternate-state-failed.png");return NO;}
        [mode previewCell:a];
        if(!CheckMarkers(r,initial.map,routeA,n,0x68dbe5,e)||
           !SameState(initial,[mode presentedTacticsState])){Snapshot(r,lens,out,@"marker-reused-state-failed.png");return NO;}
        NSData *reused=PausedPixels(r,lens,out,@"marker-reused.png");
        if(!reused||![fresh isEqualToData:reused]){NSLog(@"Marker witness: genuinely reused image differs from fresh and repeat");return NO;}
        // Correctly return all nodes to the bounded pool on deselection.
        if(!TapAction(mode,[NSString stringWithFormat:@"unit-%d",u]))return NO;
        return CheckMarkers(r,initial.map,NULL,0,0,e);
    }
}
static BOOL PlayWithPreviews(id<PerihelionWitnessMode> mode,SCNRenderer *r,MarkerEvidence *e) {
    int moves=0,shots=0,uses=0;
    for(int order=0;order<1400;order++) @autoreleasepool {
        BreachTactics old=[mode presentedTacticsState];
        if(old.status!=BreachTacticsPlaying){
            printf("marker route status=%d turns=%d moves=%d shots=%d uses=%d retained=%lu historical-cells=%lu\n",
                   old.status,old.turn,moves,shots,uses,(unsigned long)e->peak,(unsigned long)e->distinct);
            return old.status==BreachTacticsWon&&old.destinationIndex==old.map->destinationCount&&moves>50&&shots>0&&uses>0;
        }
        int unit=-1;for(int u=0;u<old.unitCount;u++)if(BreachTacticsCanUse(&old,u)){unit=u;break;}
        ReviewOrder o=ReviewChoose(&old);
        if(unit>=0) {
            if(!TapAction(mode,[NSString stringWithFormat:@"unit-%d",unit])||!TapAction(mode,@"execute"))return NO;
            uses++;
        } else if(o.kind==ReviewMove) {
            GridCell path[BreachTacticsMaxAP];int n=BreachTacticsPath(&old,o.unit,o.cell,path);
            if(n<=0||!TapAction(mode,[NSString stringWithFormat:@"unit-%d",o.unit]))return NO;
            [mode previewCell:o.cell];
            if(!CheckMarkers(r,old.map,path,n,0x68dbe5,e)||!SameState(old,[mode presentedTacticsState]))return NO;
            [mode commitHeldMoveTo:o.cell unit:o.unit heading:BreachFacingNone];
            if(![mode busy]||!Settle(mode))return NO;
            BreachTactics now=[mode presentedTacticsState];
            if(!Same(now.units[o.unit].cell,o.cell)||now.units[o.unit].ap!=old.units[o.unit].ap-n)return NO;
            moves++;
        } else if(o.kind==ReviewShot) {
            if(!TapAction(mode,[NSString stringWithFormat:@"unit-%d",o.unit]))return NO;
            BreachAttackLine line=BreachTacticsAttackLine(&old,o.unit,old.units[o.unit].cell,o.target);
            BreachTacticsUnit t=old.units[o.target];
            BreachTacticsFog fog={0};BreachTacticsUpdateFog(&fog,&old);
            int side=BreachFootprintSide(t),n=0;GridCell cells[9];
            for(int z=0;z<side;z++)for(int x=0;x<side;x++){
                GridCell c={t.cell.x+x,t.cell.z+z,t.cell.level};
                if(BreachTacticsVisibility(&fog,old.map,c)==BreachVisible)cells[n++]=c;
            }
            if(line.damage<=0||!n)return NO;
            [mode previewCell:line.to];
            if(!CheckMarkers(r,old.map,cells,n,0xf78375,e)||!SameState(old,[mode presentedTacticsState])||
               !TapAction(mode,@"execute")||![mode busy]||!Settle(mode))return NO;
            BreachTactics now=[mode presentedTacticsState];
            if(now.units[o.unit].ap!=old.units[o.unit].ap-BreachTacticsAttackCost)return NO;
            shots++;
        } else if(!TapAction(mode,@"end"))return NO;
        if(!Settle(mode)||!CheckMarkers(r,old.map,NULL,0,0,e))return NO;
    }
    return NO;
}
int main(int argc,const char **argv){@autoreleasepool {
    CHECK(argc==4&&!strcmp(argv[2],"--breach-level")&&!strcmp(argv[3],"thermal-plant"));
    [NSApplication sharedApplication];EngineRegisterPackages(EngineRegistry.shared);FSSetGame(@"SignalBreach");
    NSURL *out=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();CHECK(device);
    CGSize lens=CGSizeMake(540,1170);SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil];
    SceneKitRefresh *rf=[[SceneKitRefresh alloc]initWithRenderer:r size:lens];[rf buildLocalWorld];
    Class cls=[EngineRegistry.shared localGameMode:FSGame()];CHECK(cls);
    id<PerihelionWitnessMode> mode=[[cls alloc]initWithRefresh:rf size:lens];
    r.scene=rf.scene;r.pointOfView=rf.cameraNode;r.overlaySKScene=mode.overlay;
    Advance(mode,45);[rf.worldScene bakeWithQueue:r.commandQueue];
    CHECK([((BreachDepot*)rf.worldScene.renderer).levelIdentifier isEqual:@"thermal-plant"]);
    MarkerEvidence evidence={0};CHECK(ReuseSameImage(mode,r,lens,out,&evidence));
    printf("marker fresh and reused raw RGBA frames are byte-identical; actual warmed native renderer\n");
    [rf printStats];
    CHECK(PlayWithPreviews(mode,r,&evidence));
    CHECK(evidence.distinct>100&&evidence.peak<evidence.distinct);
    const NSUInteger peak=evidence.peak;
    [rf printStats];
    // Retry through the production command, neither force a seed nor move
    // any actor. A second full ordinary route may choose different shots.
    [mode command:@"retry"];Advance(mode,45);
    CHECK([mode presentedTacticsState].status==BreachTacticsPlaying&&MarkerNodes(r).count==peak);
    CHECK(PlayWithPreviews(mode,r,&evidence));
    CHECK(evidence.peak>=peak&&evidence.distinct>100);
    [rf printStats];
    CHECK(TapAction(mode,@"missions")&&TapAction(mode,@"mission:cold-return"));Advance(mode,45);
    CHECK([((BreachDepot*)rf.worldScene.renderer).levelIdentifier isEqual:@"cold-return"]&&!MarkerNodes(r).count);
    printf("native marker pool: two real wins, %lu historical marked cells, only %lu retained rings, exact raw frame equality, zero on scene release\n",
           (unsigned long)evidence.distinct,(unsigned long)evidence.peak);
    return 0;
}}
