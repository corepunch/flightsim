#pragma once
#import "../Game/BreachRules.h"
#import <Foundation/Foundation.h>

@interface BreachCollision : NSObject
- (instancetype)initWithBSPFile:(NSData *)file;
// The provider borrows this object's lifetime.
- (BreachWorld)world;
@end
