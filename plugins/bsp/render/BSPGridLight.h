#pragma once
#import "WorldLighting.h"
@interface BSPGridLight : NSObject <WorldIlluminationV1>
- (instancetype)initWithFile:(NSData *)file scale:(float)scale;
@end
