#pragma once
// Native QA only: ordinary mode inputs, settled playback and actual SceneKit frames.
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import "Shared.h"
#import "Render.h"
#import "App.h"
#import "../cgame/BreachDepot.h"
#import "../game/BreachTacticsGesture.h"
#import "PerihelionPlayPolicy.h"

@protocol PerihelionWitnessMode <LocalGameMode>
- (BOOL)busy;
- (void)updateFog;
- (void)command:(NSString *)action;
- (BreachTacticsCell)drawnCell:(int)unit;
- (BreachTactics)presentedTacticsState;
- (void)previewCell:(BreachTacticsCell)destination;
- (void)commitHeldMoveTo:(BreachTacticsCell)cell unit:(int)unit heading:(BreachTacticsFacing)heading;
- (void)orbitBy:(CGFloat)yaw zoomBy:(CGFloat)zoom about:(CGPoint)point;
@end

static inline BOOL Same(BreachTacticsCell a,BreachTacticsCell b){return a.x==b.x && a.z==b.z && a.level==b.level;}
static inline BOOL Snapshot(SCNRenderer *r,CGSize size,NSURL *dir,NSString *filename){
    @autoreleasepool {
        NSImage *img=[r snapshotAtTime:2 withSize:size antialiasingMode:SCNAntialiasingModeNone];
        CGImageRef frame=[img CGImageForProposedRect:NULL context:nil hints:nil];
        if(!frame || CGImageGetWidth(frame)!=(size_t)size.width || CGImageGetHeight(frame)!=(size_t)size.height)return NO;
        NSBitmapImageRep *rep=[[NSBitmapImageRep alloc] initWithCGImage:frame];
        NSData *png=[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        return png.length>3500 && [png writeToURL:[dir URLByAppendingPathComponent:filename] atomically:YES];
    }
}
static inline void Advance(id<PerihelionWitnessMode> mode,int frames){
    for(int i=0;i<frames;++i) @autoreleasepool { [mode step:1.f/60 controls:(ControlState){.hat=-1} actions:0]; }
    [SCNTransaction flush];
}
static inline BOOL Settle(id<PerihelionWitnessMode> mode){
    for(int i=0;i<3600;++i){ if(![mode busy])return YES;Advance(mode,1); }
    return NO;
}
static inline SKNode *ActionNode(SKNode *parent,NSString *name){
    if(parent.hidden)return nil;
    if([parent.name isEqual:name])return parent;
    for(SKNode *child in parent.children){SKNode *found=ActionNode(child,name);if(found)return found;}
    return nil;
}
static inline BOOL TapAction(id<PerihelionWitnessMode> mode,NSString *name){
    SKScene<ScreenInput> *overlay=mode.overlay;SKNode *node=ActionNode(overlay,name);if(!node)return NO;
    CGPoint p=[node convertPoint:CGPointZero toNode:overlay];CGSize size=overlay.size;
    CGPoint at=CGPointMake(p.x/size.width,p.y/size.height);
    if(at.x<0||at.x>1||at.y<0||at.y>1)return NO;
    ScreenInputDeliver(overlay,(PointerEvent){PointerEventDown,at});
    ScreenInputDeliver(overlay,(PointerEvent){PointerEventUp,at});
    ScreenInputDeliver(overlay,(PointerEvent){PointerEventClick,at});
    return YES;
}
