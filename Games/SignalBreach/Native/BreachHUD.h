#pragma once
#import <SpriteKit/SpriteKit.h>
#import "Input.h"
#import "../Game/BreachRules.h"

typedef NS_ENUM(int, BreachPage) { BreachTitle, BreachAction, BreachPause, BreachVictory, BreachDefeat, BreachUnavailable };
@interface BreachHUD : SKScene <ScreenInput>
@property(nonatomic) BreachPage page;
@property(nonatomic, readonly) BOOL deployRequested;
- (void)updateGame:(const BreachGame *)game;
- (void)showAimAt:(CGPoint)point visible:(BOOL)visible;
- (void)clearRequest;
@end
