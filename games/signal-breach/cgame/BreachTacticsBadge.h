#pragma once
#import <SceneKit/SceneKit.h>
#import "../game/BreachTactics.h"

// MARK: - Board labels

@interface BreachTacticsBadges : SCNNode
- (void)showMoves:(const BreachTactics *)game unit:(int)unit fog:(const BreachTacticsFog *)fog;
- (void)faceRight:(simd_float3)right up:(simd_float3)up diameter:(float)diameter;
@end

SCNPlane *BreachTacticsGoalLabel(NSString *text);

// MARK: - Squad controls

#import "UI.h"

@interface BreachSquadHUD : SKNode
- (void)layout:(CGSize)size insets:(ScreenInsets)insets values:(NSDictionary *)values
          game:(const BreachTactics *)game health:(const int *)health selected:(int)selected
         armor:(NSString *__strong const *)armor;
- (NSString *)actionAt:(CGPoint)point;
- (void)pressAt:(CGPoint)point;
- (void)endPress;
@end
