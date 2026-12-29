#pragma once
#import "BreachElevationNativeWitness.h"
#include "PrismReview.h"
#import "BreachChargeNativeWitness.h"
@protocol BreachPrismWitnessMode <PerihelionWitnessMode>
- (simd_float3)aimPoint:(int)unit;
@end
static inline bool PrismMeaningfulChargeFrame(id<PerihelionWitnessMode> mode,SceneKitRefresh *rf,SCNRenderer *r,
                                              CGSize lens,NSURL *out,NSString *level,PrismReviewDodge response) {
    if(!TapAction(mode,[NSString stringWithFormat:@"unit-%d",response.victim]))return false;
    Advance(mode,38);BreachTactics actual=[mode presentedTacticsState];GridCell mark;
    if(!BreachTacticsChargeCell(&actual,response.attacker,&mark)||!Same(mark,response.locked)||
       BreachTacticsUnitAt(&actual,mark)!=response.victim||!ChargeWarningNode(r,rf,actual.map,mark))return false;
    CGPoint p;simd_float3 centre=BreachBoardCenter(actual.map,mark,.026f);CGSize visible=mode.overlay.size;
    if(![rf projectPoint:centre to:&p]||p.x<5||p.y<5||p.x>visible.width-5||p.y>visible.height-5)return false;
    // Capture the real scene even if the visual witness fails.
    if(!Snapshot(r,lens,out,[level stringByAppendingString:@"-prism-charge.png"]))return false;
    int red=0;if(!ChargeWarningPixels(r,lens,ChargeHintNode(r,rf,actual.map,mark,lens),&red))return false;
    // An ordinary cyan route preview must not overwrite the warning.
    [mode previewCell:response.escape];Advance(mode,1);
    if(!Snapshot(r,lens,out,[level stringByAppendingString:@"-prism-charge-preview.png"]))return false;
    return ChargeWarningPixels(r,lens,ChargeHintNode(r,rf,actual.map,mark,lens),&red);
}
static inline bool ObservePrismCancel(id<PerihelionWitnessMode> raw,SceneKitRefresh *rf,SCNRenderer *r,CGSize lens,NSURL *out,
                                      NSString *level,PrismReviewDodge response) {
    id<BreachPrismWitnessMode> mode=(id)raw;BreachTactics before=[raw presentedTacticsState];
    if(!ReviewPrismLockVacated(&before,response))return false;
    // The actual loaded map's deterministic charge-cancel rule at this
    // resolved state must not even schedule a replacement Prism attack.
    // The copy is only a witness; real playback uses the ordinary HUD input.
    BreachTactics copy=before;BreachTacticsEnemyAction actions[BreachTacticsMaxUnits];
    int count=BreachTacticsResolveTurn(&copy,actions);
    if(!ReviewPrismNoRetarget(actions,count,response.attacker)||BreachTacticsChargeCell(&copy,response.attacker,NULL))return false;
    if(!Snapshot(r,lens,out,[level stringByAppendingString:@"-prism-vacated.png"])||!TapAction(raw,@"end"))return false;
    NSHashTable<SCNNode *> *observed=[NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory|NSPointerFunctionsObjectPointerPersonality];
    int tick=0;
    for(;tick<3600&&[raw busy];tick++){
        Advance(raw,1);
        // Native projectile roots are inserted at the accepted lane origin
        // after movement/pose commands, before the next flight advance.
        // Prism has a one-cell footprint (no lane-origin offset).
        simd_float3 origin=[mode aimPoint:response.attacker];__block bool mistarget=false;
        [r.scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode*n,BOOL*stop){
            if(![n.name isEqual:@"hostile-projectile"]||[observed containsObject:n])return;
            [observed addObject:n];
            if(simd_distance(n.simdPosition,origin)<.025f){mistarget=true;*stop=YES;}
        }];
        if(mistarget)return false;
    }
    BreachTactics now=[raw presentedTacticsState];
    if(tick>=3600||now.units[response.attacker].hp!=before.units[response.attacker].hp||
       !Same(now.units[response.attacker].cell,before.units[response.attacker].cell)||
       BreachTacticsChargeCell(&now,response.attacker,NULL)||ChargeWarningNode(r,rf,now.map,response.locked))return false;
    __block bool stale=false;
    [r.scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode*n,BOOL*stop){if(([n.name isEqual:@"Tactical charge warning"]||[n.name isEqual:@"Tactical charge hint"])&&!n.hidden){stale=true;*stop=YES;}}];
    if(stale||!Snapshot(r,lens,out,[level stringByAppendingString:@"-prism-cleared.png"]))return false;
    printf("Native Prism: actual visible marked tile (%d,%d), lawful escape (%d,%d), living stationary Prism, %d ordinary turn playback ticks, no retargeted attack or stale ring\n",
           response.locked.x,response.locked.z,response.escape.x,response.escape.z,tick);
    return true;
}
