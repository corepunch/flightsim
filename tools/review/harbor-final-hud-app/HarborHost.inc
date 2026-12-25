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
static NSUInteger HQStage,HQTicks;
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
static _Atomic unsigned long long HQDirectDisplayed;
void HarborQADidDisplay(id<CAMetalDrawable> drawable) {
 if(getenv("HARBOR_HOST_OUTPUT") && drawable.presentedTime>0 && drawable.drawableID>0){
    HQCadence();atomic_fetch_add(&HQDirectDisplayed,1); atomic_fetch_add(&HQCompleted,1);
 }
}
BOOL HarborQAPose(simd_float4x4 *out) { if(!HQReady)return NO;*out=HQPose;return YES; }
@interface RenderTextures (HarborQA)
+ (NSDictionary *)harborQACount;
@end
static void HQTake(NSString *stage,NSString *folder,HSession *session,SceneKitRefresh *refresh){
 id<MTLDevice> d=MTLCreateSystemDefaultDevice();
 task_vm_info_data_t vm={0};mach_msg_type_number_t n=TASK_VM_INFO_COUNT;ReviewRequire(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)==KERN_SUCCESS,@"footprint");
 malloc_statistics_t h={0};malloc_zone_statistics(NULL,&h);
 NSDictionary *receipt=@{@"physical":@(vm.phys_footprint),@"mallocLive":@(h.size_in_use),@"mallocBlocks":@(h.blocks_in_use),@"mallocAllocated":@(h.size_allocated),@"device":@(d.currentAllocatedSize),@"urlCache":[RenderTextures harborQACount],@"drawnFrames":@(atomic_load(&HQCompleted)),@"directPresented":@(atomic_load(&HQDirectDisplayed)),@"lastFrameIntervals":HQFrameCadence(),@"stageTicks":@(HQTicks),@"activeCars":@(session.world.cars.count),@"activeNPCs":@(session.world.npcs.count),@"simulation":@(session.world.elapsed),@"width":@(refresh.viewSize.width),@"height":@(refresh.viewSize.height),@"cameraX":@(refresh.cameraNode.simdWorldPosition.x),@"cameraZ":@(refresh.cameraNode.simdWorldPosition.z)};
 NSData *data=[NSJSONSerialization dataWithJSONObject:receipt options:NSJSONWritingSortedKeys error:NULL];
 ReviewRequire([data writeToFile:[folder stringByAppendingPathComponent:[stage stringByAppendingString:@"-process.json"]] atomically:YES],@"save host receipt");
 if(HObserved) HSnapshot(folder,stage,d,refresh.scene);
 printf("HOST %s %s\n",stage.UTF8String,[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding].UTF8String);fflush(stdout);
}
static void HQAdvance(HSession *session,SceneKitRefresh *refresh) {
 if(HQDone)return;
 NSString *folder=@(getenv("HARBOR_HOST_OUTPUT"));NSArray *labels=@[@"A0",@"B1",@"A1",@"B2",@"A2",@"B3",@"A3",@"settled"];
 BOOL b=(HQStage==1||HQStage==3||HQStage==5)&&!getenv("HARBOR_STATIONARY");
 simd_float3 eye=b?(simd_float3){-566,2.42,-141.16}:(simd_float3){862,1.8,-426};
 simd_float3 aim=b?(simd_float3){-585,.91,-143.80}:(simd_float3){849,1.5,-405};
 if(!HQTicks){atomic_store(&HStage,(unsigned)(HQStage+1));HQInitialDraw=atomic_load(&HQCompleted);
   SCNNode *c=SCNNode.node;c.simdPosition=eye;[c simdLookAt:aim up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];HQPose=c.simdTransform;HQReady=YES;
   session.world.photoMode=YES;session.world.player.position=eye.xz;
 }
 // Only replace the user's controls by zero and fix step size for reproducibility.
 // The actual game's session updates the simulation, gameplay, HUD and presentation.
 [session tick:1.f/60 input:(HarborInput){0} viewport:refresh.viewSize];HQTicks++;
 NSUInteger frames=HQStage==7?180:90;
 if(HQTicks<frames||atomic_load(&HQCompleted)-HQInitialDraw<frames-1)return;
 LCCityScenery *city=(id)refresh.worldScene.renderer;
 if(!city.buildingsReady){ReviewRequire(HQTicks<650,@"normal app timed out assembling street");return;}
 HQTake(labels[HQStage],folder,session,refresh);
 if(++HQStage>=labels.count){HQDone=YES;dispatch_async(dispatch_get_main_queue(),^{[NSApp terminate:nil];});return;}
 HQTicks=0;
}
