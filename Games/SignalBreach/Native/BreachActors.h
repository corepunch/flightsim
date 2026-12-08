#pragma once
#import <SceneKit/SceneKit.h>
#import "../Game/BreachRules.h"

@interface BreachActorArt : NSObject
- (instancetype)initWithName:(NSString *)name;
@property(nonatomic, readonly) BOOL ready;
@property(nonatomic, readonly) SCNNode *templateNode;
@property(nonatomic, readonly) NSArray<SCNAnimation *> *clips;
@end

@interface BreachActor : NSObject
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly) SCNNode *muzzle;
@property(nonatomic, readonly) BOOL rigged;
- (instancetype)initWithArt:(BreachActorArt *)art height:(float)height color:(uint32_t)color soldier:(BOOL)soldier;
- (void)setWeapon:(BreachWeapon)weapon;
- (void)poseX:(float)x z:(float)z angle:(float)angle moving:(BOOL)moving attack:(BOOL)attack dt:(float)dt;
@end
