#pragma once
#import "TacticsNativeWitness.h"
#include <string.h>
#import "../cgame/BreachChargeMarker.h"

static inline SCNNode *ChargeWarningNode(SCNRenderer *r,SceneKitRefresh *rf,const BreachTacticsMap *map,GridCell cell) {
    BreachDepot *depot=(BreachDepot *)rf.worldScene.renderer;
    const simd_float3 position=BreachChargeWarningCenter(map,cell,depot.staticCollision);
    NSColor *red=[NSColor colorWithRed:0xff/255.f green:0x5d/255.f blue:0x4c/255.f alpha:1];
    __block SCNNode *found=nil;
    [r.scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *n,BOOL *stop){
        if([n.name isEqual:@"Tactical charge warning"]&&!n.hidden&&
           [n.geometry.firstMaterial.diffuse.contents isEqual:red]&&
           n.geometry.firstMaterial.readsFromDepthBuffer&&!n.castsShadow&&
           simd_distance(n.simdWorldPosition,position)<.003f){found=n;*stop=YES;}
    }];
    return found;
}
static inline SCNNode *ChargeHintNode(SCNRenderer *r,SceneKitRefresh *rf,const BreachTacticsMap *map,GridCell cell,CGSize size) {
    SCNNode *ground=ChargeWarningNode(r,rf,map,cell);CGPoint projected;
    if(!ground||![rf projectPoint:ground.simdWorldPosition to:&projected]||!CGRectContainsPoint((CGRect){.size=size},projected))return nil;
    const float fov=r.pointOfView.camera.fieldOfView;
    simd_float3 local=BreachChargeHintPosition(projected,size,fov);
    NSColor *red=[NSColor colorWithRed:0xff/255.f green:0x5d/255.f blue:0x4c/255.f alpha:1];
    __block SCNNode *found=nil;
    [r.scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode*n,BOOL*stop){
        if([n.name isEqual:@"Tactical charge hint"]&&!n.hidden&&n.parentNode==r.pointOfView&&
           [n.geometry.firstMaterial.diffuse.contents isEqual:red]&&!n.geometry.firstMaterial.readsFromDepthBuffer&&!n.castsShadow&&
           simd_distance(n.simdPosition,local)<.003f){found=n;*stop=YES;}
    }];
    NSLog(@"Actual known charge cell (%d,%d), physically supported warning at %.3f %.3f %.3f; HUD projection %.1f %.1f, linked hint %@",cell.x,cell.z,ground.simdWorldPosition.x,ground.simdWorldPosition.y,ground.simdWorldPosition.z,projected.x,projected.y,found?@"yes":@"no");
    return found;
}
static inline NSData *ChargePixels(SCNRenderer *r,CGSize size) {
    @autoreleasepool {
        NSImage *img=[r snapshotAtTime:2 withSize:size antialiasingMode:SCNAntialiasingModeNone];
        CGImageRef frame=[img CGImageForProposedRect:NULL context:nil hints:nil];
        size_t w=(size_t)size.width,h=(size_t)size.height;
        if(!frame||CGImageGetWidth(frame)!=w||CGImageGetHeight(frame)!=h)return nil;
        NSMutableData *rgba=[NSMutableData dataWithLength:w*h*4];
        CGColorSpaceRef color=CGColorSpaceCreateDeviceRGB();
        CGContextRef context=CGBitmapContextCreate(rgba.mutableBytes,w,h,8,w*4,color,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(color);if(!context)return nil;
        CGContextDrawImage(context,CGRectMake(0,0,w,h),frame);CGContextRelease(context);
        return rgba;
    }
}
static inline void ChargeSetHidden(SCNNode *node,BOOL hidden) {
    [SCNTransaction begin];[SCNTransaction setDisableActions:YES];node.hidden=hidden;[SCNTransaction commit];[SCNTransaction flush];
}
// QA-only isolation: keep real gameplay state, lens, actor pose and fog
// frozen, render the actual camera-space charge hint, hide only that
// actual UI node for the control frame, then restore and require byte equality.
// The depth-tested physical corner glyph remains present throughout.
static inline BOOL ChargeWarningPixels(SCNRenderer *r,CGSize size,SCNNode *node,int *redPixels) {
    if(!node||node.hidden)return NO;
    NSData *shown=ChargePixels(r,size);ChargeSetHidden(node,YES);
    NSData *control=ChargePixels(r,size);ChargeSetHidden(node,NO);
    NSData *restored=ChargePixels(r,size);
    if(!shown||!control||!restored||shown.length!=control.length||![shown isEqualToData:restored])return NO;
    const uint8_t *a=shown.bytes,*b=control.bytes;int red=0,changed=0;
    for(NSUInteger i=0;i<shown.length;i+=4){
        if(!memcmp(a+i,b+i,4))continue;changed++;
        if(a[i]>=140 && (int)a[i]-(int)a[i+1]>=35 && (int)a[i]-(int)a[i+2]>=20)red++;
    }
    if(redPixels)*redPixels=red;
    NSLog(@"Actual charge warning pixels: %d red, %d changed, restored fixed-pose native RGBA exactly equal",red,changed);
    return red>=80&&changed>=red;
}
