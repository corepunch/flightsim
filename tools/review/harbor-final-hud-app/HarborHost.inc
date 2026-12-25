// This file is compiled only into the isolated, instrumented native Harbor app.
// Real LocalHost/SCNView updates, HSession ticks, HUD, physics and drawable callbacks.
#import "../../../plugins/city/tests/Review.h"
#import <mach/mach.h>
#import <malloc/malloc.h>
#include "HarborResourceLedger.inc"
static _Atomic unsigned long long HQCompleted;
static _Atomic uint64_t HQLastMicros;
static _Atomic uint32_t HQCadenceSlots[180];
static _Atomic unsigned HQCadenceCount;
static void HQCadence(void) {
 uint64_t now=(uint64_t)(CACurrentMediaTime()*1e6),was=atomic_exchange(&HQLastMicros,now);
 if(was && now>was) atomic_store(&HQCadenceSlots[atomic_fetch_add(&HQCadenceCount,1)%180],(uint32_t)MIN((uint64_t)UINT32_MAX,now-was));
}
static int HQSortU32(const void*a,const void*b){uint32_t x=*(const uint32_t*)a,y=*(const uint32_t*)b;return (x>y)-(x<y);}
static NSDictionary *HQFrameCadence(void){
 uint32_t v[180];unsigned n=MIN((unsigned)180,atomic_load(&HQCadenceCount));
 if(!n)return @{};
 for(unsigned i=0;i<n;i++)v[i]=atomic_load(&HQCadenceSlots[i]);
 qsort(v,n,sizeof(v[0]),HQSortU32);
 return @{@"n":@(n),@"medianUs":@(v[(n-1)/2]),@"p95Us":@(v[(n-1)*95/100]),@"p99Us":@(v[(n-1)*99/100])};
}
// A QA-only mark for independent WindowServer sampling. These 32 quads live
// inside the game's existing SpriteKit scene and travel through the very same
// CAMetalDrawable as the world. The observer separately sees and verifies each ID.
// No framework render/source modifications, target, timer, or alternate world.
static __weak SKScene *HQTaggedScene;
static SKSpriteNode *HQTagBits[32];
static void HQStamp(SKScene *hud,NSUInteger stage,NSUInteger serial,NSString *folder) {
    if(!getenv("HARBOR_WINDOW_WITNESS"))return;
    if(HQTaggedScene!=hud) {
        HQTaggedScene=hud;SKSpriteNode *rail=[SKSpriteNode spriteNodeWithColor:SKColor.magentaColor size:CGSizeMake(200,20)];
        rail.name=@"QA:WindowServer frame ID";rail.zPosition=1000000;rail.anchorPoint=CGPointZero;rail.position=CGPointMake(6,7);
        [hud addChild:rail];
        for(unsigned bit=0;bit<32;bit++){
            SKSpriteNode *p=[SKSpriteNode spriteNodeWithColor:SKColor.blackColor size:CGSizeMake(6,10)];
            p.anchorPoint=CGPointZero;p.position=CGPointMake(4+bit*6,5);HQTagBits[bit]=p;[rail addChild:p];
        }
    }
    const unsigned seq=(unsigned)(serial&4095),phase=(unsigned)(stage&7);
    const uint32_t code=(0xd6u<<24)|(phase<<21)|(seq<<9)|(1u<<8)|((seq*29u+phase*47u+13u)&255u);
    for(unsigned i=0;i<32;i++) HQTagBits[i].color=(code&(1u<<(31-i)))?SKColor.greenColor:SKColor.redColor;
    static _Atomic unsigned exportState;unsigned expected=0;
    if(atomic_compare_exchange_strong(&exportState,&expected,1))
       dispatch_async(dispatch_get_main_queue(),^{
          NSWindow *window=NSApp.keyWindow?:NSApp.mainWindow;BOOL exported=NO;
          if(window&&window.windowNumber>0&&window.visible&&(window.occlusionState&NSWindowOcclusionStateVisible)){
             NSString *path=[folder stringByAppendingPathComponent:@"window.txt"];
             exported=[[@(window.windowNumber) stringValue] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
          }
          atomic_store(&exportState,exported?2u:0u);
       });
}
static NSUInteger HQObservedStage(NSString *folder,NSUInteger stage) {
    char p[4096];int k=snprintf(p,sizeof(p),"%s/stage-%lu.count",folder.fileSystemRepresentation,(unsigned long)stage);
    if(k<=0||(size_t)k>=sizeof(p))return 0;
    FILE *f=fopen(p,"r");if(!f)return 0;unsigned long count=0;if(fscanf(f,"%lu",&count)!=1)count=0;fclose(f);return (NSUInteger)count;
}

// Unmarked control: after the fixed input ticks & actual native submission barrier,
// export this game's window once per phase. Independently validate a nonblank
// on-window A/B frame rather than draw a test tag or continuously acquire the desktop.
static BOOL HQOrdinaryPhase(NSString*folder,NSUInteger phase) {
    static NSInteger announced=-1;
    if(announced!=(NSInteger)phase) {
      announced=phase;
      dispatch_async(dispatch_get_main_queue(),^{
        NSWindow*w=NSApp.keyWindow?:NSApp.mainWindow;ReviewRequire(w.windowNumber>0&&w.visible,@"owned ordinary window");
        NSString*p=[folder stringByAppendingPathComponent:[NSString stringWithFormat:@"ordinary-%lu.want",(unsigned long)phase]];
        [[@(w.windowNumber) stringValue] writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:NULL];
      });
    }
    return [[NSFileManager defaultManager]fileExistsAtPath:[folder stringByAppendingPathComponent:[NSString stringWithFormat:@"ordinary-%lu.seen",(unsigned long)phase]]];
}
static NSUInteger HQStage,HQTicks,HQAttempts,HQWindowProof;
static unsigned long long HQPostFinalDraw;
static unsigned long long HQInitialDraw;
static BOOL HQReady,HQDone;
static simd_float4x4 HQPose;
void HarborQADidRender(id<SCNSceneRenderer> r,SCNView *presenter) {
 if(getenv("HARBOR_HOST_OUTPUT")){
    if(!presenter.window||!presenter.rendersContinuously||presenter.scene!=r.scene)return;
    HQCadence();atomic_fetch_add(&HQCompleted,1);
 }
}
// The new presenter's callback is strictly stronger than a submitted render:
// it fires only when an actual CAMetalDrawable completed presentation.
static _Atomic unsigned long long HQDirectDisplayed,HQDisplayCalls,HQSubmits;
static _Atomic uint64_t HQLastID;
void HarborQAWillPresent(id<CAMetalDrawable> drawable,NSWindow *w){
    unsigned long long i=atomic_fetch_add(&HQSubmits,1);
    if(i<3||i%120==0) { fprintf(stderr,"PRESENT_REQUEST %llu window=%ld visible=%d occluded=%d id=%llu fmt=%lu drawableSize=%lux%lu\n",i,(long)w.windowNumber,w.visible,(w.occlusionState&NSWindowOcclusionStateVisible)==0,(unsigned long long)drawable.drawableID,(unsigned long)drawable.texture.pixelFormat,(unsigned long)drawable.texture.width,(unsigned long)drawable.texture.height);fflush(stderr); }
}
void HarborQADidDisplay(id<CAMetalDrawable> drawable) {
 unsigned long long i=atomic_fetch_add(&HQDisplayCalls,1);atomic_store(&HQLastID,drawable.drawableID);
 if(i<4||i%120==0){fprintf(stderr,"PRESENT_CALLBACK %llu id=%llu at=%.9f now=%.9f\n",i,(unsigned long long)drawable.drawableID,drawable.presentedTime,CACurrentMediaTime());fflush(stderr);}
 if(getenv("HARBOR_HOST_OUTPUT") && drawable.drawableID>0){
    // Distinct present callbacks are transport receipts, NOT proof of scanout:
    // this public virtual display supplies zero presentedTime even when pixels
    // are visible. A separate process must decode that phase's actual window frames.
    HQCadence();atomic_fetch_add(&HQCompleted,1);
    if(drawable.presentedTime>0)atomic_fetch_add(&HQDirectDisplayed,1);
 }
}
BOOL HarborQAPose(simd_float4x4 *out) { if(!HQReady)return NO;*out=HQPose;return YES; }
// Read the actual dimensions used by SceneKitRefresh for terrain/camera projection.
// This diagnostic calls its existing renderer method; it never sets or synthesizes a drawable size.
@interface SceneKitRefresh (HarborHUDQADrawableMetrics)
- (CGSize)drawableSize;
@end
@interface RenderTextures (HarborQA)
+ (NSDictionary *)harborQACount;
@end
// Read-only visibility provenance for one published native nighttime frame.
// Report real scene intersections. These hints do not enter or mask the visual gate.
static void HDNightPixel(NSString *folder,HSession *session,SceneKitRefresh *refresh) {
    NSWindow *window=NSApp.keyWindow?:NSApp.mainWindow;id surface=window.contentView;
    id<SCNSceneRenderer> renderer=nil;
    if([surface conformsToProtocol:@protocol(SCNSceneRenderer)])renderer=surface;
    else if([surface respondsToSelector:NSSelectorFromString(@"worldRenderer")])renderer=[surface valueForKey:@"worldRenderer"];
    if(!renderer||renderer.scene!=refresh.scene)return;
    const CGFloat x=590.5,y=271.5,w=refresh.drawableSize.width,h=refresh.drawableSize.height;
    if(w!=1024||h!=640)return;
    NSMutableArray *all=[NSMutableArray array];
    // Both origins are reported. Camera-space ray & reprojection are recorded to avoid
    // misattributing a model by a seemingly similar screen coordinate.
    for(NSNumber *flip in @[@YES,@NO]){
        CGFloat sy=flip.boolValue?h-y:y;
        SCNVector3 n=[renderer unprojectPoint:SCNVector3Make(x,sy,0)];
        SCNVector3 f=[renderer unprojectPoint:SCNVector3Make(x,sy,.99995)];
        if(!isfinite(n.x)||!isfinite(f.x))continue;
        NSArray<SCNHitTestResult *> *hits=[renderer.scene.rootNode hitTestWithSegmentFromPoint:n toPoint:f options:@{SCNHitTestBackFaceCullingKey:@NO}];
        NSMutableArray *rows=[NSMutableArray array];
        for(SCNHitTestResult *hit in hits){
            if(rows.count>=24)break;
            SCNNode *node=hit.node; NSMutableArray *names=[NSMutableArray array];
            for(SCNNode *p=node;p;p=p.parentNode)[names addObject:p.name?:@""];
            SCNGeometry *g=node.geometry;SCNMaterial *mat=(g.materials.count&&hit.geometryIndex>=0)?g.materials[(NSUInteger)hit.geometryIndex%g.materials.count]:nil;
            SCNVector3 p=hit.worldCoordinates,q=[renderer projectPoint:p];float dx=p.x-n.x,dy=p.y-n.y,dz=p.z-n.z;
            [rows addObject:@{@"ancestry":names,@"geometry":g.name?:@"",@"material":mat.name?:@"",@"element":@(hit.geometryIndex),@"triangle":@(hit.faceIndex),
             @"point":@[@(p.x),@(p.y),@(p.z)],@"worldDistance":@(sqrtf(dx*dx+dy*dy+dz*dz)),@"projection":@[@(q.x),@(q.y),@(q.z)]}];
        }
        [all addObject:@{@"bottom_origin":flip,@"near":@[@(n.x),@(n.y),@(n.z)],@"far":@[@(f.x),@(f.y),@(f.z)],@"hits":rows}];
    }
    HHUD*hud=(id)session.hud;NSMutableArray *overlay=[NSMutableArray array];
    // CGPoint in SKScene local 720 space; the raw full-frame pixel and content aspect are known.
    CGPoint sk=CGPointMake(x*hud.size.width/w,(h-y)*hud.size.height/h);
    for(SKNode *a in [hud nodesAtPoint:sk])if(a.name)[overlay addObject:a.name];
    NSDictionary *d=@{@"pixelTopLeft":@[@590,@271],@"canvas":@[@(hud.size.width),@(hud.size.height)],@"skXY":@[@(sk.x),@(sk.y)],@"SKBoundsNamesNotCoverage":overlay,@"rays":all};
    NSData *data=[NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingSortedKeys error:NULL];
    ReviewRequire([data writeToFile:[folder stringByAppendingPathComponent:@"night-van-ray.json"] atomically:YES],@"write completed native visibility diagnostic");
}

static void HQTake(NSString *stage,NSString *folder,HSession *session,SceneKitRefresh *refresh){
 id<MTLDevice> d=MTLCreateSystemDefaultDevice();
 task_vm_info_data_t vm={0};mach_msg_type_number_t n=TASK_VM_INFO_COUNT;ReviewRequire(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)==KERN_SUCCESS,@"footprint");
 malloc_statistics_t h={0};malloc_zone_statistics(NULL,&h);
 NSDictionary *receipt=@{@"physical":@(vm.phys_footprint),@"mallocLive":@(h.size_in_use),@"mallocBlocks":@(h.blocks_in_use),@"mallocAllocated":@(h.size_allocated),@"device":@(d.currentAllocatedSize),@"urlCache":[RenderTextures harborQACount],@"drawnFrames":@(atomic_load(&HQCompleted)),@"directPresented":@(atomic_load(&HQDirectDisplayed)),@"lastFrameIntervals":HQFrameCadence(),@"stageTicks":@(HQTicks),@"renderAttempts":@(HQAttempts),@"submissions":@(atomic_load(&HQSubmits)),@"displayCallbacks":@(atomic_load(&HQDisplayCalls)),@"windowServerDistinctIDs":@(HQWindowProof),@"lastDrawableID":@(atomic_load(&HQLastID)),@"activeCars":@(session.world.cars.count),@"activeNPCs":@(session.world.npcs.count),@"simulation":@(session.world.elapsed),@"width":@(refresh.viewSize.width),@"height":@(refresh.viewSize.height),@"drawableWidth":@(refresh.drawableSize.width),@"drawableHeight":@(refresh.drawableSize.height),@"cameraX":@(refresh.cameraNode.simdWorldPosition.x),@"cameraZ":@(refresh.cameraNode.simdWorldPosition.z)};
 NSData *data=[NSJSONSerialization dataWithJSONObject:receipt options:NSJSONWritingSortedKeys error:NULL];
 ReviewRequire([data writeToFile:[folder stringByAppendingPathComponent:[stage stringByAppendingString:@"-process.json"]] atomically:YES],@"save host receipt");
 if([stage isEqual:@"B1"] && atoi(getenv("HARBOR_FIXED_HOUR")?:"0")==23) HDNightPixel(folder,session,refresh);
 if(HObserved) HSnapshot(folder,stage,d,refresh.scene);
 printf("HOST %s %s\n",stage.UTF8String,[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding].UTF8String);fflush(stdout);
}
static void HQAdvance(HSession *session,SceneKitRefresh *refresh) {
 if(HQDone)return;
 NSString *folder=@(getenv("HARBOR_HOST_OUTPUT"));NSArray *labels=@[@"A0",@"B1",@"A1",@"B2",@"A2",@"B3",@"A3",@"settled"];
 BOOL b=(HQStage==1||HQStage==3||HQStage==5)&&!getenv("HARBOR_STATIONARY");
 simd_float3 eye=b?(simd_float3){-566,2.42,-141.16}:(simd_float3){862,1.8,-426};
 simd_float3 aim=b?(simd_float3){-585,.91,-143.80}:(simd_float3){849,1.5,-405};
 if(!HQAttempts){atomic_store(&HStage,(unsigned)(HQStage+1));HQInitialDraw=atomic_load(&HQCompleted);
   SCNNode *c=SCNNode.node;c.simdPosition=eye;[c simdLookAt:aim up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];HQPose=c.simdTransform;HQReady=YES;
   session.world.photoMode=YES;session.world.player.position=eye.xz;
 }
 // Only replace the user's controls by zero and fix step size for reproducibility.
 // The actual game's session updates the simulation, gameplay, HUD and presentation.
 NSUInteger frames=HQStage==7?180:90;
 HQAttempts++;HQStamp((SKScene *)session.hud,HQStage,HQAttempts,folder);
 if(HQTicks<frames){[session tick:1.f/60 input:(HarborInput){0} viewport:refresh.viewSize];HQTicks++;
    if(HQTicks==frames)HQPostFinalDraw=atomic_load(&HQCompleted);
 }
 // Measure exactly the same simulation tick. If a drawable is late, continue
 // rendering and waiting for actual delivery, not extra vehicle/NPC movement.
 BOOL unmarked=getenv("HARBOR_UNMARKED_PHASES")!=NULL;
 if(!unmarked && HQTicks>=frames)HQWindowProof=HQObservedStage(folder,HQStage);
 BOOL delivered=atomic_load(&HQCompleted)-HQInitialDraw>=frames-1&&atomic_load(&HQCompleted)>HQPostFinalDraw;
 BOOL windowSeen=unmarked?(HQTicks>=frames&&delivered&&HQOrdinaryPhase(folder,HQStage)):HQWindowProof>=frames-2;
 if(HQTicks<frames||atomic_load(&HQCompleted)-HQInitialDraw<frames-1||atomic_load(&HQCompleted)<=HQPostFinalDraw||!windowSeen){
    if(HQAttempts==120||HQAttempts==300)fprintf(stderr,"PRESENT_BARRIER ticks=%lu tries=%lu encoded=%llu callback=%llu confirmed=%llu\n",(unsigned long)HQTicks,(unsigned long)HQAttempts,atomic_load(&HQSubmits),atomic_load(&HQDisplayCalls),atomic_load(&HQCompleted));
    ReviewRequire(HQAttempts<2600,@"Missing independently decoded visible window frames at matched native phase; see observer report");return;
 }
 LCCityScenery *city=(id)refresh.worldScene.renderer;
 if(!city.buildingsReady){ReviewRequire(HQAttempts<650,@"normal app timed out assembling street");return;}
 HQTake(labels[HQStage],folder,session,refresh);
 if(++HQStage>=labels.count){HQDone=YES;dispatch_async(dispatch_get_main_queue(),^{[NSApp terminate:nil];});return;}
 HQTicks=HQAttempts=HQWindowProof=0;
}
