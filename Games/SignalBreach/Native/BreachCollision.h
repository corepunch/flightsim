#pragma once
#import "../Game/BreachRules.h"
#import <Foundation/Foundation.h>

@interface BreachCollision : NSObject
- (instancetype)initWithBSPURL:(NSURL *)url;
// The provider borrows this object's lifetime.
- (BreachWorld)world;
@end
